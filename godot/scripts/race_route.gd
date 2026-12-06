class_name RaceRoute
extends RefCounted

const SEARCH_M := 150.0
const CORNER_SAMPLE_HALF_SPAN_M := 8.0
const CORNER_APPROACH_DECEL_MPS2 := 12.0
const CORNER_LATERAL_ACCEL_MPS2 := 6.0
const MIN_CORNER_SPEED_MPS := 5.0
const SHARP_CURVATURE := 0.025
const SHORT_CORNER_LINK_M := 32.0
const MAX_CURVED_CORNER_LINK_M := 200.0
const MIN_CORNER_LINK_TURN_RAD := PI/4.0
var _length := 0.0
var _control := 0.0
var _main: Array[Dictionary] = []
var _pit: Array[Dictionary] = []
var _corner_speed_squared := PackedFloat64Array()
var _pit_entry := 0.0
var _pit_span := 0.0
var _pit_length := 0.0
var _pit_bounds := AABB()
var _line_origin := Vector3.ZERO
var _line_forward := Vector3.FORWARD
var _line_left := Vector3.LEFT
var _gates: Array[Vector2] = []

func _v(value: Variant) -> Vector3:
	if not value is Array or value.size() != 3:
		return Vector3(INF,INF,INF)
	for item in value:
		if not (item is float or item is int):
			return Vector3(INF,INF,INF)
	return Vector3(value[0],value[1],value[2])

func _convert(raw: Variant) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if not raw is Array:
		return rows
	var previous := -1.0
	for value in raw:
		if not value is Dictionary or not (value.get("s_m") is float or value.get("s_m") is int):
			return []
		var p := _v(value.get("position"))
		var f := _v(value.get("forward"))
		var s := float(value.s_m)
		if not p.is_finite() or not f.is_finite() or f.length_squared() < 0.5 or not is_finite(s) or s <= previous:
			return []
		for key in ["left_width_m","right_width_m"]:
			if not (value.get(key) is float or value.get(key) is int) or not is_finite(float(value[key])) or float(value[key]) <= 0:
				return []
		rows.append({"s":s,"p":p,"f":f.normalized(),"lw":float(value.left_width_m),"rw":float(value.right_width_m)})
		previous = s
	return rows

func configure(manifest: Dictionary) -> Dictionary:
	_main = []
	_pit = []
	_corner_speed_squared = PackedFloat64Array()
	_length = 0.0
	var length_value: Variant = manifest.get("measured_length_m")
	if not (length_value is float or length_value is int) or not is_finite(float(length_value)) or float(length_value) <= 0:
		return {"ok":false,"error":"invalid_route_length"}
	var main := _convert(manifest.get("route_samples"))
	if main.size() < 3 or not is_zero_approx(main[0].s) or main[-1].s >= float(length_value):
		return {"ok":false,"error":"invalid_route_samples"}
	var annotations: Variant = manifest.get("line_annotations",{})
	if not annotations is Dictionary or not (annotations.get("control_line_s_m",0.0) is float or annotations.get("control_line_s_m",0.0) is int):
		return {"ok":false,"error":"invalid_control_line"}
	_length = float(length_value)
	_control = float(annotations.get("control_line_s_m",0.0))
	if not is_finite(_control) or _control < 0 or _control >= _length:
		_length = 0
		return {"ok":false,"error":"invalid_control_line"}
	_main = main
	var line := point_at(0.0)
	_line_origin = line.pose.origin
	_line_forward = -line.pose.basis.z
	_line_forward.y = 0
	_line_forward = _line_forward.normalized()
	_line_left = Vector3.UP.cross(_line_forward)
	_gates = [Vector2(-float(line.right_width_m)-10.0,float(line.left_width_m)+10.0)]
	_pit = _convert(manifest.get("pit_samples",[]))
	if _pit.size() >= 2:
		_pit_length = _pit[-1].s
		var entry := _project_path(_pit[0].p,_main,true,0,_main.size()-1,0.0,false)
		var exit := _project_path(_pit[-1].p,_main,true,0,_main.size()-1,0.0,false)
		_pit_entry = entry.s_m
		_pit_span = fposmod(float(exit.s_m)-_pit_entry,_length)
		if _pit_length <= 0 or _pit_span <= 0:
			_pit = []
		else:
			_pit_bounds = AABB(_pit[0].p,Vector3.ZERO)
			for row in _pit:
				_pit_bounds = _pit_bounds.expand(row.p)
			_pit_bounds = _pit_bounds.grow(15.0)
			for index in range(_pit.size()-1):
				var a: Vector3 = _pit[index].p
				var b: Vector3 = _pit[index+1].p
				var da := (a-_line_origin).dot(_line_forward)
				var db := (b-_line_origin).dot(_line_forward)
				# Only the forward pit crossing belongs to the timing area.
				# Separate corridors must not fill the space between distant roads.
				if db-da > 0.000001:
					var blend := -da/(db-da)
					if blend >= 0 and blend <= 1:
						var lateral := (a.lerp(b,blend)-_line_origin).dot(_line_left)
						_gates.append(Vector2(lateral-float(_pit[index].rw)-10.0,lateral+float(_pit[index].lw)+10.0))
	_build_corner_speed_profile()
	return {"ok":true}

func get_length_m() -> float:
	return _length

func _index_at(rows: Array[Dictionary], s: float) -> int:
	var low := 0
	var high := rows.size()-1
	while low < high:
		var middle := (low+high+1)/2
		if float(rows[middle].s) <= s:
			low = middle
		else:
			high = middle-1
	return low

func _main_segment_length(index: int) -> float:
	var next_s: float = _length if index == _main.size()-1 else _main[index+1].s
	return next_s-float(_main[index].s)

func _main_position_xz_at(native_s_m: float) -> Vector2:
	var wrapped := fposmod(native_s_m,_length)
	var index := _index_at(_main,wrapped)
	var next := (index+1)%_main.size()
	var start: Vector3 = _main[index].p
	var end: Vector3 = _main[next].p
	var blend := (wrapped-float(_main[index].s))/_main_segment_length(index)
	var point := start.lerp(end,blend)
	return Vector2(point.x,point.z)

func _curvature_speed_squared(curvature: float) -> float:
	if curvature > 0.000001:
		return maxf(MIN_CORNER_SPEED_MPS*MIN_CORNER_SPEED_MPS,CORNER_LATERAL_ACCEL_MPS2/curvature)
	return INF

func _limit_linked_corner_gaps(sharp_stations: Array[int], curvatures: PackedFloat64Array) -> void:
	var sample_count := _main.size()
	for i in range(sharp_stations.size()):
		var before := sharp_stations[i]
		var after := sharp_stations[(i+1)%sharp_stations.size()]
		var steps := posmod(after-before,sample_count)
		var distance := fposmod(float(_main[after].s)-float(_main[before].s),_length)
		if steps <= 1 or distance > MAX_CURVED_CORNER_LINK_M:
			continue
		var gap_limit := INF
		if distance <= SHORT_CORNER_LINK_M:
			# The short gap between sharp shoulders still belongs to the chicane.
			gap_limit = maxf(_corner_speed_squared[before],_corner_speed_squared[after])
		else:
			# A longer, still-turning connector needs its actual lateral speed
			# limit. Standalone gentle curves keep the ordinary curvature fade.
			var total_turn := 0.0
			for offset in range(1,steps):
				var sample := (before+offset)%sample_count
				total_turn += curvatures[sample]*_main_segment_length(sample)
			if total_turn < MIN_CORNER_LINK_TURN_RAD:
				continue
		for offset in range(1,steps):
			var sample := (before+offset)%sample_count
			var local_limit := _curvature_speed_squared(curvatures[sample])
			_corner_speed_squared[sample] = minf(_corner_speed_squared[sample],minf(gap_limit,local_limit))

func _build_corner_speed_profile() -> void:
	var count := _main.size()
	_corner_speed_squared.resize(count)
	_corner_speed_squared.fill(INF)
	var sharp_stations: Array[int] = []
	var curvatures := PackedFloat64Array()
	curvatures.resize(count)
	for index in range(count):
		var station: float = _main[index].s
		var center: Vector3 = _main[index].p
		var center_xz := Vector2(center.x,center.z)
		var incoming := center_xz-_main_position_xz_at(station-CORNER_SAMPLE_HALF_SPAN_M)
		var outgoing := _main_position_xz_at(station+CORNER_SAMPLE_HALF_SPAN_M)-center_xz
		var incoming_m := incoming.length()
		var outgoing_m := outgoing.length()
		if incoming_m < 0.1 or outgoing_m < 0.1:
			continue
		var curvature := absf(incoming.angle_to(outgoing))/(0.5*(incoming_m+outgoing_m))
		curvatures[index] = curvature
		if curvature >= SHARP_CURVATURE:
			sharp_stations.append(index)
		var effective_curvature := curvature*smoothstep(0.012,SHARP_CURVATURE,curvature)
		_corner_speed_squared[index] = _curvature_speed_squared(effective_curvature)
	_limit_linked_corner_gaps(sharp_stations,curvatures)
	# The second sweep carries the upcoming braking envelope across the seam.
	for _sweep in range(2):
		for index in range(count-1,-1,-1):
			var next := (index+1)%count
			var brake_budget := 2.0*CORNER_APPROACH_DECEL_MPS2*_main_segment_length(index)
			_corner_speed_squared[index] = minf(_corner_speed_squared[index],_corner_speed_squared[next]+brake_budget)

func corner_speed_limit_mps(s_m: float, lane: String) -> float:
	if lane != "main" or _corner_speed_squared.is_empty() or not is_finite(s_m):
		return INF
	var native := fposmod(s_m+_control,_length)
	var index := _index_at(_main,native)
	var next := (index+1)%_main.size()
	var start_limit := _corner_speed_squared[index]
	var end_limit := _corner_speed_squared[next]
	if not is_finite(start_limit) or not is_finite(end_limit):
		return INF
	var blend := (native-float(_main[index].s))/_main_segment_length(index)
	return sqrt(lerpf(start_limit,end_limit,blend))

func _point(a: Dictionary, b: Dictionary, blend: float, s: float, lane: String) -> Dictionary:
	var p: Vector3 = (a.p as Vector3).lerp(b.p,blend)
	var forward: Vector3 = (a.f as Vector3).lerp(b.f,blend).normalized()
	return {"s_m":fposmod(s,_length),"pose":Transform3D(Basis.looking_at(forward,Vector3.UP),p+Vector3.UP*0.2),
		"left_width_m":lerpf(a.lw,b.lw,blend),"right_width_m":lerpf(a.rw,b.rw,blend),"lane":lane}

func point_at(s_m: float, lane: String = "main") -> Dictionary:
	if _length <= 0 or not is_finite(s_m):
		return {}
	var rows := _main if lane == "main" else _pit
	if rows.size() < 2:
		return {}
	var native := fposmod(s_m+_control,_length)
	if lane == "pit":
		native = clampf(fposmod(s_m-_pit_entry,_length)/_pit_span,0.0,1.0)*_pit_length
	var i := mini(_index_at(rows,native),rows.size()-1 if lane == "main" else rows.size()-2)
	var j := (i+1)%rows.size()
	var next_s: float = rows[j].s if j > i else _length
	var blend := clampf((native-float(rows[i].s))/maxf(next_s-float(rows[i].s),0.000001),0,1)
	return _point(rows[i],rows[j],blend,s_m,lane)

func _project_path(position: Vector3, rows: Array[Dictionary], closed: bool, first: int, last: int, hint: float, limited: bool) -> Dictionary:
	var best := {}
	var best_d2 := INF
	for offset in range(first,last+1):
		var i := posmod(offset,rows.size()) if closed else offset
		var j := (i+1)%rows.size()
		if not closed and j == 0:
			continue
		var a: Vector3 = rows[i].p
		var segment: Vector3 = (rows[j].p as Vector3)-a
		var blend := clampf((position-a).dot(segment)/maxf(segment.length_squared(),0.000001),0,1)
		var p := a+segment*blend
		var d2 := Vector2(position.x-p.x,position.z-p.z).length_squared()
		if d2 >= best_d2:
			continue
		var next_s: float = rows[j].s if j > i else _length
		var native := lerpf(rows[i].s,next_s,blend)
		var s := fposmod(native-_control,_length) if closed else fposmod(_pit_entry+native/_pit_length*_pit_span,_length)
		if limited and absf(wrapf(s-hint,-_length*0.5,_length*0.5)) > SEARCH_M+0.001:
			continue
		best = _point(rows[i],rows[j],blend,s,"main" if closed else "pit")
		var left := Vector3.UP.cross(-best.pose.basis.z).normalized()
		best.lateral_m = (position-p).dot(left)
		best.outside_m = maxf(float(best.lateral_m)-float(best.left_width_m),-float(best.lateral_m)-float(best.right_width_m))
		best.distance_squared = d2
		best_d2 = d2
	return best

func _project_main(position: Vector3, hint: float) -> Dictionary:
	var first := _index_at(_main,fposmod(hint+_control-SEARCH_M,_length))
	var last := _index_at(_main,fposmod(hint+_control+SEARCH_M,_length))
	if last < first:
		last += _main.size()
	return _project_path(position,_main,true,first,last,hint,true)

func project(position: Vector3, hint_s_m: float, lane_hint: String = "main") -> Dictionary:
	if _length <= 0 or not position.is_finite() or not is_finite(hint_s_m):
		return {}
	var main := _project_main(position,hint_s_m)
	if not _pit.is_empty() and _pit_bounds.has_point(position):
		var distance := fposmod(hint_s_m-_pit_entry,_length)
		if distance <= _pit_span+SEARCH_M or distance >= _length-SEARCH_M:
			var native := (0.0 if distance > _length*0.5 and distance > _pit_span else clampf(distance,0,_pit_span))/_pit_span*_pit_length
			var radius := SEARCH_M/_pit_span*_pit_length+4.0
			var first := _index_at(_pit,maxf(0,native-radius))
			var last := mini(_index_at(_pit,native+radius),_pit.size()-2)
			var pit := _project_path(position,_pit,false,first,last,hint_s_m,true)
			if not pit.is_empty() and (main.is_empty() or float(pit.distance_squared) < float(main.distance_squared)+(0.25 if lane_hint == "pit" else -0.25)):
				return pit
	return main

func crossing_fraction(from: Vector3, to: Vector3) -> float:
	if _length <= 0 or not from.is_finite() or not to.is_finite():
		return -1
	var first := (from-_line_origin).dot(_line_forward)
	var last := (to-_line_origin).dot(_line_forward)
	if first >= 0 or last < 0 or last-first <= 0.000001:
		return -1
	var fraction := -first/(last-first)
	var point := from.lerp(to,fraction)
	var lateral := (point-_line_origin).dot(_line_left)
	if absf(point.y-_line_origin.y) > 5.0:
		return -1
	for gate in _gates:
		if lateral >= gate.x and lateral <= gate.y:
			return fraction
	return -1

func recovery_point(position: Vector3, hint_s_m: float, finish_armed: bool) -> Dictionary:
	var point := _project_main(position,hint_s_m)
	if point.is_empty():
		return {}
	if finish_armed and minf(float(point.s_m),_length-float(point.s_m)) <= 5.0:
		return point_at(_length-5.0)
	return point

extends RefCounted

static func run_record(id: String, owner: String, number: int, laps: Array, utc: String = "2026-11-11T12:00:00Z") -> Dictionary:
	return {"id": id, "driver_id": owner, "profile_run_number": number,
		"finished_at_utc": utc, "track_id": "sochi-2021", "ruleset_version": 1,
		"lap_times_ms": laps.duplicate()}

static func document_with_history() -> Dictionary:
	return {"schema_version": 1, "last_profile_id": "ivan", "profiles": [
		{"id": "ivan", "name": "Иван", "created_at_utc": "2026-11-10T10:00:00Z"},
		{"id": "marina", "name": "Марина", "created_at_utc": "2026-11-10T11:00:00Z"}],
		"runs": [run_record("i1", "ivan", 1, [134330,132240,133002]),
			run_record("i2", "ivan", 2, [135107,133608,134420]),
			run_record("m1", "marina", 1, [138090,136503,139221])]}

static func next_run() -> Dictionary:
	return run_record("run-next", "ivan", 3, [134832,132516,131764])

static func document_with_unknown_track() -> Dictionary:
	var doc := document_with_history()
	var future := run_record("future-ivan-3","ivan",3,[91000,90000,92000])
	future.track_id = "future-circuit-2030"
	doc.runs.append(future)
	return doc

static func _path_rows(points: Array[Vector3], width: float, include_last: bool) -> Array:
	var rows: Array = []
	var distance := 0.0
	for index in range(points.size() - 1):
		var a := points[index]
		var b := points[index + 1]
		var length := a.distance_to(b)
		var forward := (b-a).normalized()
		var left := Vector3.UP.cross(forward)
		var count := ceili(length / 2.0)
		for step in range(count):
			var blend := float(step) / count
			var p := a.lerp(b, blend)
			rows.append({"s_m": distance + blend * length, "position": [p.x,p.y,p.z],
				"forward": [forward.x,forward.y,forward.z], "left": [left.x,left.y,left.z],
				"left_width_m": width, "right_width_m": width})
		distance += length
	if include_last:
		var last: Dictionary = rows[-1].duplicate(true)
		var end := points[-1]
		last.position = [end.x,end.y,end.z]
		last.s_m = distance
		rows.append(last)
	return rows

static func rect_manifest() -> Dictionary:
	var main: Array[Vector3] = [Vector3.ZERO,Vector3(0,0,-50),Vector3(100,0,-50),Vector3(100,0,50),Vector3(0,0,50),Vector3.ZERO]
	var pit: Array[Vector3] = [Vector3(0,0,30),Vector3(-12,0,15),Vector3(-12,0,-15),Vector3(0,0,-30)]
	return {"measured_length_m": 400.0, "route_samples": _path_rows(main,5.0,false),
		"pit_samples": _path_rows(pit,3.0,true), "line_annotations": {"control_line_s_m":0.0,"start_line_s_m":40.0}}

class_name TimeAttackController
extends Node3D

const Route = preload("res://scripts/race_route.gd")
const Session = preload("res://scripts/race_session.gd")
const Tracks = preload("res://scripts/race_tracks.gd")
const START_SPEED_MPS := 120.0/3.6
# Free straight-line lead-in is verified against each accepted control line.
const LEAD_IN_M := 75.0
const CORNER_PREVIEW_M := 4.0
const MIN_CORNER_HEADING_ALIGNMENT := 0.5
const CORNER_EXIT_ACCEL_MPS2 := 8.0

signal state_changed(state: Dictionary)
signal finished(result: Dictionary)

class AfterMotion extends Node:
	func _physics_process(delta: float) -> void:
		get_parent().call("_observe_physics",delta)

var player_input_enabled := true
var _route := Route.new()
var _session := Session.new()
var _car: TestVehicle
var _world: Node3D
var _hint := 0.0
var _lane := "main"
var _corner_limit_mps := INF
var _previous := Vector3.ZERO
var _discontinuous := false
var _finished_emitted := false
var _setup_error := ""
var _track_id := Tracks.DEFAULT_ID
@onready var _input_router: Node = get_node("/root/RaceInputRouter")

func configure_track(track_id: String) -> Dictionary:
	if is_inside_tree():
		return {"ok":false,"error":"runtime_configuration_after_tree"}
	_track_id = track_id
	var loader := get_node_or_null("World/TrackRoot")
	if loader == null:
		_setup_error = "track_loader_missing"
		return {"ok":false,"error":_setup_error}
	var configured: Dictionary = loader.call("configure_track",track_id)
	_setup_error = "" if configured.ok else str(configured.error)
	return configured

func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	process_physics_priority = -10
	_world = get_node("World") as Node3D
	_car = _world.get_node("TestVehicle") as TestVehicle
	_car.read_player_input = false
	_world.set("track_return_enabled",false)

func _ready() -> void:
	_world.process_mode = Node.PROCESS_MODE_DISABLED
	var loader := _world.get_node("TrackRoot")
	_setup_error = str(loader.call("get_load_error"))
	if _setup_error.is_empty():
		var configured := _route.configure(loader.call("get_manifest"))
		if not configured.ok:
			_setup_error = configured.error
	var observer := AfterMotion.new()
	observer.name = "AfterMotion"
	observer.process_physics_priority = 10
	add_child(observer)

func start(driver_id: String) -> Dictionary:
	if not is_node_ready():
		return {"ok":false,"error":"runtime_not_ready"}
	if not _setup_error.is_empty():
		return {"ok":false,"error":_setup_error}
	var start_s := _route.get_length_m()-LEAD_IN_M
	var started := _session.begin(driver_id,_route.get_length_m(),start_s)
	if not started.ok:
		return started
	_hint = start_s
	_lane = "main"
	_corner_limit_mps = INF
	_discontinuous = false
	_finished_emitted = false
	_world.process_mode = Node.PROCESS_MODE_PAUSABLE
	_car.set_physics_process(true)
	_car.prepare_rolling_start(_route.point_at(start_s).pose,START_SPEED_MPS)
	_previous = _car.global_position
	state_changed.emit(snapshot())
	return {"ok":true}

func get_vehicle() -> CharacterBody3D:
	return _car

func snapshot() -> Dictionary:
	var state := _session.snapshot()
	state.track_id = _track_id
	state.speed_kph = _car.get_speed_kph() if is_instance_valid(_car) else 0.0
	state.countdown = ceili(fposmod(-_hint,_route.get_length_m())/START_SPEED_MPS) if state.phase == "roll_in" else 0
	return state

func _physics_process(_delta: float) -> void:
	var phase: String = _session.snapshot().phase
	if phase == "roll_in":
		var speed := _car.get_speed_kph()/3.6
		var target: Vector3 = _route.point_at(_hint+12.0).pose.origin
		var local := _car.global_transform.affine_inverse()*target
		var angle := atan2(2.0*2.8*local.x,maxf(local.x*local.x+local.z*local.z,0.1))
		var steering := clampf(angle*(1.0+speed/30.0)/0.55,-1,1)
		var throttle := ((START_SPEED_MPS-speed)*2.0+0.0015*START_SPEED_MPS*START_SPEED_MPS)/_car.acceleration
		_car.set_controls(throttle,steering)
	elif phase == "running" and player_input_enabled:
		var axes: Vector2 = _input_router.driving_axes()
		var limit := _corner_limit_mps if _input_router.is_driving_enabled() else INF
		_car.set_controls(axes.x,axes.y,limit)

func _unhandled_input(event: InputEvent) -> void:
	if player_input_enabled and _session.snapshot().phase == "running" and _input_router.is_driving_enabled() and _input_router.accept_once(event,&"vehicle_reset"):
		request_rescue()
		get_viewport().set_input_as_handled()

func _observe_physics(delta: float) -> void:
	# Only a fresh projection after movement may set the next tick's limit.
	var previous_limit := _corner_limit_mps
	_corner_limit_mps = INF
	var phase: String = _session.snapshot().phase
	if phase not in ["roll_in","running"]:
		return
	var observed := _route.project(_car.global_position,_hint,_lane)
	if observed.is_empty():
		request_rescue()
		_session.tick(minf(delta,0.05),_hint,-1.0,true)
		state_changed.emit(snapshot())
		return
	var crossing := -1.0 if _discontinuous else _route.crossing_fraction(_previous,_car.global_position)
	_session.tick(minf(delta,0.05),observed.s_m,crossing,_discontinuous)
	var previous_station := _hint
	_hint = observed.s_m
	_lane = observed.lane
	_previous = _car.global_position
	var may_assist: bool = phase == "running" and player_input_enabled and not _discontinuous and _input_router.is_driving_enabled()
	_discontinuous = false
	var state := _session.snapshot()
	if state.completed:
		_car.set_controls(0,0)
		_car.set_physics_process(false)
		if not _finished_emitted:
			_finished_emitted = true
			var result := _session.result()
			result.track_id = _track_id
			finished.emit(result)
	elif state.phase == "running" and float(observed.outside_m) > 10.0:
		request_rescue()
	elif may_assist:
		_corner_limit_mps = _projected_corner_limit(observed)
		if is_finite(_corner_limit_mps) and _corner_limit_mps > previous_limit:
			# Limit recovery only from a cap seen on this continuous drive.
			var half_lap := _route.get_length_m()*0.5
			var advance := wrapf(_hint-previous_station,-half_lap,half_lap)
			if advance >= 0.0:
				var released := sqrt(previous_limit*previous_limit+2.0*CORNER_EXIT_ACCEL_MPS2*advance)
				_corner_limit_mps = minf(_corner_limit_mps,released)
	state_changed.emit(snapshot())

func _projected_corner_limit(observed: Dictionary) -> float:
	var lane: String = observed.lane
	if lane != "main" or float(observed.outside_m) > 0.0:
		return INF
	var road_forward: Vector3 = -observed.pose.basis.z
	var car_forward := -_car.global_basis.z
	var road_heading := Vector2(road_forward.x,road_forward.z).normalized()
	var car_heading := Vector2(car_forward.x,car_forward.z).normalized()
	if car_heading.dot(road_heading) <= MIN_CORNER_HEADING_ALIGNMENT:
		return INF
	return _route.corner_speed_limit_mps(float(observed.s_m)+CORNER_PREVIEW_M,lane)

func request_rescue() -> void:
	if _session.snapshot().phase != "running":
		return
	var target := _route.recovery_point(_car.global_position,_hint,_session.snapshot().finish_armed)
	if target.is_empty():
		target = _route.point_at(_hint)
	_car.rescue_to(target.pose)
	_hint = target.s_m
	_lane = "main"
	_corner_limit_mps = INF
	_previous = _car.global_position
	_discontinuous = true

func set_paused(paused: bool) -> void:
	if paused:
		_corner_limit_mps = INF
		_car.set_controls(0,0)
	_session.set_paused(paused)
	state_changed.emit(snapshot())

func cancel() -> void:
	_session.cancel()
	_corner_limit_mps = INF
	_car.set_controls(0,0)
	_car.set_physics_process(false)
	state_changed.emit(snapshot())

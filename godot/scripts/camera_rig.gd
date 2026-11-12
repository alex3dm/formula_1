class_name CameraRig
extends Node3D

enum Mode { TOP, CHASE, COCKPIT }
signal mode_changed(mode: int, label: String)

@onready var _cameras: Array[Camera3D] = [$Top, $Chase, $Cockpit]
@onready var _input_router: Node = get_node("/root/RaceInputRouter")
var _vehicle: TestVehicle
var _mode: int = Mode.CHASE
var _anchor := Vector3.ZERO
var _has_anchor: bool = false

func _ready() -> void:
	set_mode(_mode)

func bind(vehicle: TestVehicle) -> void:
	_vehicle = vehicle
	_has_anchor = false
	_update_cameras(0.0, false)
	set_mode(_mode)

func set_mode(mode: int) -> void:
	if mode not in [Mode.TOP, Mode.CHASE, Mode.COCKPIT]:
		return
	_mode = mode
	for camera in _cameras:
		camera.current = false
	_cameras[_mode].make_current()
	_update_direct_cameras()
	mode_changed.emit(_mode, get_mode_label())

func cycle_mode() -> void:
	set_mode((_mode + 1) % 3)

func get_mode_label() -> String:
	return ["Сверху", "Сзади", "Из машины"][_mode]

func _unhandled_input(event: InputEvent) -> void:
	if not _input_router.is_driving_enabled():
		return
	if _input_router.accept_once(event,&"camera_top"):
		set_mode(Mode.TOP)
	elif _input_router.accept_once(event,&"camera_chase"):
		set_mode(Mode.CHASE)
	elif _input_router.accept_once(event,&"camera_cockpit"):
		set_mode(Mode.COCKPIT)
	elif _input_router.accept_once(event,&"camera_cycle"):
		cycle_mode()
	else:
		return
	get_viewport().set_input_as_handled()

func _physics_process(delta: float) -> void:
	_update_cameras(delta, true)

func _update_direct_cameras() -> void:
	if not is_instance_valid(_vehicle):
		return
	var forward := -_vehicle.global_basis.z.normalized()
	var position := _vehicle.global_position
	_cameras[Mode.TOP].global_position = position + Vector3.UP * 28.0
	# A forward up-vector avoids the singularity of looking straight down with Y-up.
	_cameras[Mode.TOP].look_at(position, forward)
	var cockpit := _cameras[Mode.COCKPIT]
	cockpit.global_position = _vehicle.get_driver_view().origin
	cockpit.look_at(cockpit.global_position + forward - Vector3.UP * 0.045, Vector3.UP)

func _update_cameras(delta: float, test_obstruction: bool) -> void:
	if not is_instance_valid(_vehicle):
		return
	_update_direct_cameras()
	var forward := -_vehicle.global_basis.z.normalized()
	var target := _vehicle.global_position + Vector3.UP * 1.05
	if not _has_anchor or _anchor.distance_to(target) > 20.0:
		_anchor = target
		_has_anchor = true
	else:
		_anchor = _anchor.lerp(target, 1.0 - exp(-8.0 * maxf(0.0, delta)))
	var desired := _anchor - forward * 7.0 + Vector3.UP * 2.7
	if test_obstruction:
		var query := PhysicsRayQueryParameters3D.create(_anchor, desired, 1, [_vehicle.get_rid()])
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			desired = (hit["position"] as Vector3) + (hit["normal"] as Vector3) * 0.35
	var chase := _cameras[Mode.CHASE]
	chase.global_position = desired
	chase.look_at(_anchor + forward * 3.0, Vector3.UP)

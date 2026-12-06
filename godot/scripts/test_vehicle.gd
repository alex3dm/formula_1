class_name TestVehicle
extends CharacterBody3D

## Check vehicle with a McLaren MP4/5 visual, not an F1 dynamics model. Metres and seconds.
const CORNER_BRAKE_DECEL_MPS2 := 18.0
const CORNER_SPEED_RESPONSE := 4.0
const REVERSE_THRESHOLD_MPS := 0.5

@export var read_player_input: bool = true
@export var maximum_forward_speed: float = 72.0
@export var acceleration: float = 18.0
@export var brake_deceleration: float = 38.0
@export var maximum_reverse_speed: float = 5.0
@export var lateral_acceleration_limit: float = 10.0

var _speed: float = 0.0
var _throttle: float = 0.0
var _corner_limit_mps := INF
var _steering: float = 0.0
var _smoothed_steering: float = 0.0
var _reverse_wait: float = 0.0
var _reset_spawn := Transform3D.IDENTITY
var _reset_count: int = 0
var _rescue_count: int = 0
var _visual: Node3D
var _driver_eye: Node3D
var _steering_wheel: Node3D
var _steering_wheel_axis := Vector3(0.0, 0.0, 1.0)
var _wheel_spins: Array[Node3D] = []
var _front_wheels: Array[Node3D] = []
var _wheel_radius_m: float = 0.31
@onready var _input_router: Node = get_node("/root/RaceInputRouter")

func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	floor_snap_length = 0.6
	floor_constant_speed = true
	floor_stop_on_slope = true
	safe_margin = 0.002
	max_slides = 6
	_bind_visual()

func set_controls(throttle: float, steering: float, corner_limit_mps: float = INF) -> void:
	_throttle = clampf(throttle, -1.0, 1.0) if is_finite(throttle) else 0.0
	_steering = clampf(steering, -1.0, 1.0) if is_finite(steering) else 0.0
	_corner_limit_mps = corner_limit_mps if is_finite(corner_limit_mps) and corner_limit_mps > 0.0 else INF

func get_speed_kph() -> float:
	return absf(_speed) * 3.6

func get_reset_count() -> int:
	return _reset_count

func get_rescue_count() -> int:
	return _rescue_count

func get_driver_view() -> Transform3D:
	if is_instance_valid(_driver_eye):
		return _driver_eye.global_transform
	return global_transform * Transform3D(Basis(), Vector3(0, 0.72, -0.05))

func reset_to(spawn: Transform3D) -> void:
	_reset_count += 1
	global_transform = spawn
	_reset_spawn = spawn
	velocity = Vector3.ZERO
	_speed = 0.0
	_throttle = 0.0
	_corner_limit_mps = INF
	_steering = 0.0
	_smoothed_steering = 0.0
	_reverse_wait = 0.0
	if is_instance_valid(_visual):
		_visual.rotation = Vector3.ZERO
	if is_instance_valid(_steering_wheel):
		_steering_wheel.basis = Basis.IDENTITY
	reset_physics_interpolation()

func rescue_to(spawn: Transform3D) -> void:
	# Track recovery is not a manual reset: keep the R spawn and reset counter.
	_rescue_count += 1
	global_transform = spawn
	velocity = Vector3.ZERO
	_speed = 0.0
	_throttle = 0.0
	_corner_limit_mps = INF
	_steering = 0.0
	_smoothed_steering = 0.0
	_reverse_wait = 0.0
	if is_instance_valid(_visual):
		_visual.rotation = Vector3.ZERO
	if is_instance_valid(_steering_wheel):
		_steering_wheel.basis = Basis.IDENTITY
	reset_physics_interpolation()

func prepare_rolling_start(spawn: Transform3D, speed_mps: float) -> void:
	# Initial placement only, before timed observation. Normal driving still
	# goes through the same acceleration, drag and move_and_slide physics.
	reset_to(spawn)
	_speed = clampf(speed_mps,0.0,maximum_forward_speed) if is_finite(speed_mps) else 0.0
	velocity = -global_basis.z * _speed


func _physics_process(delta: float) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	var step := minf(delta, 0.05)
	if read_player_input:
		var axes: Vector2 = _input_router.driving_axes()
		set_controls(axes.x,axes.y)
	var speed_before := _speed
	if _throttle > 0.0:
		_reverse_wait = 0.0
		if _speed < -0.05:
			_speed = move_toward(_speed, 0.0, brake_deceleration * _throttle * step)
		else:
			_speed = move_toward(_speed, maximum_forward_speed, acceleration * _throttle * step)
	elif _throttle < 0.0:
		# A wall can keep injecting a small forward creep below the HUD's
		# 1 km/h resolution. Only a real forward speed should reset reverse
		# intent, otherwise a pinned car can never engage reverse.
		if _speed > REVERSE_THRESHOLD_MPS:
			_speed = move_toward(_speed, 0.0, brake_deceleration * -_throttle * step)
			_reverse_wait = 0.0
		else:
			_reverse_wait += step
			if _reverse_wait >= 0.25:
				_speed = move_toward(_speed, -maximum_reverse_speed, 6.0 * -_throttle * step)
	else:
		_reverse_wait = 0.0
		_speed = move_toward(_speed, 0.0, 1.5 * step)
	var entering_reverse := _throttle < 0.0 and speed_before <= REVERSE_THRESHOLD_MPS
	if speed_before > 0.0 and not entering_reverse and is_finite(_corner_limit_mps) and is_on_floor():
		# A stronger manual brake still wins; a light pedal must not cancel the aid.
		var assisted_accel := clampf((_corner_limit_mps-speed_before)*CORNER_SPEED_RESPONSE,
			-CORNER_BRAKE_DECEL_MPS2,acceleration)
		_speed = minf(_speed,speed_before+assisted_accel*step)
	_speed = move_toward(_speed, 0.0, 0.0015 * _speed * _speed * step)
	_smoothed_steering = move_toward(_smoothed_steering, _steering, 4.0 * step)
	var steering_angle := _smoothed_steering * 0.55 / (1.0 + absf(_speed) / 30.0)
	if absf(_speed) > 0.4 and is_on_floor():
		var yaw_rate := _speed / 2.8 * tan(steering_angle)
		var limit := lateral_acceleration_limit / maxf(absf(_speed), 3.0)
		rotate_y(-clampf(yaw_rate, -limit, limit) * step)
	var forward := -global_basis.z
	forward.y = 0.0
	forward = forward.normalized()
	velocity.x = forward.x * _speed
	velocity.z = forward.z * _speed
	velocity.y = -1.5 if is_on_floor() else velocity.y - 24.0 * step
	move_and_slide()
	# Collision response, rather than a hidden speed accumulator, is authoritative.
	_speed = Vector3(velocity.x, 0.0, velocity.z).dot(forward)
	_update_visual(step, steering_angle)
	# No hidden automatic restart: the park has a physical floor, and leaving
	# it is handled by the explicit R reset. QA treats any reset as failure.

func _unhandled_input(event: InputEvent) -> void:
	if read_player_input and _input_router.is_driving_enabled() and _input_router.accept_once(event,&"vehicle_reset"):
		reset_to(_reset_spawn)
		get_viewport().set_input_as_handled()

func _bind_visual() -> void:
	_visual = get_node_or_null("Visual") as Node3D
	_driver_eye = null
	_wheel_spins.clear()
	_front_wheels.clear()
	if _visual == null:
		push_warning("TestVehicle has no Visual node; driving physics remains active")
		return
	_driver_eye = _visual_node("DriverEye")
	_steering_wheel = _visual_node("SteeringWheelSpin")
	_steering_wheel_axis = _measure_steering_axis(_steering_wheel)
	for suffix in ["FL", "FR", "RL", "RR"]:
		var pivot := _visual_node("Wheel" + suffix)
		var spin := _visual_node("Wheel" + suffix + "Spin")
		if pivot == null or spin == null:
			push_warning("Wheel rig is incomplete: Wheel" + suffix)
			continue
		_wheel_spins.append(spin)
		if suffix.begins_with("F"):
			_front_wheels.append(pivot)
	_wheel_radius_m = _measure_wheel_radius()

func _visual_node(node_name: String) -> Node3D:
	if _visual == null:
		return null
	if _visual.name == node_name:
		return _visual
	return _visual.find_child(node_name, true, false) as Node3D

func _measure_steering_axis(spin: Node3D) -> Vector3:
	if spin == null:
		return Vector3(0.0, 0.0, 1.0)
	for child in spin.get_children():
		var mesh_instance := child as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		var arrays := mesh_instance.mesh.surface_get_arrays(0)
		if arrays.is_empty():
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if verts.size() < 3:
			continue
		var world: Array[Vector3] = []
		for v in verts:
			world.append(mesh_instance.global_transform * v)
		var center := spin.global_position
		var p0 := world[0]
		for p in world:
			if p.distance_to(center) > p0.distance_to(center):
				p0 = p
		var p1 := world[0]
		for p in world:
			if p.distance_to(p0) > p1.distance_to(p0):
				p1 = p
		var p2 := world[0]
		var best := 0.0
		for p in world:
			var area := (p1 - p0).cross(p - p0).length()
			if area > best:
				best = area
				p2 = p
		var axis := (p1 - p0).cross(p2 - p0).normalized()
		if not axis.is_finite() or axis.is_zero_approx():
			continue
		axis = (spin.global_basis.inverse() * axis).normalized()
		if axis.z < 0.0:
			axis = -axis
		return axis
	return Vector3(0.0, 0.0, 1.0)


func _measure_wheel_radius() -> float:
	for spin in _wheel_spins:
		for child in spin.get_children():
			var mesh_instance := child as MeshInstance3D
			if mesh_instance == null or mesh_instance.mesh == null:
				continue
			var size := mesh_instance.get_aabb().size
			var radius := maxf(size.y, size.z) * 0.5
			if radius > 0.05:
				return radius
	return 0.31

func _update_visual(step: float, steering_angle: float) -> void:
	if _visual == null:
		return
	if is_on_floor():
		var normal := global_basis.inverse() * get_floor_normal()
		_visual.rotation.x = lerp_angle(_visual.rotation.x, atan2(normal.z, normal.y), minf(1.0, step * 10.0))
		_visual.rotation.z = lerp_angle(_visual.rotation.z, -atan2(normal.x, normal.y), minf(1.0, step * 10.0))
	for spin in _wheel_spins:
		spin.rotation.x += _speed * step / _wheel_radius_m
	for pivot in _front_wheels:
		pivot.rotation.y = -steering_angle
	if is_instance_valid(_steering_wheel):
		_steering_wheel.basis = Basis(_steering_wheel_axis, -steering_angle * 4.0)

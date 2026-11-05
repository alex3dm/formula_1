class_name TestVehicle
extends CharacterBody3D

## Original check vehicle, not an F1 dynamics model. Metres and seconds.
@export var read_player_input: bool = true
@export var maximum_forward_speed: float = 72.0
@export var acceleration: float = 18.0
@export var brake_deceleration: float = 38.0
@export var maximum_reverse_speed: float = 5.0
@export var lateral_acceleration_limit: float = 10.0

var _speed: float = 0.0
var _throttle: float = 0.0
var _steering: float = 0.0
var _smoothed_steering: float = 0.0
var _reverse_wait: float = 0.0
var _reset_spawn := Transform3D.IDENTITY
var _reset_count: int = 0
var _visual: Node3D
var _wheels: Array[Node3D] = []

func _ready() -> void:
	collision_layer = 2
	collision_mask = 1
	floor_snap_length = 0.6
	floor_constant_speed = true
	floor_stop_on_slope = true
	safe_margin = 0.002
	max_slides = 6
	_ensure_inputs()
	_build_original_model()

func _ensure_inputs() -> void:
	var defaults := {
		"vehicle_accelerate": KEY_W, "vehicle_brake_reverse": KEY_S,
		"vehicle_left": KEY_A, "vehicle_right": KEY_D, "vehicle_reset": KEY_R
	}
	for action in defaults:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		var event := InputEventKey.new()
		event.physical_keycode = defaults[action]
		InputMap.action_add_event(action, event)

func set_controls(throttle: float, steering: float) -> void:
	_throttle = clampf(throttle, -1.0, 1.0) if is_finite(throttle) else 0.0
	_steering = clampf(steering, -1.0, 1.0) if is_finite(steering) else 0.0

func get_speed_kph() -> float:
	return absf(_speed) * 3.6

func get_reset_count() -> int:
	return _reset_count

func reset_to(spawn: Transform3D) -> void:
	_reset_count += 1
	global_transform = spawn
	_reset_spawn = spawn
	velocity = Vector3.ZERO
	_speed = 0.0
	_throttle = 0.0
	_steering = 0.0
	_smoothed_steering = 0.0
	_reverse_wait = 0.0
	if is_instance_valid(_visual):
		_visual.rotation = Vector3.ZERO
	reset_physics_interpolation()

func _physics_process(delta: float) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	var step := minf(delta, 0.05)
	if read_player_input:
		if Input.is_action_just_pressed("vehicle_reset"):
			reset_to(_reset_spawn)
			return
		set_controls(Input.get_axis("vehicle_brake_reverse", "vehicle_accelerate"),
			Input.get_axis("vehicle_left", "vehicle_right"))
	if _throttle > 0.0:
		_reverse_wait = 0.0
		if _speed < -0.05:
			_speed = move_toward(_speed, 0.0, brake_deceleration * _throttle * step)
		else:
			_speed = move_toward(_speed, maximum_forward_speed, acceleration * _throttle * step)
	elif _throttle < 0.0:
		if _speed > 0.05:
			_speed = move_toward(_speed, 0.0, brake_deceleration * -_throttle * step)
			_reverse_wait = 0.0
		else:
			_reverse_wait += step
			if _reverse_wait >= 0.25:
				_speed = move_toward(_speed, -maximum_reverse_speed, 6.0 * -_throttle * step)
	else:
		_reverse_wait = 0.0
		_speed = move_toward(_speed, 0.0, 1.5 * step)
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

func _material(color: Color, roughness: float, metallic: float = 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = metallic
	return material

func _box(part_name: String, position_: Vector3, size_: Vector3, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = part_name
	var mesh := BoxMesh.new()
	mesh.size = size_
	instance.mesh = mesh
	instance.material_override = material
	instance.position = position_
	_visual.add_child(instance)
	return instance

func _build_original_model() -> void:
	_visual = get_node_or_null("Visual") as Node3D
	if _visual != null:
		return
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	var paint := _material(Color(0.92, 0.23, 0.035), 0.38, 0.45)
	var dark := _material(Color(0.025, 0.03, 0.035), 0.65)
	var rubber := _material(Color(0.018, 0.02, 0.022), 0.94)
	var metal := _material(Color(0.55, 0.59, 0.63), 0.25, 0.85)
	_box("Body", Vector3(0, 0.49, 0.25), Vector3(0.8, 0.38, 2.8), paint)
	_box("Nose", Vector3(0, 0.38, -1.38), Vector3(0.32, 0.22, 1.2), paint)
	_box("FrontWing", Vector3(0, 0.23, -2.15), Vector3(1.9, 0.09, 0.42), dark)
	_box("RearWing", Vector3(0, 0.80, 1.86), Vector3(1.7, 0.10, 0.38), paint)
	_box("RearWingSupport", Vector3(0, 0.60, 1.86), Vector3(0.12, 0.4, 0.15), dark)
	_box("Seat", Vector3(0, 0.72, 0.55), Vector3(0.46, 0.12, 0.72), dark)
	for sign_ in [-1.0, 1.0]:
		var sign: float = sign_
		_box("Sidepod", Vector3(sign * 0.55, 0.43, 0.55), Vector3(0.40, 0.33, 1.25), paint)
		_box("CockpitRim", Vector3(sign * 0.30, 0.76, 0.35), Vector3(0.10, 0.12, 0.9), dark)
		for front in [true, false]:
			var wheel := Node3D.new()
			wheel.name = ("Front" if front else "Rear") + ("LeftWheel" if sign < 0 else "RightWheel")
			wheel.position = Vector3(sign * 0.9, 0.33, -1.38 if front else 1.35)
			_visual.add_child(wheel)
			_wheels.append(wheel)
			for hub in [false, true]:
				var mesh := CylinderMesh.new()
				mesh.top_radius = 0.17 if hub else 0.33
				mesh.bottom_radius = mesh.top_radius
				mesh.height = 0.31 if hub else 0.28
				mesh.radial_segments = 20
				var instance := MeshInstance3D.new()
				instance.mesh = mesh
				instance.rotation.z = PI / 2.0
				instance.material_override = metal if hub else rubber
				wheel.add_child(instance)

func _update_visual(step: float, steering_angle: float) -> void:
	if _visual == null:
		return
	if is_on_floor():
		var normal := global_basis.inverse() * get_floor_normal()
		_visual.rotation.x = lerp_angle(_visual.rotation.x, atan2(normal.z, normal.y), minf(1.0, step * 10.0))
		_visual.rotation.z = lerp_angle(_visual.rotation.z, -atan2(normal.x, normal.y), minf(1.0, step * 10.0))
	for wheel in _wheels:
		wheel.rotation.x += _speed * step / 0.33
		if str(wheel.name).begins_with("Front"):
			wheel.rotation.y = -steering_angle

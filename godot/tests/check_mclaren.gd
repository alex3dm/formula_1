## Standalone check:
## Godot --headless --path godot --script res://tests/check_mclaren.gd
extends SceneTree

var failures := 0

func check(condition: bool, message: String) -> void:
	if condition:
		print("PASS: ", message)
	else:
		failures += 1
		print("FAIL: ", message)

func _initialize() -> void:
	call_deferred("_run")

func _ticks(count: int) -> void:
	for i in range(count):
		await physics_frame

func _run() -> void:
	var ground_scene := load("res://tests/fixtures/vehicle_ground.tscn") as PackedScene
	check(ground_scene != null, "ground fixture loads")
	if ground_scene == null:
		quit(1)
		return

	var fixture := ground_scene.instantiate() as Node3D
	root.add_child(fixture)

	var car := load("res://scenes/test_vehicle.tscn").instantiate() as CharacterBody3D
	car.set("read_player_input", false)
	fixture.add_child(car)
	var visual := car.get_node_or_null("Visual")
	check(visual != null and visual.find_child("MP45Visual", true, false) != null,
		"test vehicle uses the McLaren visual")
	car.call("reset_to", Transform3D(Basis(), Vector3(0, 0.35, 0)))

	for node_name in ["WheelFL", "WheelFR", "WheelRL", "WheelRR",
			"WheelFLSpin", "WheelFRSpin", "WheelRLSpin", "WheelRRSpin",
			"SteeringWheel", "SteeringWheelSpin", "DriverEye"]:
		check(car.find_child(node_name, true, false) != null, "node exists: " + node_name)

	var front_pivot := car.find_child("WheelFL", true, false) as Node3D
	var front_spin := car.find_child("WheelFLSpin", true, false) as Node3D
	var rear_pivot := car.find_child("WheelRL", true, false) as Node3D
	var rear_spin := car.find_child("WheelRLSpin", true, false) as Node3D
	var steering_wheel := car.find_child("SteeringWheelSpin", true, false) as Node3D
	var driver_eye := car.find_child("DriverEye", true, false) as Node3D
	check(front_pivot != null and front_spin != null, "front wheel rig exists")
	check(rear_pivot != null and rear_spin != null, "rear wheel rig exists")
	if front_pivot == null or front_spin == null or rear_pivot == null or rear_spin == null:
		quit(1)
		return

	await _ticks(20)
	check(car.is_on_floor(), "car settles on the ground")
	var view: Transform3D = car.call("get_driver_view")
	check(driver_eye != null and view.origin.distance_to(driver_eye.global_position) < 0.01,
		"driver view follows DriverEye")

	var front_spin_before := front_spin.rotation.x
	var rear_spin_before := rear_spin.rotation.x
	car.call("set_controls", 1.0, 0.0)
	await _ticks(60)
	check(float(car.call("get_speed_kph")) > 20.0, "car accelerates")
	check(car.global_position.z < -2.0, "local minus-Z is forward")
	check(absf(front_spin.rotation.x - front_spin_before) > 0.01, "front wheels roll")
	check(absf(rear_spin.rotation.x - rear_spin_before) > 0.01, "rear wheels roll")

	var steer_before := front_pivot.rotation.y
	car.call("reset_to", Transform3D(Basis(), Vector3(0, 0.35, 0)))
	var steering_wheel_before := steering_wheel.quaternion if steering_wheel != null else Quaternion.IDENTITY
	check(steering_wheel != null and steering_wheel_before.is_equal_approx(Quaternion.IDENTITY),
		"reset centers the steering wheel")
	car.call("set_controls", 0.0, 1.0)
	await _ticks(60)
	check(absf(front_pivot.rotation.y - steer_before) > 0.01, "front wheels steer")
	check(is_zero_approx(rear_pivot.rotation.y), "rear wheels do not steer")
	if steering_wheel != null:
		check(not steering_wheel.quaternion.is_equal_approx(steering_wheel_before),
			"cockpit steering wheel turns")
	check(absf(car.global_position.x) < 0.01 and absf(car.global_position.z) < 0.01,
		"stationary steering does not translate the car")

	print("MCLAREN WHEEL CHECK: ", "PASSED" if failures == 0 else "FAILED (%d)" % failures)
	quit(0 if failures == 0 else 1)

extends RefCounted

const Helpers = preload("res://tests/test_helpers.gd")

func _ticks(tree: SceneTree, count: int) -> void:
	for i in range(count):
		await tree.physics_frame

func _pose(position: Vector3, forward: Vector3 = Vector3.FORWARD) -> Transform3D:
	return Transform3D(Basis.looking_at(forward.normalized(), Vector3.UP), position)

func _signed_speed(car: CharacterBody3D) -> float:
	return car.velocity.dot(-car.global_basis.z)

func test_corner_limit_slows_held_gas(tree: SceneTree, t: RefCounted, car: CharacterBody3D, spawn: Transform3D) -> void:
	car.call("prepare_rolling_start",spawn,20.0)
	car.call("set_controls",1.0,0.0,8.0)
	var previous_speed := _signed_speed(car)
	var largest_speed_drop := 0.0
	for tick in range(30):
		await tree.physics_frame
		var speed := _signed_speed(car)
		largest_speed_drop = maxf(largest_speed_drop,previous_speed-speed)
		previous_speed = speed
	t.expect(previous_speed > 8.0 and previous_speed < 18.0, "corner limit decelerates despite held gas")
	t.expect(largest_speed_drop <= 0.35, "corner limit does not snap speed down in one physics tick")
	t.expect(car.global_position.z < spawn.origin.z-1.0 and car.global_basis.is_equal_approx(spawn.basis),
		"corner braking still moves the body and does not steer")
	car.call("set_controls",1.0,0.0)
	await _ticks(tree,15)
	t.expect(_signed_speed(car) > previous_speed+1.0, "ordinary controls release the previous corner limit")

func test_corner_limit_skips_adequate_speed(tree: SceneTree, t: RefCounted, car: CharacterBody3D, spawn: Transform3D) -> void:
	car.call("prepare_rolling_start",spawn,6.0)
	car.call("set_controls",0.0,0.0)
	await _ticks(tree,30)
	var normal_coast := _signed_speed(car)
	car.call("prepare_rolling_start",spawn,6.0)
	car.call("set_controls",0.0,0.0,8.0)
	await _ticks(tree,30)
	t.expect(absf(_signed_speed(car)-normal_coast) < 0.05 and _signed_speed(car) <= 6.0,
		"a car below the limit coasts normally with no added power")

	car.call("prepare_rolling_start",spawn,20.0)
	car.call("set_controls",0.0,0.0)
	await _ticks(tree,30)
	var fast_coast := _signed_speed(car)
	car.call("prepare_rolling_start",spawn,20.0)
	car.call("set_controls",0.0,0.0,8.0)
	await _ticks(tree,30)
	var assisted_coast := _signed_speed(car)
	t.expect(assisted_coast > 0.0 and assisted_coast < fast_coast-2.0, "coasting above the limit also slows the car")
	car.call("set_controls",1.0,0.0,NAN)
	await _ticks(tree,15)
	t.expect(_signed_speed(car) > assisted_coast+1.0, "invalid corner limit clears the previous restriction")

func test_corner_limit_preserves_manual_brake_and_reverse(tree: SceneTree, t: RefCounted, car: CharacterBody3D, spawn: Transform3D) -> void:
	car.call("prepare_rolling_start",spawn,12.0)
	car.call("set_controls",-1.0,0.0,8.0)
	await _ticks(tree,2)
	t.expect(_signed_speed(car) < 11.2, "manual brake can decelerate harder than the corner limit")
	await _ticks(tree,160)
	t.expect(_signed_speed(car) < -0.2, "held manual brake still engages reverse after stopping")
	car.call("reset_to",spawn)
	car.call("set_controls",0.0,0.0,8.0)
	await _ticks(tree,60)
	t.expect(absf(_signed_speed(car)) < 0.05, "corner limit on its own does not engage reverse from rest")

func test_fractional_brake_never_weakens_corner_braking(tree: SceneTree, t: RefCounted, car: CharacterBody3D, spawn: Transform3D) -> void:
	var speeds: Array[float] = []
	for strength: float in [0.0,0.05,0.25,1.0]:
		car.call("prepare_rolling_start",spawn,20.0)
		car.call("set_controls",-strength,0.0,8.0)
		await _ticks(tree,18)
		speeds.append(_signed_speed(car))
	t.expect(speeds[1] <= speeds[0]+0.05 and speeds[2] <= speeds[0]+0.05,
		"light manual brake must not slow the car less than lifting both pedals: "+str(speeds))
	t.expect(speeds[2] <= speeds[1]+0.05 and speeds[3] < speeds[2]-0.5,
		"greater manual braking stays monotone and can exceed the assistance: "+str(speeds))

func _rim_normal(mesh_node: MeshInstance3D, center: Vector3) -> Vector3:
	var arrays := mesh_node.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var world: Array[Vector3] = []
	for v in verts:
		world.append(mesh_node.global_transform * v)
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
	return (p1 - p0).cross(p2 - p0).normalized()

func run(tree: SceneTree, t: RefCounted) -> void:
	var scene_exists := FileAccess.file_exists("res://scenes/test_vehicle.tscn")
	var script_exists := FileAccess.file_exists("res://scripts/test_vehicle.gd")
	var main_exists := FileAccess.file_exists("res://scenes/main.tscn")
	t.expect(scene_exists, "original test-car scene exists")
	t.expect(script_exists, "physical test-car controller exists")
	t.expect(main_exists, "actual playable assembly scene exists")
	if not (scene_exists and script_exists and main_exists):
		return
	var car_scene := load("res://scenes/test_vehicle.tscn") as PackedScene
	var ground_scene := load("res://tests/fixtures/vehicle_ground.tscn") as PackedScene
	t.expect(car_scene != null and ground_scene != null, "vehicle and real floor fixture load")
	if car_scene == null or ground_scene == null:
		return
	var fixture := ground_scene.instantiate() as Node3D
	tree.root.add_child(fixture)
	var car := car_scene.instantiate() as CharacterBody3D
	car.set("read_player_input", false)
	fixture.add_child(car)
	var spawn := _pose(Vector3(0, 0.35, 0))
	car.call("reset_to", spawn)
	t.expect(car.global_transform.is_equal_approx(spawn), "reset preserves requested pose")
	t.expect(car.velocity.is_zero_approx(), "reset clears physical velocity")
	t.expect(is_zero_approx(float(car.call("get_speed_kph"))), "reset clears displayed speed")
	t.expect(car.has_method("get_reset_count"), "vehicle exposes an actual reset counter")
	if car.has_method("get_reset_count"):
		var resets_before: int = car.call("get_reset_count")
		car.call("reset_to", spawn)
		t.expect(car.call("get_reset_count") == resets_before + 1, "reset_to increments the actual reset counter")
	t.expect(car.has_method("prepare_rolling_start"), "vehicle supports initial rolling state")
	if car.has_method("prepare_rolling_start"):
		car.call("prepare_rolling_start", spawn, 120.0 / 3.6)
		t.expect(is_equal_approx(float(car.call("get_speed_kph")),120.0), "initial rolling speed is exact")
		t.expect(is_equal_approx(car.velocity.dot(-car.global_basis.z),120.0/3.6), "rolling internal and physical speeds agree")
		car.call("reset_to",spawn)
	# The collider must still fit through a 2.3 m walled corridor.
	var corridor: Array[StaticBody3D] = []
	for side in [-1.65, 1.65]:
		var corridor_wall := StaticBody3D.new()
		corridor_wall.position = Vector3(side, 3.0, 0.0)
		var corridor_shape := BoxShape3D.new()
		corridor_shape.size = Vector3(1.0, 6.0, 40.0)
		var corridor_collision := CollisionShape3D.new()
		corridor_collision.shape = corridor_shape
		corridor_wall.add_child(corridor_collision)
		fixture.add_child(corridor_wall)
		corridor.append(corridor_wall)
	car.call("reset_to", spawn)
	car.call("set_controls", 1.0, 0.0)
	await _ticks(tree, 120)
	t.expect(car.global_position.z < -5.0,
		"2.3 m walled corridor remains drivable")
	car.call("set_controls", 0.0, 0.0)
	for corridor_wall in corridor:
		corridor_wall.queue_free()
	await tree.process_frame
	car.call("reset_to", spawn)
	var visual := car.get_node_or_null("Visual") as Node3D
	t.expect(visual != null, "McLaren visual is instanced")
	var driver_eye: Node3D = null
	if visual != null:
		for node_name in ["WheelFL", "WheelFR", "WheelRL", "WheelRR",
				"WheelFLSpin", "WheelFRSpin", "WheelRLSpin", "WheelRRSpin", "DriverEye"]:
			t.expect(visual.find_child(node_name, true, false) != null, "McLaren node exists: " + node_name)
		t.expect(visual.find_child("MP45Visual", true, false) != null, "McLaren visual contains the imported car")
		driver_eye = visual.find_child("DriverEye", true, false) as Node3D
		var collider := car.get_node("CollisionShape3D").shape as BoxShape3D
		var max_x := -INF
		var max_z := -INF
		for node in visual.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := node as MeshInstance3D
			var arrays := mesh_instance.mesh.surface_get_arrays(0)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for vertex in verts:
				var local := car.to_local(mesh_instance.global_transform * vertex)
				max_x = maxf(max_x, absf(local.x))
				max_z = maxf(max_z, absf(local.z))
		t.expect(collider != null and max_x <= collider.size.x * 0.5 + 0.01,
			"visual width fits inside the collision box")
		t.expect(collider != null and max_z <= collider.size.z * 0.5 + 0.01,
			"visual length fits inside the collision box")
	t.expect(car.has_method("get_driver_view"), "vehicle exposes the McLaren driver view")
	if driver_eye != null and car.has_method("get_driver_view"):
		var view: Transform3D = car.call("get_driver_view")
		t.expect(view.origin.distance_to(driver_eye.global_position) < 0.01,
			"driver view follows the McLaren DriverEye")
	var front_spin := car.find_child("WheelFLSpin", true, false) as Node3D
	var rear_spin := car.find_child("WheelRLSpin", true, false) as Node3D
	var spin_before := front_spin.rotation.x if front_spin != null else 0.0
	var rear_spin_before := rear_spin.rotation.x if rear_spin != null else 0.0
	car.call("set_controls", 1.0, 0.0)
	await _ticks(tree, 60)
	t.expect(float(car.call("get_speed_kph")) > 20.0, "accelerates during 60 real physics ticks")
	t.expect(car.is_on_floor(), "keeps real road contact after acceleration")
	t.expect(car.global_position.z < -2.0, "local minus-Z is forward")
	if front_spin != null:
		t.expect(absf(front_spin.rotation.x - spin_before) > 0.01, "front wheels roll while driving")
	if rear_spin != null:
		t.expect(absf(rear_spin.rotation.x - rear_spin_before) > 0.01, "rear wheels roll while driving")

	# Steering alone must not turn a stationary body in place, but front wheels must pivot.
	var front_pivot := car.find_child("WheelFL", true, false) as Node3D
	var rear_pivot := car.find_child("WheelRL", true, false) as Node3D
	var steering_wheel := car.find_child("SteeringWheelSpin", true, false) as Node3D
	var steering_wheel_mesh := car.find_child("steering wheel", true, false) as MeshInstance3D
	t.expect(steering_wheel != null, "steering wheel pivot exists")
	var steering_wheel_before := steering_wheel.quaternion if steering_wheel != null else Quaternion.IDENTITY
	var steering_normal_before := Vector3.ZERO
	var steer_before := front_pivot.rotation.y if front_pivot != null else 0.0
	car.call("reset_to", spawn)
	if steering_wheel_mesh != null and steering_wheel != null:
		steering_normal_before = _rim_normal(steering_wheel_mesh, steering_wheel.global_position)
	car.call("set_controls", 0.0, 1.0)
	await _ticks(tree, 60)
	t.expect(car.global_basis.is_equal_approx(spawn.basis), "stationary steering preserves heading")
	t.expect(absf(car.global_position.x) < 0.01 and absf(car.global_position.z) < 0.01, "stationary steering does not translate")
	if front_pivot != null:
		t.expect(absf(front_pivot.rotation.y - steer_before) > 0.01, "front wheels steer while stationary")
	if rear_pivot != null:
		t.expect(is_zero_approx(rear_pivot.rotation.y), "rear wheels never steer")
	if steering_wheel != null:
		t.expect(not steering_wheel.quaternion.is_equal_approx(steering_wheel_before),
			"cockpit steering wheel turns with steering input")
	if steering_wheel_mesh != null and steering_wheel != null:
		var steering_normal_after := _rim_normal(steering_wheel_mesh, steering_wheel.global_position)
		t.expect(steering_normal_before.dot(steering_normal_after) > 0.99,
			"cockpit steering wheel turns in its own plane")

	# Reset must clear the *internal* control/smoothing state, not just velocity.
	car.call("set_controls", 1.0, 0.7)
	await _ticks(tree, 90)
	car.call("reset_to", spawn)
	if steering_wheel != null:
		t.expect(steering_wheel.quaternion.is_equal_approx(Quaternion.IDENTITY), "reset centers the steering wheel")
	t.expect(car.global_transform.is_equal_approx(spawn) and car.velocity.is_zero_approx(), "moving reset pose and velocity")
	await _ticks(tree, 40)
	t.expect(float(car.call("get_speed_kph")) < 0.05, "reset leaves no held throttle/internal speed")
	t.expect(car.global_basis.is_equal_approx(spawn.basis), "reset leaves no held steering")

	# S must brake first; reverse is a later, distinct phase.
	car.call("reset_to", spawn)
	car.call("set_controls", 1.0, 0.0)
	await _ticks(tree, 90)
	var before: float = car.call("get_speed_kph")
	car.call("set_controls", -1.0, 0.0)
	await _ticks(tree, 2)
	t.expect(car.velocity.dot(-car.global_basis.z) >= 0.0, "S does not reverse instantly at speed")
	t.expect(float(car.call("get_speed_kph")) < before, "S brakes positive speed")
	await _ticks(tree, 160)
	t.expect(car.velocity.dot(-car.global_basis.z) < -0.2, "held S reverses only after stopping")

	var has_corner_limit := false
	for method in car.get_method_list():
		if method.name == "set_controls":
			has_corner_limit = method.args.size() == 3
			break
	t.expect(has_corner_limit, "physical controls accept a corner speed limit")
	if has_corner_limit:
		await test_corner_limit_slows_held_gas(tree,t,car,spawn)
		await test_corner_limit_skips_adequate_speed(tree,t,car,spawn)
		await test_corner_limit_preserves_manual_brake_and_reverse(tree,t,car,spawn)
		await test_fractional_brake_never_weakens_corner_braking(tree,t,car,spawn)

	# Swept CharacterBody motion at genuine accumulated high speed, no teleports.
	var wall := StaticBody3D.new()
	wall.position = Vector3(0, 3, -180)
	var shape := BoxShape3D.new()
	shape.size = Vector3(40, 6, 1)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	wall.add_child(collision)
	fixture.add_child(wall)
	car.call("reset_to", spawn)
	car.call("set_controls", 1.0, 0.0)
	var peak_speed: float = 0
	var minimum_z: float = 0
	for i in range(360):
		await tree.physics_frame
		peak_speed = maxf(peak_speed, float(car.call("get_speed_kph")))
		minimum_z = minf(minimum_z, car.global_position.z)
		if i == 200:
			car.call("_physics_process", 0.5)
	t.expect(peak_speed > 120.0, "wall test genuinely reaches high speed")
	t.expect(minimum_z > -180.0, "high-speed/frame-spike motion never tunnels through wall")
	t.expect(car.global_position.is_finite() and car.velocity.is_finite(), "frame spike leaves finite vehicle state")
	var wall_stop_z := car.global_position.z
	car.call("set_controls", -1.0, 0.0)
	await _ticks(tree, 90)
	t.expect(car.global_position.z > wall_stop_z + 1.0,
		"car reverses away from a frontal wall")
	wall.queue_free()
	await tree.process_frame

	# Replace the flat fixture with one real combined pitch/bank surface.
	fixture.get_node("Floor").queue_free()
	await tree.process_frame
	var ramp := StaticBody3D.new()
	ramp.position = Vector3(0, 5, 0)
	ramp.rotation = Vector3(0.08, 0, 0.06)
	var ramp_shape := BoxShape3D.new()
	ramp_shape.size = Vector3(100, 1, 400)
	var ramp_collision := CollisionShape3D.new()
	ramp_collision.shape = ramp_shape
	ramp.add_child(ramp_collision)
	fixture.add_child(ramp)
	car.call("reset_to", _pose(Vector3(0, 10, 50)))
	await _ticks(tree, 120)
	car.call("set_controls", 1.0, 0.0)
	await _ticks(tree, 120)
	t.expect(car.is_on_floor(), "banked and sloped fixture retains contact")
	t.expect(car.global_position.y > 2 and car.global_position.z < 40, "vehicle actually climbs accepted slope")
	t.expect(car.velocity.is_finite(), "slope motion is finite")
	car.call("reset_to", _pose(Vector3(0, 10, 50)))
	await _ticks(tree, 120)
	var parked := car.global_position
	await _ticks(tree, 120)
	t.expect(car.global_position.distance_to(parked) < 0.02, "reset vehicle stays parked on a slope without input")
	t.expect(car.is_on_floor() and float(car.call("get_speed_kph")) < 0.1, "stationary slope support retains floor and zero speed")
	fixture.queue_free()
	await tree.process_frame
	await tree.physics_frame

	# Actual exported start, open pit straight and banked T3: contacts, not a lap claim.
	var track_scene := load("res://scenes/track_root.tscn") as PackedScene
	var loader := track_scene.instantiate() as Node3D
	tree.root.add_child(loader)
	await tree.physics_frame
	await tree.physics_frame
	var manifest: Dictionary = loader.call("get_manifest")
	var actual_car := car_scene.instantiate() as CharacterBody3D
	actual_car.set("read_player_input", false)
	loader.add_child(actual_car)
	var route: Array = manifest["route_samples"]
	var pit: Array = manifest["pit_samples"]
	var probes: Array[Dictionary] = [
		{"position": manifest["spawn_position"], "forward": manifest["spawn_forward"]},
		pit[pit.size() / 2], route[800]
	]
	for i in range(probes.size()):
		var probe := probes[i]
		var position := Helpers.vector(probe["position"]) + Vector3.UP * 0.2
		var forward := Helpers.vector(probe["forward"])
		actual_car.call("reset_to", _pose(position, forward))
		await _ticks(tree, 40)
		actual_car.call("set_controls", 0.25, 0.0)
		await _ticks(tree, 90)
		t.expect(actual_car.is_on_floor(), "actual start/pit/T3 driving contact: " + str(i))
		t.expect(actual_car.global_position.is_finite(), "actual section finite pose: " + str(i))
	loader.queue_free()
	await tree.process_frame
	var main_scene := load("res://scenes/main.tscn") as PackedScene
	var main := main_scene.instantiate() as Node3D
	tree.root.add_child(main)
	var main_car := main.get_node("TestVehicle") as CharacterBody3D
	main_car.set("read_player_input", false)
	await _ticks(tree, 35)
	var expected_spawn := Helpers.vector(manifest["spawn_position"])
	t.expect(Vector2(main_car.global_position.x, main_car.global_position.z).distance_to(Vector2(expected_spawn.x, expected_spawn.z)) < 0.01,
		"main scene uses source-derived starting position")
	t.expect(main_car.is_on_floor(), "main scene vehicle settles on actual start")
	t.expect(main.has_node("Daylight") and main.has_node("WorldEnvironment"), "main scene provides dry daylight environment")
	var keys := {"vehicle_accelerate": KEY_W, "vehicle_brake_reverse": KEY_S,
		"vehicle_left": KEY_A, "vehicle_right": KEY_D, "vehicle_reset": KEY_R}
	for action in keys:
		var physical: bool = false
		for event in InputMap.action_get_events(action):
			if event is InputEventKey and event.physical_keycode == keys[action]:
				physical = true
		t.expect(physical, "physical layout-independent vehicle key: " + str(action))
	# Characterize the actual keyboard path too, with deliberately mismatched
	# logical and physical keys. The OS keyboard layout must not steer the car.
	main_car.set("read_player_input", true)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_W
	key.keycode = KEY_Q
	key.pressed = true
	Input.parse_input_event(key)
	await _ticks(tree, 30)
	t.expect(float(main_car.call("get_speed_kph")) > 5.0, "physical W accelerates despite different logical key")
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	await _ticks(tree, 2)
	key = InputEventKey.new()
	key.physical_keycode = KEY_R
	key.keycode = KEY_K
	key.pressed = true
	Input.parse_input_event(key)
	await _ticks(tree, 2)
	t.expect(Vector2(main_car.global_position.x, main_car.global_position.z).distance_to(Vector2(expected_spawn.x, expected_spawn.z)) < 0.01,
		"physical R returns to safe source spawn")
	t.expect(float(main_car.call("get_speed_kph")) < 0.05, "physical R clears speed")
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	await (load("res://tests/test_guardrail.gd") as Script).new().run(tree, t, main)
	main.queue_free()
	await tree.process_frame

extends RefCounted

const Route = preload("res://scripts/race_route.gd")

func _roll(tree: SceneTree, runtime: Node, t: RefCounted, press_keys: bool) -> void:
	t.expect(runtime.start("ivan").ok, "rolling start begins")
	var car: CharacterBody3D = runtime.get_vehicle()
	var origin := car.global_position
	var previous := origin
	var maximum_step := 0.0
	if press_keys:
		for action in ["vehicle_accelerate","vehicle_left","vehicle_reset"]:
			Input.action_press(action)
	for tick in range(360):
		await tree.physics_frame
		maximum_step = maxf(maximum_step,car.global_position.distance_to(previous))
		previous = car.global_position
		if runtime.snapshot().phase == "running":
			break
	for action in ["vehicle_accelerate","vehicle_left","vehicle_reset"]:
		Input.action_release(action)
	if runtime.snapshot().phase != "running":
		print("ROLL DIAGNOSTIC: ", {"state":runtime.snapshot(),"origin":origin,"position":car.global_position,"distance":car.global_position.distance_to(origin),"speed":car.call("get_speed_kph"),"hint":runtime.get("_hint"),"floor":car.is_on_floor(),"car_process":car.is_physics_processing(),"world_mode":runtime.get_node("World").process_mode})
	t.expect(runtime.snapshot().phase == "running", "physical lead-in crosses line")
	t.expect(runtime.snapshot().lap_number == 1 and runtime.snapshot().lap_times_ms.is_empty(), "lead-in is not lap one result")
	t.expect(absf(float(car.call("get_speed_kph"))-120.0) <= 1.0, "repeatable 120 kmh at timing line")
	t.expect(car.global_position.distance_to(origin) > 73 and car.global_position.distance_to(origin) < 78, "75 metres of straight physical lead-in")
	t.expect(maximum_step < 1.6, "no teleport during lead-in")
	t.expect(car.call("get_rescue_count") == 0, "held R ignored during lead-in")

func run(tree: SceneTree, t: RefCounted) -> void:
	var packed := load("res://scenes/time_attack.tscn") as PackedScene
	t.expect(packed != null, "physical time attack scene exists")
	if packed == null:
		return
	var runtime := packed.instantiate()
	tree.root.add_child(runtime)
	await tree.physics_frame
	await _roll(tree,runtime,t,true)
	var car: CharacterBody3D = runtime.get_vehicle()
	var reset_count: int = car.call("get_reset_count")
	var before: Dictionary = runtime.snapshot()
	runtime.request_rescue()
	t.expect(float(car.call("get_speed_kph")) < 0.1, "manual rescue stops car")
	for tick in range(3):
		await tree.physics_frame
	t.expect(runtime.snapshot().driver_id == "ivan" and runtime.snapshot().lap_number == before.lap_number and runtime.snapshot().lap_times_ms == before.lap_times_ms, "manual rescue retains result owner and progress")
	t.expect(runtime.snapshot().elapsed_lap_ms > before.elapsed_lap_ms, "rescue time counts")
	t.expect(car.call("get_reset_count") == reset_count, "rescue does not use manual reset")
	var route := Route.new()
	var manifest: Dictionary = runtime.get_node("World/TrackRoot").call("get_manifest")
	route.configure(manifest)
	var point := route.project(car.global_position,0.0)
	# Arrange a separate off-track recovery case before observing its return.
	car.global_position += (-point.pose.basis.x)*(float(point.left_width_m)+12.0)
	var rescues: int = car.call("get_rescue_count")
	for tick in range(20):
		await tree.physics_frame
		if car.call("get_rescue_count") > rescues:
			break
	t.expect(car.call("get_rescue_count") == rescues+1, "automatic off-track return fires once")
	t.expect(runtime.snapshot().lap_number == 1 and runtime.snapshot().lap_times_ms.is_empty(), "off-track transfer does not invent a finish")
	runtime.queue_free()
	await tree.process_frame
	# Boundary integration: arrange the real session's earned progress, then
	# observe only the final physical metres. This is not a claimed full lap.
	for side in [-2.0,2.0]:
		runtime = packed.instantiate()
		runtime.set("player_input_enabled",false)
		tree.root.add_child(runtime)
		await tree.physics_frame
		await _roll(tree,runtime,t,false)
		car = runtime.get_vehicle()
		var model: RefCounted = runtime.get("_session")
		for progress in [0.25,0.5,0.75]:
			model.tick(1.0,route.get_length_m()*progress)
		car.call("rescue_to",route.point_at(side).pose)
		runtime.request_rescue()
		var rescued_s: float = route.project(car.global_position,route.get_length_m()-5.0).s_m
		t.expect(absf(float(rescued_s)-(route.get_length_m()-5.0)) < 0.5, "armed return on either side is before finish")
		await tree.physics_frame
		car.call("set_controls",1.0,0.0)
		for tick in range(240):
			await tree.physics_frame
			if runtime.snapshot().lap_times_ms.size() == 1:
				break
		t.expect(runtime.snapshot().lap_times_ms.size() == 1 and runtime.snapshot().lap_number == 2, "natural metres after return finish exactly once")
		runtime.queue_free()
		await tree.process_frame

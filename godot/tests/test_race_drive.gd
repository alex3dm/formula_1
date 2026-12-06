extends RefCounted

const Route = preload("res://scripts/race_route.gd")
const Helpers = preload("res://tests/test_helpers.gd")

func _roll(tree: SceneTree, runtime: Node, t: RefCounted, press_keys: bool) -> void:
	var car: CharacterBody3D = runtime.get_vehicle()
	var before_rescues: int = car.call("get_rescue_count")
	t.expect(runtime.start("ivan").ok, "rolling start begins")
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
	t.expect(car.call("get_rescue_count") == before_rescues, "held R adds no rescue during lead-in")

func _mount_race(tree: SceneTree, t: RefCounted, packed: PackedScene, track_id: String) -> TimeAttackController:
	var runtime := packed.instantiate() as TimeAttackController
	var configured := runtime.configure_track(track_id)
	t.expect(configured.ok, "physical corner setup selects "+track_id)
	if not configured.ok:
		runtime.free()
		return null
	tree.root.add_child(runtime)
	await tree.physics_frame
	await _roll(tree,runtime,t,false)
	if runtime.snapshot().phase != "running":
		runtime.free()
		return null
	return runtime

func _manifest(runtime: TimeAttackController) -> Dictionary:
	return runtime.get_node("World/TrackRoot").call("get_manifest")

func _turn_s(manifest: Dictionary, turn_id: int) -> float:
	for turn: Dictionary in manifest.turns:
		if int(turn.id) == turn_id:
			return fposmod(float(turn.s_m)-float(manifest.line_annotations.control_line_s_m),
				float(manifest.measured_length_m))
	return NAN

func _arrange_sector(runtime: TimeAttackController, sample: Dictionary, speed_kph: float, wrong_way: bool = false) -> void:
	var pose: Transform3D = sample.pose
	if wrong_way:
		pose.basis = Basis.looking_at(pose.basis.z,Vector3.UP)
	var car := runtime.get_vehicle() as TestVehicle
	car.prepare_rolling_start(pose,speed_kph/3.6)
	runtime.set("_hint",sample.s_m)
	runtime.set("_lane",sample.lane)
	runtime.set("_previous",car.global_position)
	runtime.set("_discontinuous",true)

func _body_speed_kph(car: CharacterBody3D) -> float:
	return Vector2(car.velocity.x,car.velocity.z).length()*3.6

func _drive_corner(tree: SceneTree, t: RefCounted, runtime: TimeAttackController, s: float, exit_s: float,
		max_ticks: int = 900) -> Array[Vector2]:
	var car := runtime.get_vehicle() as TestVehicle
	var route: RaceRoute = runtime.get("_route")
	var half_lap := route.get_length_m()*0.5
	var router := tree.root.get_node("RaceInputRouter")
	var previous := car.global_position
	var resets := car.get_reset_count()
	var rescues := car.get_rescue_count()
	var maximum_step := 0.0
	var maximum_outside := -INF
	var barrier_hit := false
	var motion: Array[Vector2] = [Vector2(s,_body_speed_kph(car))]
	Input.action_press("vehicle_accelerate")
	for tick in range(max_ticks):
		var speed := _body_speed_kph(car)/3.6
		var target: Vector3 = route.point_at(s+clampf(3.0+speed*0.35,3.0,12.0)).pose.origin
		var local := car.global_transform.affine_inverse()*target
		var angle := atan2(2.0*2.8*local.x,maxf(local.x*local.x+local.z*local.z,0.1))
		router.set_touch_axes(Vector2(0,clampf(angle*(1.0+speed/30.0)/0.55,-1,1)))
		await tree.physics_frame
		maximum_step = maxf(maximum_step,car.global_position.distance_to(previous))
		previous = car.global_position
		var position := route.project(car.global_position,s,"main")
		if position.is_empty() or position.lane != "main":
			break
		s += wrapf(float(position.s_m)-s,-half_lap,half_lap)
		motion.append(Vector2(s,_body_speed_kph(car)))
		maximum_outside = maxf(maximum_outside,float(position.outside_m))
		for i in range(car.get_slide_collision_count()):
			var hit := car.get_slide_collision(i)
			if hit.get_normal().y < 0.5 and hit.get_collider().get_meta("extras",{}).get("generator_part") != "road":
				barrier_hit = true
		if s >= exit_s or barrier_hit or maximum_outside > 0 or car.get_rescue_count() != rescues:
			break
	Input.action_release("vehicle_accelerate")
	router.clear_touch_axes()
	var label: String = runtime.snapshot().track_id
	t.expect(s >= exit_s,"%s reaches the real corner exit (%.2f/%.2f m)" % [label,s,exit_s])
	t.expect(maximum_outside <= -0.9 and not barrier_hit,
		"%s stays inside the road without hitting a barrier (outside %.2f m, contact=%s)" % [label,maximum_outside,barrier_hit])
	t.expect(maximum_step <= 72.0/60.0+0.25 and car.get_reset_count() == resets and car.get_rescue_count() == rescues,
		label+" corner has continuous physical motion without reset or rescue")
	return motion

func _speed_at(motion: Array[Vector2], station: float) -> float:
	for sample in motion:
		if sample.x >= station:
			return sample.y
	return NAN

func _verify_corner_sector(tree: SceneTree, t: RefCounted, packed: PackedScene, track_id: String,
		first_turn: int, last_turn: int, exit_distance: float, max_ticks: int = 900) -> Array[Vector2]:
	var runtime := await _mount_race(tree,t,packed,track_id)
	if runtime == null:
		return []
	var route: RaceRoute = runtime.get("_route")
	var manifest := _manifest(runtime)
	var label := "%s T%d–T%d" % [track_id,first_turn,last_turn]
	var first_apex := _turn_s(manifest,first_turn)
	var last_apex := _turn_s(manifest,last_turn)
	t.expect(is_finite(first_apex) and is_finite(last_apex),label+" fixture has actual corner annotations")
	if not is_finite(first_apex) or not is_finite(last_apex):
		runtime.free()
		return []
	var entry_s := first_apex-15.0
	var exit_s := last_apex+exit_distance
	var approach_s := first_apex-160.0
	_arrange_sector(runtime,route.point_at(approach_s),120.0)
	var motion := await _drive_corner(tree,t,runtime,approach_s,exit_s,max_ticks)
	var approach_peak := 0.0
	var corner_minimum := INF
	var between_apex_peak := 0.0
	for sample in motion:
		if sample.x < entry_s:
			approach_peak = maxf(approach_peak,sample.y)
		elif sample.x <= last_apex+25.0:
			corner_minimum = minf(corner_minimum,sample.y)
		if sample.x >= first_apex+12.0 and sample.x <= last_apex-8.0:
			between_apex_peak = maxf(between_apex_peak,sample.y)
	var entry_speed := _speed_at(motion,entry_s)
	var first_apex_speed := _speed_at(motion,first_apex)
	var last_apex_speed := _speed_at(motion,last_apex)
	var exit_speed := _speed_at(motion,exit_s)
	print("CORNER ASSIST %s km/h: peak=%.1f entry=%.1f apex=%.1f/%.1f exit=%.1f between=%.1f" %
		[label,approach_peak,entry_speed,first_apex_speed,last_apex_speed,exit_speed,between_apex_peak])
	t.expect(approach_peak > 125.0,label+" approach reaches a fast entry")
	t.expect(approach_peak-entry_speed > 20.0,label+" speed drops before the corner with gas held")
	t.expect(exit_speed-corner_minimum > 15.0,label+" accelerates again with gas held through the exit")
	if last_turn == first_turn+1:
		t.expect(is_finite(last_apex_speed) and between_apex_peak < maxf(first_apex_speed,last_apex_speed)+25.0,
			label+" does not lurch forward between the two chicane apices")
	runtime.free()
	await tree.process_frame
	return motion

func test_held_gas_brakes_in_real_corners(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	await _verify_corner_sector(tree,t,packed,"sochi-2021",2,2,85.0)
	await _verify_corner_sector(tree,t,packed,"monza-2026",1,2,70.0)

func test_roggia_holds_speed_between_apices(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	await _verify_corner_sector(tree,t,packed,"monza-2026",4,5,85.0)

func test_ascari_stays_steerable_with_gas_held(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	var motion := await _verify_corner_sector(tree,t,packed,"monza-2026",8,10,85.0,1400)
	var middle_speed := _speed_at(motion,3930.0)
	print("ASCARI MIDDLE: %.1f km/h at 3930 m" % middle_speed)
	t.expect(middle_speed > 0.0 and middle_speed < 110.0,"Ascari stays at a steerable speed through the middle bend")

func _hold_gas(tree: SceneTree, ticks: int) -> void:
	Input.action_press("vehicle_accelerate")
	for tick in range(ticks):
		await tree.physics_frame
	Input.action_release("vehicle_accelerate")

func _sochi_launch_speed(tree: SceneTree, t: RefCounted, packed: PackedScene, player_controls: bool) -> float:
	var runtime := await _mount_race(tree,t,packed,"sochi-2021")
	if runtime == null:
		return NAN
	var car := runtime.get_vehicle() as TestVehicle
	runtime.player_input_enabled = player_controls
	if player_controls:
		Input.action_press("vehicle_accelerate")
	else:
		car.set_controls(1.0,0.0)
	for tick in range(220):
		await tree.physics_frame
		if float(runtime.get("_hint")) >= 150.0:
			break
	Input.action_release("vehicle_accelerate")
	var speed := _body_speed_kph(car)
	t.expect(float(runtime.get("_hint")) >= 150.0 and car.get_rescue_count() == 0,
		"Sochi launch reaches 150 m of the opening straight under physical motion")
	runtime.free()
	await tree.process_frame
	return speed

func test_sochi_launch_does_not_inherit_last_turn_exit(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	var ordinary := await _sochi_launch_speed(tree,t,packed,false)
	var assisted := await _sochi_launch_speed(tree,t,packed,true)
	print("SOCHI OPENING STRAIGHT at 150 m: ordinary=%.1f player=%.1f km/h" % [ordinary,assisted])
	t.expect(ordinary > 250.0 and absf(assisted-ordinary) < 2.0,
		"a fresh Sochi attempt does not inherit exit braking from behind the spawn")

func test_sochi_last_turn_releases_gradually_after_driving_it(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	var runtime := await _mount_race(tree,t,packed,"sochi-2021")
	if runtime == null:
		return
	var route: RaceRoute = runtime.get("_route")
	var start := _turn_s(_manifest(runtime),18)-120.0
	var line := route.get_length_m()
	_arrange_sector(runtime,route.point_at(start),120.0)
	var motion := await _drive_corner(tree,t,runtime,start,line+25.0)
	var at_line := _speed_at(motion,line)
	var beyond_line := _speed_at(motion,line+25.0)
	print("SOCHI ACTUAL T18 EXIT: line=%.1f 25m later=%.1f km/h" % [at_line,beyond_line])
	t.expect(at_line < 165.0 and beyond_line > at_line+5.0,
		"driving T18 still gives a gradual release that continues across the line")
	runtime.free()
	await tree.process_frame

func test_pit_does_not_inherit_main_limit(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	var runtime := await _mount_race(tree,t,packed,"sochi-2021")
	if runtime == null:
		return
	var route: RaceRoute = runtime.get("_route")
	var raw: Dictionary = _manifest(runtime).pit_samples[76]
	var lane_point := route.project(Helpers.vector(raw.position),5580.0,"pit")
	t.expect(lane_point.get("lane") == "pit","Sochi parallel pit fixture is actually in the pit corridor")
	if lane_point.get("lane") == "pit":
		var station: float = lane_point.s_m
		t.expect(route.corner_speed_limit_mps(station+4.0,"main")*3.6 < 80.0,
			"the corresponding main-ring location would require braking")
		_arrange_sector(runtime,lane_point,100.0)
		await _hold_gas(tree,12)
		var car := runtime.get_vehicle()
		t.expect(_body_speed_kph(car) > 105.0,"held gas accelerates freely on the pit lane")
		t.expect(route.project(car.global_position,station,"pit").get("lane") == "pit","pit probe stays on its own lane")
	runtime.free()
	await tree.process_frame

func test_wrong_way_ignores_corner_limit(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	var runtime := await _mount_race(tree,t,packed,"monza-2026")
	if runtime == null:
		return
	var route: RaceRoute = runtime.get("_route")
	var station := _turn_s(_manifest(runtime),1)-30.0
	t.expect(route.corner_speed_limit_mps(station+4.0,"main")*3.6 < 95.0,
		"wrong-way probe starts inside a real forward braking zone")
	_arrange_sector(runtime,route.point_at(station),100.0,true)
	await _hold_gas(tree,12)
	var car := runtime.get_vehicle()
	t.expect(_body_speed_kph(car) > 105.0,"assistance does not brake motion against the race direction")
	runtime.free()
	await tree.process_frame

func test_corner_assist_lifecycle(tree: SceneTree, t: RefCounted, packed: PackedScene) -> void:
	var runtime := await _mount_race(tree,t,packed,"monza-2026")
	if runtime == null:
		return
	var route: RaceRoute = runtime.get("_route")
	var car := runtime.get_vehicle() as TestVehicle
	var router := tree.root.get_node("RaceInputRouter")
	var apex := _turn_s(_manifest(runtime),1)
	_arrange_sector(runtime,route.point_at(apex-85.0),120.0)
	var approach_peak := 120.0
	var braking := false
	Input.action_press("vehicle_accelerate")
	for tick in range(240):
		await tree.physics_frame
		var speed := _body_speed_kph(car)
		approach_peak = maxf(approach_peak,speed)
		braking = approach_peak-speed > 8.0
		if braking or float(runtime.get("_hint")) >= apex-18.0:
			break
	t.expect(braking,"pause fixture reaches active braking with the gas still held")
	router.set_driving_enabled(false)
	runtime.set_paused(true)
	var was_paused := tree.paused
	tree.paused = true
	var paused_pose := car.global_transform
	var paused_state := runtime.snapshot()
	for tick in range(15):
		await tree.physics_frame
	t.expect(car.global_transform.is_equal_approx(paused_pose) and runtime.snapshot().elapsed_lap_ms == paused_state.elapsed_lap_ms,
		"pause during corner braking freezes motion and the lap clock")
	Input.action_release("vehicle_accelerate")
	tree.paused = was_paused
	router.set_driving_enabled(true)
	runtime.set_paused(false)
	var rescues := car.get_rescue_count()
	runtime.request_rescue()
	t.expect(car.get_rescue_count() == rescues+1 and _body_speed_kph(car) < 0.1 and runtime.snapshot().lap_times_ms == paused_state.lap_times_ms,
		"manual recovery stops once without inventing a lap")
	runtime.cancel()
	await _roll(tree,runtime,t,false)
	var straight_speed := _body_speed_kph(car)
	await _hold_gas(tree,30)
	t.expect(_body_speed_kph(car) > straight_speed+20.0,
		"new attempt accelerates freely on the straight after its normal lead-in")
	runtime.free()
	await tree.process_frame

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

	var router := tree.root.get_node("RaceInputRouter")
	var driving_was_enabled: bool = router.is_driving_enabled()
	router.set_driving_enabled(true)
	await test_held_gas_brakes_in_real_corners(tree,t,packed)
	await test_roggia_holds_speed_between_apices(tree,t,packed)
	await test_ascari_stays_steerable_with_gas_held(tree,t,packed)
	await test_sochi_launch_does_not_inherit_last_turn_exit(tree,t,packed)
	await test_sochi_last_turn_releases_gradually_after_driving_it(tree,t,packed)
	await test_pit_does_not_inherit_main_limit(tree,t,packed)
	await test_wrong_way_ignores_corner_limit(tree,t,packed)
	await test_corner_assist_lifecycle(tree,t,packed)
	router.set_driving_enabled(driving_was_enabled)

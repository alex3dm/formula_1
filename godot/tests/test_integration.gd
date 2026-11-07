extends RefCounted

const Helpers = preload("res://tests/test_helpers.gd")

# Independent motion observer: a driver cannot pass just by returning a plausible
# report. Samples the real body after its physics tick, including every step.
class MotionAudit extends Node:
	var vehicle: CharacterBody3D
	var previous := Vector3.ZERO
	var distance_m: float = 0.0
	var maximum_step_m: float = 0.0
	var minimum_y: float = INF
	var ticks: int = 0
	func _ready() -> void:
		process_physics_priority = 100
		previous = vehicle.global_position
	func _physics_process(_delta: float) -> void:
		var step := vehicle.global_position.distance_to(previous)
		distance_m += step
		maximum_step_m = maxf(maximum_step_m, step)
		minimum_y = minf(minimum_y, vehicle.global_position.y)
		previous = vehicle.global_position
		ticks += 1

class ExternalReset extends Node:
	var vehicle: CharacterBody3D
	var spawn: Transform3D
	var offset := Vector3.ZERO
	var ticks: int = 0
	func _physics_process(_delta: float) -> void:
		ticks += 1
		if ticks == 150:
			vehicle.call("reset_to", spawn.translated(offset))

class CancellationAfterTicks extends Node:
	var driver: RefCounted
	var ticks: int = 0
	func _physics_process(_delta: float) -> void:
		ticks += 1
		if ticks == 300:
			driver.set("stop_requested", true)

func test_driver_reports_timeout_and_external_reset(tree: SceneTree, car: CharacterBody3D, manifest: Dictionary, driver: RefCounted, t: RefCounted) -> void:
	var spawn := Transform3D(Basis.looking_at(Helpers.vector(manifest["spawn_forward"])), Helpers.vector(manifest["spawn_position"]) + Vector3.UP * 0.2)
	car.call("reset_to", spawn)
	for i in range(40):
		await tree.physics_frame
	var timeout: Dictionary = await driver.call("run_lap", tree, car, manifest, 0.2)
	t.expect(not timeout.get("completed", true) and timeout.get("failures", []).has("Route timeout"), "QA never disguises timeout as a successful lap")
	car.call("reset_to", spawn)
	for i in range(40):
		await tree.physics_frame
	var reset := ExternalReset.new()
	reset.vehicle = car
	reset.spawn = spawn
	tree.root.add_child(reset)
	var report: Dictionary = await driver.call("run_lap", tree, car, manifest, 20.0)
	t.expect(not report.get("completed", true) and report.get("resets", 0) == 1, "external reset cannot masquerade as continuous QA motion")
	t.expect(not report.get("failures", []).is_empty(), "QA reports reset discontinuity as a failure")
	reset.queue_free()
	await tree.process_frame
	# A small reset stays below the teleport threshold. It must still be
	# rejected using the vehicle's actual reset counter, not guessed motion.
	car.call("reset_to", spawn)
	for i in range(40):
		await tree.physics_frame
	var small := ExternalReset.new()
	small.vehicle = car
	small.spawn = spawn
	small.offset = Vector3(0.05, 0, 0)
	tree.root.add_child(small)
	var small_report: Dictionary = await driver.call("run_lap", tree, car, manifest, 20.0)
	t.expect(small_report.get("resets", 0) == 1, "small in-threshold reset is counted")
	t.expect(not small_report.get("completed", true), "small reset cannot be hidden inside a completed lap")
	t.expect(not small_report.get("failures", []).is_empty(), "small reset is reported as a failure")
	small.queue_free()
	await tree.process_frame
	# A timed render sampler must stop a moving, partially completed route
	# cleanly; cancellation is explicitly NOT a successful completed lap.
	driver.set("stop_requested", false)
	car.call("reset_to", spawn)
	for i in range(40):
		await tree.physics_frame
	var cancel := CancellationAfterTicks.new()
	cancel.driver = driver
	tree.root.add_child(cancel)
	var cancelled: Dictionary = await driver.call("run_lap", tree, car, manifest, 60.0)
	t.expect(cancelled.get("cancelled", false) and not cancelled.get("completed", true),
		"mid-route sampler cancellation is explicit, never a lap pass")
	t.expect(cancelled.get("failures", ["missing"]).is_empty(), "intentional sampler stop is distinct from a driving failure")
	t.expect(float(cancelled.get("distance_m", 0.0)) > 10.0, "cancellation happened during real partial motion, not before the first tick")
	t.expect(is_zero_approx(float(car.get("_throttle"))) and is_zero_approx(float(car.get("_steering"))),
		"route cancellation releases throttle and steering")
	cancel.queue_free()
	await tree.process_frame
	driver.set("stop_requested", false)

func _pit_transition_samples(manifest: Dictionary) -> Array:
	var raw: Array = []
	for point in manifest["route_samples"]:
		if 5300.0 <= float(point["s_m"]) and float(point["s_m"]) <= 5419.0:
			raw.append(point)
	for point in manifest["pit_samples"]:
		raw.append(point)
	for point in manifest["route_samples"]:
		if 706.0 <= float(point["s_m"]) and float(point["s_m"]) <= 900.0:
			raw.append(point)
	var result: Array = []
	var distance: float = 0.0
	var previous: Vector3
	for point in raw:
		var position_ := Helpers.vector(point["position"])
		if result.is_empty():
			var first_copy: Dictionary = point.duplicate(true)
			first_copy["s_m"] = 0.0
			result.append(first_copy)
			previous = position_
			continue
		distance += position_.distance_to(previous)
		if position_.distance_to(previous) < 0.05:
			continue
		var copy: Dictionary = point.duplicate(true)
		copy["s_m"] = distance
		result.append(copy)
		previous = position_
	return result

func test_pit_entry_and_merge_are_a_real_physical_transition(tree: SceneTree, car: CharacterBody3D, manifest: Dictionary, driver: RefCounted, t: RefCounted) -> void:
	var samples := _pit_transition_samples(manifest)
	t.expect(samples.size() > 500 and float(samples[-1]["s_m"]) > 1350.0, "combined main-pit-main route is assembled")
	var first: Dictionary = samples[0]
	car.call("reset_to", Transform3D(Basis.looking_at(Helpers.vector(first["forward"])),
		Helpers.vector(first["position"]) + Vector3.UP * 0.2))
	for i in range(40):
		await tree.physics_frame
	var result: Dictionary = await driver.call("run_pit", tree, car, {"pit_samples": samples}, 180.0)
	t.expect(result.get("completed", false), "main approach, pit and main merge physically complete: %s" % str(result.get("failures")))
	t.expect(result.get("resets", -1) == 0 and not result.get("fell_through", true), "pit transition never resets/falls")
	t.expect(float(result.get("distance_m", 0.0)) > 1350.0, "pit transition covers approach, pit and merge distance")
	print("QA PIT TRANSITION: ", JSON.stringify(result))

func _nearest_route_sample(manifest: Dictionary, position: Vector3) -> Dictionary:
	var best: Dictionary = manifest["route_samples"][0]
	var best_distance := INF
	for point in manifest["route_samples"]:
		var p := Helpers.vector(point["position"])
		var distance := Vector2(position.x - p.x, position.z - p.z).length_squared()
		if distance < best_distance:
			best_distance = distance
			best = point
	return best


func test_offtrack_returns_to_nearest_track_point(tree: SceneTree, t: RefCounted) -> void:
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(main)
	await tree.physics_frame
	var car := main.get_node("TestVehicle") as CharacterBody3D
	car.set("read_player_input", false)
	var manifest: Dictionary = main.get_node("TrackRoot").call("get_manifest")
	var sample: Dictionary = manifest["route_samples"][0]
	for point in manifest["route_samples"]:
		if absf(float(point["s_m"]) - 600.0) < absf(float(sample["s_m"]) - 600.0):
			sample = point
	var spawn := Transform3D(Basis.looking_at(Helpers.vector(sample["forward"])),
		Helpers.vector(sample["position"]) + Vector3.UP * 0.2)
	car.call("reset_to", spawn)
	for i in range(40):
		await tree.physics_frame
	var resets_before: int = car.call("get_reset_count")
	var rescues_before: int = car.call("get_rescue_count")
	car.call("set_controls", 0.6, 1.0)
	var minimum_y: float = spawn.origin.y
	var rescued_at := -1
	for i in range(1200):
		await tree.physics_frame
		minimum_y = minf(minimum_y, car.global_position.y)
		if car.call("get_rescue_count") > rescues_before:
			rescued_at = i
			car.call("set_controls", 0.0, 0.0)
			break
	t.expect(rescued_at >= 0, "off-track car is returned to the track")
	t.expect(minimum_y > -0.05, "off-track car is not lowered below the racing surface")
	t.expect(car.call("get_reset_count") == resets_before, "track return is not a manual reset")
	t.expect(car.call("get_rescue_count") == rescues_before + 1, "one track return per exit")
	await tree.physics_frame
	await tree.physics_frame
	t.expect(float(car.call("get_speed_kph")) < 0.1, "track return stops the car")
	t.expect(car.is_on_floor(), "returned car rests on the track")
	var nearest: Dictionary = _nearest_route_sample(manifest, car.global_position)
	var nearest_position := Helpers.vector(nearest["position"])
	var delta := car.global_position - nearest_position
	t.expect(Vector2(delta.x, delta.z).length() < 1.0,
		"returned car is placed at the nearest track point")
	var lateral := delta.dot(Helpers.vector(nearest["left"]))
	t.expect(lateral >= -float(nearest["right_width_m"]) - 0.5
		and lateral <= float(nearest["left_width_m"]) + 0.5,
		"returned car is inside the track width")
	main.queue_free()
	await tree.process_frame

func test_three_continuous_main_scene_laps_without_reset(tree: SceneTree, t: RefCounted) -> void:
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	# This QA autopilot is a route-following regression, not player input; the
	# gameplay rescue must not turn an autopilot corridor miss into a teleport.
	main.set("track_return_enabled", false)
	tree.root.add_child(main)
	var car := main.get_node("TestVehicle") as CharacterBody3D
	car.set("read_player_input", false)
	var manifest: Dictionary = main.get_node("TrackRoot").call("get_manifest")
	var driver: RefCounted = (load("res://tests/qa_lap.gd") as Script).new()
	for i in range(40):
		await tree.physics_frame
	var audit := MotionAudit.new()
	audit.vehicle = car
	tree.root.add_child(audit)
	for index in range(3):
		var lap: Dictionary = await driver.call("run_lap", tree, car, manifest, 480.0)
		t.expect(lap.get("completed", false), "continuous main-scene lap %d completes: %s" % [index + 1, lap.get("failures")])
		t.expect(lap.get("resets", -1) == 0 and not lap.get("fell_through", true), "continuous lap never resets/falls")
		print("QA CONTINUOUS LAP %d: " % [index + 1], JSON.stringify(lap))
		if not lap.get("completed", false):
			break
	t.expect(audit.distance_m > 17500.0, "independent odometer confirms three continuous full laps")
	t.expect(audit.maximum_step_m < 1.5 and audit.minimum_y > -0.35, "three continuous laps have no teleport/fall")
	audit.queue_free()
	main.queue_free()
	await tree.process_frame

func test_banked_sections_drive_from_small_lateral_offsets(tree: SceneTree, car: CharacterBody3D, manifest: Dictionary, driver: RefCounted, t: RefCounted) -> void:
	var setups: Array = []
	for start in [1500.0, 1650.0, 1800.0, 1950.0, 2050.0, 2150.0]:
		for offset in [-0.5, -0.15, 0.0, 0.15, 0.5]:
			setups.append([start, offset])
	for setup in setups:
		var samples: Array = []
		for point in manifest["route_samples"]:
			if float(point["s_m"]) >= float(setup[0]) and float(point["s_m"]) <= float(setup[0]) + 300.0:
				var copy: Dictionary = point.duplicate(true)
				copy["s_m"] = float(point["s_m"]) - float(setup[0])
				samples.append(copy)
		var first: Dictionary = samples[0]
		var spawn: Vector3 = Helpers.vector(first["position"]) + Helpers.vector(first["left"]) * float(setup[1]) + Vector3.UP * 0.2
		car.call("reset_to", Transform3D(Basis.looking_at(Helpers.vector(first["forward"])), spawn))
		for i in range(40):
			await tree.physics_frame
		var result: Dictionary = await driver.call("run_pit", tree, car, {"pit_samples": samples}, 180.0)
		t.expect(result.get("completed", false), "gentle bank starting s=%s offset=%s is driveable: %s" % [setup[0], setup[1], result.get("failures")])
		t.expect(result.get("resets", -1) == 0 and not result.get("fell_through", true), "bank offset test never resets or falls")

func test_road_and_pit_raycast_coverage(track: Node3D, manifest: Dictionary, t: RefCounted) -> void:
	var space := track.get_world_3d().direct_space_state
	for key in ["route_samples", "pit_samples"]:
		for sample in manifest[key]:
			for offset in [-float(sample["right_width_m"]) + 0.3, 0.0, float(sample["left_width_m"]) - 0.3]:
				var p: Vector3 = Helpers.vector(sample["position"]) + Helpers.vector(sample["left"]) * float(offset)
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p + Vector3.UP * 3, p - Vector3.UP, 1))
				t.expect(not hit.is_empty(), "%s full coverage s=%.2f lateral=%.2f" % [key, sample["s_m"], offset])
				if not hit.is_empty():
					# At the pit-entry edge, the main T17 kerb overlaps the pit
					# pavement by design. Check both the low top AND road below;
					# never turn a wall or a missing road into an accepted height.
					if absf((hit["position"] as Vector3).y - p.y) >= 0.015:
						t.expect((hit["position"] as Vector3).y - p.y <= 0.065 and (hit["normal"] as Vector3).y > 0.9,
							"only accepted low kerb may cover a pit-edge road probe")
						var underneath := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 3, p - Vector3.UP, 1, [hit["collider"].get_rid()])
						hit = space.intersect_ray(underneath)
						t.expect(not hit.is_empty(), "continuous actual pavement exists under overlapping kerb")
						if hit.is_empty():
							continue
					t.expect(absf((hit["position"] as Vector3).y - p.y) < 0.015,
						"%s road height s=%.2f offset=%.2f expected=%.4f actual=%.4f collider=%s extras=%s" % [key, sample["s_m"], offset, p.y, (hit["position"] as Vector3).y, hit["collider"], hit["collider"].get_meta("extras", {})])
	# Shared entry and exit endpoints must retain actual drivable contact.
	for index in [0, manifest["pit_samples"].size() - 1]:
		var p := Helpers.vector(manifest["pit_samples"][index]["position"])
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p + Vector3.UP, p - Vector3.UP, 1))
		t.expect(not hit.is_empty(), "actual pit transition contact: " + str(index))

func _check_motion(report: Dictionary, audit: MotionAudit, t: RefCounted, label_: String) -> void:
	t.expect(report.get("completed", false), label_ + " completes: " + str(report.get("failures")))
	t.expect(not report.get("fell_through", true), label_ + " never falls through")
	t.expect(report.get("resets", -1) == 0, label_ + " never resets")
	t.expect(report.get("failures", ["missing"]).is_empty(), label_ + " has no hidden driving failure")
	t.expect(audit.maximum_step_m < 1.5, label_ + " independent observer sees no teleports")
	t.expect(audit.minimum_y > -0.35, label_ + " independent observer stays above accepted road")
	t.expect(audit.ticks > 100, label_ + " really executed physics ticks")
	t.expect(report.get("trace", []).size() > 20, label_ + " includes actual pose trace")

func test_complete_lap_visits_all_18_turns_in_order_without_reset(tree: SceneTree, car: CharacterBody3D, manifest: Dictionary, driver: RefCounted, t: RefCounted) -> Dictionary:
	var audit := MotionAudit.new()
	audit.vehicle = car
	tree.root.add_child(audit)
	var result: Dictionary = await driver.call("run_lap", tree, car, manifest, 480.0)
	_check_motion(result, audit, t, "complete historical lap")
	t.expect(result.get("visited_turns", []) == range(1, 19), "all 18 turns visited in historical order")
	t.expect(float(result.get("distance_m", 0.0)) > 5800.0 and float(result.get("distance_m", 0.0)) < 5900.0, "driver measures full natural-scale lap")
	t.expect(audit.distance_m > 5800.0 and audit.distance_m < 5900.0, "independent odometer confirms full lap distance")
	print("QA LAP: ", JSON.stringify(result))
	audit.queue_free()
	await tree.process_frame
	return result

func run(tree: SceneTree, t: RefCounted) -> void:
	var loader := (load("res://scenes/track_root.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(loader)
	await tree.physics_frame
	await tree.physics_frame
	var manifest: Dictionary = loader.call("get_manifest")
	test_road_and_pit_raycast_coverage(loader, manifest, t)
	var exists := FileAccess.file_exists("res://tests/qa_lap.gd")
	t.expect(exists, "real physical route driver exists")
	if not exists:
		loader.queue_free()
		await tree.process_frame
		return
	var script := load("res://tests/qa_lap.gd") as Script
	t.expect(script != null and script.can_instantiate(), "physical route driver compiles")
	if script == null or not script.can_instantiate():
		loader.queue_free()
		await tree.process_frame
		return
	var driver: RefCounted = script.new()
	var car := (load("res://scenes/test_vehicle.tscn") as PackedScene).instantiate() as CharacterBody3D
	car.set("read_player_input", false)
	loader.add_child(car)
	car.call("reset_to", Transform3D(Basis.looking_at(Helpers.vector(manifest["spawn_forward"])), Helpers.vector(manifest["spawn_position"]) + Vector3.UP * 0.2))
	for i in range(40):
		await tree.physics_frame
	var lap := await test_complete_lap_visits_all_18_turns_in_order_without_reset(tree, car, manifest, driver, t)
	# A new setup pose only between separate tests, never inside the driver.
	var entry: Dictionary = manifest["pit_samples"][0]
	car.call("reset_to", Transform3D(Basis.looking_at(Helpers.vector(entry["forward"])), Helpers.vector(entry["position"]) + Vector3.UP * 0.2))
	for i in range(40):
		await tree.physics_frame
	var audit := MotionAudit.new()
	audit.vehicle = car
	tree.root.add_child(audit)
	var pit: Dictionary = await driver.call("run_pit", tree, car, manifest, 180.0)
	_check_motion(pit, audit, t, "physical pit entry-to-exit")
	t.expect(audit.distance_m > 1060.0, "independent odometer confirms complete pit path")
	print("QA PIT: ", JSON.stringify(pit))
	audit.queue_free()
	await tree.process_frame
	await test_pit_entry_and_merge_are_a_real_physical_transition(tree, car, manifest, driver, t)
	await test_driver_reports_timeout_and_external_reset(tree, car, manifest, driver, t)
	await test_banked_sections_drive_from_small_lateral_offsets(tree, car, manifest, driver, t)
	loader.queue_free()
	await tree.process_frame
	await test_offtrack_returns_to_nearest_track_point(tree, t)
	await test_three_continuous_main_scene_laps_without_reset(tree, t)

extends RefCounted

const Driver = preload("res://tests/qa_lap.gd")
const Helpers = preload("res://tests/test_helpers.gd")
const Route = preload("res://scripts/race_route.gd")
# Independently calculated intersection of accepted OSM modern/oval ways.
const UNDERPASS := Vector3(721.460,0,-1085.960)

class MotionAudit extends Node:
	var car: CharacterBody3D
	var route: RefCounted
	var previous := Vector3.ZERO
	var distance_m := 0.0
	var maximum_step_m := 0.0
	var bridge_distance_m := INF
	var crossings := 0
	var ticks := 0
	func _ready() -> void:
		process_physics_priority = 100
		previous = car.global_position
	func _physics_process(_delta: float) -> void:
		var current := car.global_position
		var step := current.distance_to(previous)
		distance_m += step
		maximum_step_m = maxf(maximum_step_m,step)
		bridge_distance_m = minf(bridge_distance_m,Vector2(current.x-721.460,current.z+1085.960).length())
		if route.crossing_fraction(previous,current) >= 0:
			crossings += 1
		previous = current
		ticks += 1

func _place(tree: SceneTree, car: TestVehicle, sample: Dictionary) -> void:
	car.reset_to(Transform3D(Basis.looking_at(Helpers.vector(sample.forward)),Helpers.vector(sample.position)+Vector3.UP*0.2))
	for frame in range(40):
		await tree.physics_frame

func _audit(tree: SceneTree, car: TestVehicle, manifest: Dictionary) -> MotionAudit:
	var audit := MotionAudit.new()
	audit.car = car
	audit.route = Route.new()
	audit.route.configure(manifest)
	tree.root.add_child(audit)
	return audit

func _deck_height(loader: Node) -> float:
	var height := INF
	for node in loader.find_children("*","MeshInstance3D",true,false):
		var mesh := node as MeshInstance3D
		if mesh.get_meta("extras",{}).get("landmark_id") != "monza_underpass" or mesh.mesh == null:
			continue
		for surface in range(mesh.mesh.get_surface_count()):
			var arrays := mesh.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			if indices.is_empty():
				indices = PackedInt32Array(range(vertices.size()))
			for index in range(0,indices.size(),3):
				var hit: Variant = Geometry3D.segment_intersects_triangle(UNDERPASS+Vector3.UP*0.25,UNDERPASS+Vector3.UP*8.0,
					mesh.to_global(vertices[indices[index]]),mesh.to_global(vertices[indices[index+1]]),mesh.to_global(vertices[indices[index+2]]))
				if hit != null:
					height = minf(height,(hit as Vector3).y)
	return height

func _check(report: Dictionary, audit: MotionAudit, car: TestVehicle, resets: int, rescues: int, t: RefCounted, label: String) -> void:
	t.expect(report.completed and report.failures.is_empty(),label+" physically completes: "+str(report.failures))
	t.expect(report.get("track_id") == "monza-2026",label+" carries original circuit identity")
	t.expect(report.resets == 0 and not report.fell_through and car.get_reset_count() == resets and car.get_rescue_count() == rescues,label+" has no hidden reset/rescue/fall")
	t.expect(audit.ticks > 100 and audit.maximum_step_m < 1.5,label+" independent observer sees continuous real motion")

func _transition(manifest: Dictionary) -> Array:
	var main: Array = manifest.route_samples
	var pit: Array = manifest.pit_samples
	var entry: Dictionary = main[0]
	var exit: Dictionary = main[0]
	for sample in main:
		if Helpers.vector(sample.position).distance_to(Helpers.vector(pit[0].position)) < Helpers.vector(entry.position).distance_to(Helpers.vector(pit[0].position)):
			entry = sample
		if Helpers.vector(sample.position).distance_to(Helpers.vector(pit[-1].position)) < Helpers.vector(exit.position).distance_to(Helpers.vector(pit[-1].position)):
			exit = sample
	var raw: Array = []
	for sample in main:
		if float(sample.s_m) >= float(entry.s_m)-120 and float(sample.s_m) < float(entry.s_m):
			raw.append(sample)
	raw.append_array(pit)
	for sample in main:
		if float(sample.s_m) > float(exit.s_m) and float(sample.s_m) <= float(exit.s_m)+150:
			raw.append(sample)
	var result: Array = []
	var distance := 0.0
	for sample in raw:
		if not result.is_empty():
			var step := Helpers.vector(sample.position).distance_to(Helpers.vector(result[-1].position))
			if step < 0.05:
				continue
			distance += step
		var copy: Dictionary = sample.duplicate(true)
		copy.s_m = distance
		result.append(copy)
	return result

func test_pit_control_line_and_underpass_route(tree: SceneTree, t: RefCounted) -> void:
	var loader := (load("res://scenes/track_root.tscn") as PackedScene).instantiate()
	t.expect(loader.configure_track("monza-2026").ok,"route fixture configures actual Monza before tree")
	tree.root.add_child(loader)
	await tree.physics_frame
	await tree.physics_frame
	var manifest: Dictionary = loader.get_manifest()
	var car := (load("res://scenes/test_vehicle.tscn") as PackedScene).instantiate() as TestVehicle
	car.read_player_input = false
	loader.add_child(car)
	await _place(tree,car,{"position":manifest.spawn_position,"forward":manifest.spawn_forward})
	var overhead := _deck_height(loader)
	t.expect(is_finite(overhead),"real imported historic deck triangles span the modern route")
	if is_finite(overhead):
		t.expect(overhead >= 3.99,"actual lower deck, not JSON center, clears four metres")
	var driver := Driver.new()
	var audit := _audit(tree,car,manifest)
	var resets := car.get_reset_count()
	var rescues := car.get_rescue_count()
	var lap: Dictionary = await driver.run_lap(tree,car,manifest,480)
	_check(lap,audit,car,resets,rescues,t,"complete Monza main route")
	t.expect(lap.visited_turns == range(1,12),"all eleven modern turns are driven in order")
	t.expect(absf(audit.distance_m-float(manifest.measured_length_m)) < 0.03*float(manifest.measured_length_m),"independent body odometer covers natural-scale Monza")
	t.expect(audit.bridge_distance_m < 3.0,"real car actually passes beneath the accepted oval intersection")
	print("QA LAP: ",JSON.stringify(lap))
	audit.free()
	await _place(tree,car,manifest.pit_samples[0])
	audit = _audit(tree,car,manifest)
	resets = car.get_reset_count()
	rescues = car.get_rescue_count()
	var pit: Dictionary = await driver.run_pit(tree,car,manifest,180)
	_check(pit,audit,car,resets,rescues,t,"complete Monza pit")
	t.expect(audit.distance_m > 735 and audit.distance_m < 750,"independent pit odometer covers the actual 741.5m path")
	t.expect(audit.crossings == 1,"physical pit crosses control line once, not main-road substitute")
	print("QA PIT: ",JSON.stringify(pit))
	audit.free()
	var samples := _transition(manifest)
	await _place(tree,car,samples[0])
	audit = _audit(tree,car,manifest)
	resets = car.get_reset_count()
	rescues = car.get_rescue_count()
	var transition: Dictionary = await driver.run_pit(tree,car,{"circuit_id":"monza-2026","pit_samples":samples},180)
	_check(transition,audit,car,resets,rescues,t,"Monza main-pit-main transition")
	t.expect(audit.distance_m > 980 and audit.crossings == 1,"entry and merge physically connect without a second false finish")
	print("QA PIT TRANSITION: ",JSON.stringify(transition))
	audit.free()
	loader.free()
	await tree.process_frame

func test_monza_authorized_recovery_keeps_session(tree: SceneTree, t: RefCounted) -> void:
	var runtime := (load("res://scenes/time_attack.tscn") as PackedScene).instantiate()
	t.expect(runtime.configure_track("monza-2026").ok,"recovery fixture configures actual Monza")
	runtime.player_input_enabled = false
	tree.root.add_child(runtime)
	runtime.start("monza-driver")
	for frame in range(300):
		await tree.physics_frame
		if runtime.snapshot().phase == "running":
			break
	var before: Dictionary = runtime.snapshot()
	var car: TestVehicle = runtime.get_vehicle()
	var resets := car.get_reset_count()
	var rescues := car.get_rescue_count()
	runtime.request_rescue()
	for frame in range(3):
		await tree.physics_frame
	var after: Dictionary = runtime.snapshot()
	t.expect(car.get_rescue_count() == rescues+1 and car.get_reset_count() == resets,"authorized Monza rescue, not hidden reset")
	t.expect(after.track_id == "monza-2026" and after.driver_id == "monza-driver" and after.lap_times_ms == before.lap_times_ms and after.elapsed_lap_ms >= before.elapsed_lap_ms,"recovery preserves track/owner/earned laps and clock")
	t.expect(after.lap_number == 1 and after.lap_times_ms.is_empty(),"recovery near control line invents no completed lap")
	runtime.free()
	await tree.process_frame

func run(tree: SceneTree, t: RefCounted) -> void:
	await test_pit_control_line_and_underpass_route(tree,t)
	await test_monza_authorized_recovery_keeps_session(tree,t)

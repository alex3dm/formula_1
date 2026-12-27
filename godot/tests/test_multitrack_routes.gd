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

func _landmark_hit(loader: TrackLoader, landmark: String, start: Vector3, end: Vector3) -> Variant:
	var nearest: Variant = null
	for node in loader.find_children("*","MeshInstance3D",true,false):
		var mesh := node as MeshInstance3D
		if mesh.get_meta("extras",{}).get("landmark_id") != landmark or mesh.mesh == null:
			continue
		for surface in range(mesh.mesh.get_surface_count()):
			var arrays := mesh.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			if indices.is_empty():
				indices = PackedInt32Array(range(vertices.size()))
			for index in range(0,indices.size(),3):
				var hit: Variant = Geometry3D.segment_intersects_triangle(start,end,
					mesh.to_global(vertices[indices[index]]),mesh.to_global(vertices[indices[index+1]]),mesh.to_global(vertices[indices[index+2]]))
				if hit != null and (nearest == null or start.distance_squared_to(hit) < start.distance_squared_to(nearest)):
					nearest = hit
	return nearest

func _underpass_section(manifest: Dictionary) -> Dictionary:
	var sample: Dictionary = manifest.route_samples[0]
	var distance := INF
	for row in manifest.route_samples:
		var point := Helpers.vector(row.position)
		var current := Vector2(point.x-UNDERPASS.x,point.z-UNDERPASS.z).length_squared()
		if current < distance:
			distance = current
			sample = row
	return sample

func _check_underpass_clearance(loader: TrackLoader, manifest: Dictionary, t: RefCounted) -> void:
	var sample := _underpass_section(manifest)
	var center := Helpers.vector(sample.position)
	var left := Helpers.vector(sample.left)
	var space := loader.get_world_3d().direct_space_state
	var minimum_clearance := INF
	for lateral in [-0.98, -0.5, 0.0, 0.5, 0.98]:
		var width := float(sample.left_width_m if lateral > 0 else sample.right_width_m)
		var point: Vector3 = center + left * (width * lateral)
		var road := space.intersect_ray(PhysicsRayQueryParameters3D.create(point+Vector3.UP,point-Vector3.UP,1))
		t.expect(not road.is_empty(),"imported road exists under the oval at offset %.2f" % lateral)
		if road.is_empty():
			continue
		var underside: Variant = _landmark_hit(loader,"monza_underpass",road.position+Vector3.UP*0.15,road.position+Vector3.UP*9.0)
		t.expect(underside != null,"imported oval spans the road at offset %.2f" % lateral)
		if underside != null:
			var clearance := float(underside.y)-float(road.position.y)
			minimum_clearance = minf(minimum_clearance,clearance)
			t.expect(clearance >= 3.99,"actual deck clearance at offset %.2f: %.3f m" % [lateral,clearance])
	print("QA OVAL CLEARANCE: ",minimum_clearance)

func _check_apron_collision(loader: TrackLoader, manifest: Dictionary, t: RefCounted) -> void:
	var space := loader.get_world_3d().direct_space_state
	for station in [400.0, 467.71]:
		var sample: Dictionary = manifest.pit_samples[0]
		for row in manifest.pit_samples:
			if absf(float(row.s_m)-station) < absf(float(sample.s_m)-station):
				sample = row
		var right := -Helpers.vector(sample.left)
		for offset in [1.0, 3.0]:
			var point := Helpers.vector(sample.position) + right * (float(sample.right_width_m)+float(offset))
			var start := point+Vector3.UP
			var end := point-Vector3.UP
			var visible: Variant = _landmark_hit(loader,"monza_pit_building",start,end)
			var support := space.intersect_ray(PhysicsRayQueryParameters3D.create(start,end,1))
			t.expect(visible != null and not support.is_empty(),"concrete apron and physical support at %.2f m, offset %.1f" % [station,offset])
			if visible != null and not support.is_empty():
				t.expect(absf(float(visible.y)-float(support.position.y)) < .02,
					"garage apron collision follows concrete at %.2f m, offset %.1f" % [station,offset])

func _check_retaining_walls(loader: TrackLoader, manifest: Dictionary, t: RefCounted) -> void:
	var sample := _underpass_section(manifest)
	var center := Helpers.vector(sample.position) + Vector3.UP*.5
	var space := loader.get_world_3d().direct_space_state
	for side in [-1, 1]:
		var outward := Helpers.vector(sample.left) * float(side)
		var width := float(sample.left_width_m if side > 0 else sample.right_width_m)
		var start := center + outward * (width+.8)
		var end := center + outward * (width+4.5)
		var wall: Variant = _landmark_hit(loader,"monza_underpass",start,end)
		var collision := space.intersect_ray(PhysicsRayQueryParameters3D.create(start,end,1))
		t.expect(wall != null,"visible portal wall at side %d" % side)
		t.expect(wall != null and not collision.is_empty() and (wall as Vector3).distance_to(collision.position) < .02,
			"physical portal wall matches the visible face at side %d" % side)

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
	_check_underpass_clearance(loader, manifest, t)
	_check_apron_collision(loader, manifest, t)
	_check_retaining_walls(loader, manifest, t)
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

func test_monza_offtrack_support_and_return(tree: SceneTree, t: RefCounted) -> void:
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	var loader := main.get_node("TrackRoot") as TrackLoader
	t.expect(loader.configure_track("monza-2026").ok,"free-drive fixture configures Monza")
	tree.root.add_child(main)
	await tree.physics_frame
	var available := loader.has_method("has_offtrack_support")
	t.expect(available and bool(loader.call("has_offtrack_support")),"new Monza imports physical shoulders")
	t.expect(main.get_node_or_null("OffTrackGround") == null,"Monza disables the flat floor with physical shoulders")
	if available:
		var manifest := loader.get_manifest()
		var sample: Dictionary = manifest.route_samples[0]
		for row in manifest.route_samples:
			# Use the open inside of Alboreto, beyond the straight's guardrail.
			if absf(float(row.s_m)-5200) < absf(float(sample.s_m)-5200):
				sample = row
		var center := Helpers.vector(sample.position)
		var outward := -Helpers.vector(sample.left)
		var car := main.get_node("TestVehicle") as TestVehicle
		car.read_player_input = false
		await _place(tree,car,sample)
		t.expect(center.y < -1 and absf(car.global_position.y-center.y) < .22 and car.is_on_floor(),
			"free-drive car rests on the negative-elevation road rather than the old plane")
		var shoulder := center + outward * (float(sample.right_width_m) + 6.0)
		var pose := Transform3D(Basis.looking_at(outward), shoulder + Vector3.UP * 1.0)
		var rescues := car.get_rescue_count()
		car.reset_to(pose)
		for frame in range(90):
			await tree.physics_frame
		t.expect(car.get_rescue_count() == rescues and car.is_on_floor() and absf(car.global_position.y-center.y) < 1.4,
			"the car can rest on sloped ground within the return distance")
		car.set_controls(0.5, 0.0)
		for frame in range(220):
			await tree.physics_frame
			if car.get_rescue_count() > rescues:
				break
		t.expect(car.get_rescue_count() == rescues + 1,"driving across the margin causes one return")
	main.free()
	await tree.process_frame

func run(tree: SceneTree, t: RefCounted) -> void:
	await test_pit_control_line_and_underpass_route(tree,t)
	await test_monza_authorized_recovery_keeps_session(tree,t)
	await test_monza_offtrack_support_and_return(tree,t)

extends RefCounted

const Helpers = preload("res://tests/test_helpers.gd")

func _ticks(tree: SceneTree, count: int) -> void:
	for i in range(count):
		await tree.physics_frame

func _barrier_rids(main: Node3D) -> Dictionary:
	var barriers := {}
	for body in main.find_children("*", "StaticBody3D", true, false):
		if body.get_meta("extras", {}).get("generator_part", "") != "infrastructure":
			continue
		for child in body.get_children():
			var collision := child as CollisionShape3D
			if collision == null or not collision.shape is ConcavePolygonShape3D:
				continue
			var low := INF
			var high := -INF
			for vertex in (collision.shape as ConcavePolygonShape3D).get_faces():
				low = minf(low, vertex.y)
				high = maxf(high, vertex.y)
			if high - low > 0.9:
				barriers[body.get_rid()] = true
	return barriers

func _touches_barrier(car: CharacterBody3D, barriers: Dictionary) -> bool:
	for i in range(car.get_slide_collision_count()):
		var hit := car.get_slide_collision(i)
		for j in range(hit.get_collision_count()):
			if barriers.has(hit.get_collider_rid(j)):
				return true
	return false

func _overlaps_barrier(car: CharacterBody3D, barriers: Dictionary) -> bool:
	var collision := car.get_node("CollisionShape3D") as CollisionShape3D
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = collision.shape
	query.transform = collision.global_transform
	query.collision_mask = 1
	query.exclude = [car.get_rid()]
	for hit in car.get_world_3d().direct_space_state.intersect_shape(query, 32):
		if barriers.has(hit["rid"]):
			return true
	return false

func run(tree: SceneTree, t: RefCounted, main: Node3D) -> void:
	var car := main.get_node("TestVehicle") as CharacterBody3D
	car.set("read_player_input", false)
	var manifest: Dictionary = main.get_node("TrackRoot").call("get_manifest")
	var route: Array = manifest["route_samples"]
	var barriers := _barrier_rids(main)
	t.expect(not barriers.is_empty(), "guardrail checks find actual imported barrier colliders")
	# Pitwall dimensions: half-road 7.5 m + setback 1.4 m; thickness 0.45 m.
	# Inward normals used to skip the near face and hit the far face at 9.35 m.
	var straight: Dictionary = route[100]
	var ray_start := Helpers.vector(straight["position"]) + Vector3.UP * 0.5
	var outward := -Helpers.vector(straight["left"]).normalized()
	var space := main.get_world_3d().direct_space_state
	for from_outside in [false, true]:
		var start := ray_start + outward * 12.0 if from_outside else ray_start
		var finish := ray_start if from_outside else ray_start + outward * 12.0
		var query := PhysicsRayQueryParameters3D.create(start, finish, 1)
		query.hit_back_faces = false
		var hit := space.intersect_ray(query)
		t.expect(not hit.is_empty(), "pitwall blocks front-face ray from either side")
		if not hit.is_empty():
			var expected := 9.35 if from_outside else 8.9
			t.expect(absf(ray_start.distance_to(hit["position"]) - expected) < 0.02,
				"pitwall ray hits the entering face, not the exiting face: outside=" + str(from_outside))
	var setups := [
		[100, -1.0, "pitwall"], [100, 1.0, "outer straight concrete"],
		[500, -1.0, "inner straight concrete"], [500, 1.0, "outer straight concrete near T2"],
		[800, 1.0, "banked T3 inside"],
		[2200, -1.0, "back straight concrete"], [2200, 1.0, "back straight Armco"],
	]
	for setup in setups:
		var point: Dictionary = route[int(setup[0])]
		var side := float(setup[1])
		var label := str(setup[2])
		var forward := Helpers.vector(point["forward"]).normalized()
		var left := Helpers.vector(point["left"]).normalized()
		var width := float(point["left_width_m"] if side > 0.0 else point["right_width_m"])
		var position := Helpers.vector(point["position"]) + left * side * (width - 2.0) + Vector3.UP * 0.2
		car.call("reset_to", Transform3D(Basis.looking_at(forward, Vector3.UP), position))
		await _ticks(tree, 25)
		var resets: int = car.call("get_reset_count")
		var rescues: int = car.call("get_rescue_count")
		var contacted := false
		var penetrated := false
		var peak_kph := 0.0
		car.call("set_controls", 0.65, -side * 0.35)
		for i in range(180):
			await tree.physics_frame
			contacted = contacted or _touches_barrier(car, barriers)
			penetrated = penetrated or _overlaps_barrier(car, barriers)
			peak_kph = maxf(peak_kph, float(car.call("get_speed_kph")))
		t.expect(peak_kph > 20.0 and contacted, label + ": real driving actually hits the exported barrier")
		t.expect(not penetrated, label + ": vehicle never enters the barrier volume")
		var stopped := car.global_position
		var escape_forward := -car.global_basis.z
		car.call("set_controls", -1.0, 0.0)
		var minimum_y := stopped.y
		var maximum_false_speed := 0.0
		for i in range(150):
			var previous := car.global_position
			await tree.physics_frame
			minimum_y = minf(minimum_y, car.global_position.y)
			var step := car.global_position - previous
			if Vector2(step.x, step.z).length() < 0.00001:
				maximum_false_speed = maxf(maximum_false_speed, float(car.call("get_speed_kph")))
		var reverse_progress := (car.global_position - stopped).dot(-escape_forward)
		t.expect(reverse_progress > 3.0, label + ": held S reverses out without a reset")
		t.expect(maximum_false_speed < 2.0, label + ": stationary car does not report driving speed")
		t.expect(car.is_on_floor() and minimum_y > -0.05, label + ": escape retains road support")
		var reversed := car.global_position
		car.call("set_controls", 1.0, 0.0)
		await _ticks(tree, 120)
		var forward_progress := (car.global_position - reversed).dot(escape_forward)
		t.expect(forward_progress > 2.0, label + ": W drives forward again after reversing")
		t.expect(car.call("get_reset_count") == resets and car.call("get_rescue_count") == rescues,
			label + ": no manual reset or automatic rescue hid a trapped car")
		print("QA GUARDRAIL: %s reverse=%.3f m forward=%.3f m peak=%.1f km/h" % [
			label, reverse_progress, forward_progress, peak_kph])
	car.call("set_controls", 0.0, 0.0)

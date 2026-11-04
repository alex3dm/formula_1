extends RefCounted

const Helpers = preload("res://tests/test_helpers.gd")

func _walk(node: Node) -> Array[Node]:
	var result: Array[Node] = [node]
	for child in node.get_children():
		result.append_array(_walk(child))
	return result

func run(tree: SceneTree, t: RefCounted) -> void:
	var asset_exists := FileAccess.file_exists("res://assets/track/sochi_2021.glb")
	var manifest_exists := FileAccess.file_exists("res://assets/track/track_manifest.json")
	var loader_exists := FileAccess.file_exists("res://scripts/track_loader.gd")
	t.expect(asset_exists, "actual exported GLB exists")
	t.expect(manifest_exists, "actual source-derived manifest exists")
	t.expect(loader_exists, "track loader exists")
	if not (asset_exists and manifest_exists and loader_exists):
		return
	var wrapper_exists := ResourceLoader.exists("res://scenes/track_root.tscn")
	t.expect(wrapper_exists, "separate wrapper scene exists")
	if not wrapper_exists:
		return
	var packed := load("res://scenes/track_root.tscn") as PackedScene
	t.expect(packed != null, "wrapper scene imports")
	if packed == null:
		return
	var loader := packed.instantiate() as Node3D
	tree.root.add_child(loader)
	await tree.process_frame
	var sentinel := Node3D.new()
	sentinel.name = "ImportPreservationSentinel"
	loader.add_child(sentinel)
	var first: Node3D = loader.call("instantiate_track")
	var second: Node3D = loader.call("instantiate_track")
	t.expect(first != null and first == second, "track instantiation is idempotent")
	t.expect(loader.get_node_or_null("ImportPreservationSentinel") == sentinel, "wrapper manual nodes survive repeated load")
	t.expect(loader.has_node("CustomNodes"), "persistent wrapper custom-node slot survives asset import")
	if first == null:
		loader.queue_free()
		await tree.process_frame
		return
	t.expect(first.transform.is_equal_approx(Transform3D.IDENTITY), "no second axis transform")
	var manifest: Dictionary = loader.call("get_manifest")
	t.expect(manifest.get("units") == "m", "manifest natural metre units")
	t.expect(manifest.get("historical_epoch") == "2021-09-26", "historical epoch preserved")
	t.expect(manifest.get("official_length_m") == 5848.0, "official length unchanged")
	t.expect(manifest.get("turns", []).size() == 18, "all 18 turn references imported")
	t.expect(manifest.get("route_samples", []).size() > 2800, "complete full route samples")
	var nodes := _walk(first)
	var road_bodies: int = 0
	var visible_collision_meshes: int = 0
	var leaked_references: int = 0
	var textured_surfaces: int = 0
	var missing_materials: int = 0
	var normal_mapped_surfaces: int = 0
	var masked_fences: int = 0
	var landmark_bounds: Dictionary = {}
	for node in nodes:
		var custom: Dictionary = node.get_meta("extras", {})
		if node is Camera3D or node is Light3D or "PrivateReference" in str(node.name):
			leaked_references += 1
		if node is StaticBody3D and custom.get("generator_part") == "road":
			road_bodies += 1
			var shapes: int = 0
			for child in _walk(node):
				if child is CollisionShape3D and child.shape is ConcavePolygonShape3D:
					shapes += 1
				if child is MeshInstance3D and child.visible:
					visible_collision_meshes += 1
			t.expect(shapes > 0, "static road uses precise trimesh: " + str(node.name))
		if node is MeshInstance3D:
			if "colonly" in str(node.name).to_lower() and node.visible:
				visible_collision_meshes += 1
			var mesh_node := node as MeshInstance3D
			if custom.has("landmark_id"):
				var id: String = str(custom["landmark_id"])
				var bounds: AABB = mesh_node.global_transform * mesh_node.mesh.get_aabb()
				landmark_bounds[id] = (landmark_bounds[id] as AABB).merge(bounds) if landmark_bounds.has(id) else bounds
			for i in range(mesh_node.mesh.get_surface_count()):
				var material := mesh_node.mesh.surface_get_material(i) as BaseMaterial3D
				if material == null:
					missing_materials += 1
					continue
				if material.albedo_texture != null:
					textured_surfaces += 1
				if material.normal_enabled and material.normal_texture != null:
					normal_mapped_surfaces += 1
				if "FenceInfill" in str(node.name) and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
					masked_fences += 1
	t.expect(road_bodies >= 90, "all road chunks have static collision")
	t.expect(visible_collision_meshes == 0, "collision-only meshes are invisible")
	t.expect(leaked_references == 0, "reference nodes/cameras/lights excluded")
	t.expect(missing_materials == 0 and textured_surfaces > 0, "visual materials and embedded images present")
	t.expect(normal_mapped_surfaces > 0, "baked normal maps imported")
	t.expect(masked_fences > 0, "fence alpha imports as cutout, not opaque/blended")
	for item in manifest.get("landmarks", []):
		var id: String = item["id"]
		t.expect(landmark_bounds.has(id), "actual landmark mesh exists: " + id)
		if not landmark_bounds.has(id):
			continue
		var actual: AABB = landmark_bounds[id]
		var expected_size := Helpers.vector(item["extents"])
		var expected_center := Helpers.vector(item["position"]) + Vector3.UP * expected_size.y * 0.5
		t.expect(actual.get_center().distance_to(expected_center) < 0.001, "source-derived landmark position: " + id)
		t.expect(actual.size.distance_to(expected_size) < 0.001, "source-derived landmark extent: " + id)
	await tree.physics_frame
	await tree.physics_frame
	for path_name in ["route_samples", "pit_samples"]:
		var samples: Array = manifest.get(path_name, [])
		t.expect(samples.size() > 1, "drivable path present: " + path_name)
		var step: int = maxi(1, floori(samples.size() / 40.0))
		for i in range(0, samples.size(), step):
			var sample: Dictionary = samples[i]
			for lateral in [-float(sample["right_width_m"]) + 0.3, 0.0, float(sample["left_width_m"]) - 0.3]:
				var p: Vector3 = Helpers.vector(sample["position"]) + Helpers.vector(sample["left"]) * float(lateral)
				var query := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 5, p - Vector3.UP * 5)
				var hit := first.get_world_3d().direct_space_state.intersect_ray(query)
				t.expect(not hit.is_empty(), "%s road contact %d / %.1f" % [path_name, i, lateral])
				if not hit.is_empty():
					t.expect(absf((hit["position"] as Vector3).y - p.y) < 0.01, "imported road height matches source")
	loader.queue_free()
	await tree.process_frame

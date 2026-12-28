extends RefCounted

const Loader = preload("res://scripts/track_loader.gd")
const RuntimeScene = preload("res://scenes/time_attack.tscn")

class BrokenLoader extends "res://scripts/track_loader.gd":
	var failure_mode := ""
	var scene_requests: Array[String] = []

	func _read_manifest(path: String) -> Dictionary:
		if failure_mode == "manifest_missing":
			return {}
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		match failure_mode:
			"manifest_identity": data.circuit_id = "sochi-2021"
			"manifest_units": data.units = "cm"
			"manifest_schema": data.schema_version = 99
			"route": data.route_samples = []
			"spawn": data.spawn_forward = []
		return data

	func _load_scene(path: String) -> PackedScene:
		scene_requests.append(path)
		if failure_mode == "scene_missing":
			return null
		if failure_mode == "scene_identity":
			return load("res://assets/track/sochi_2021.glb") as PackedScene
		if failure_mode == "scene_unowned":
			var root := Node3D.new()
			var road := StaticBody3D.new()
			road.set_meta("extras", {"generator_part":"road"})
			root.add_child(road)
			road.owner = root
			var packed := PackedScene.new()
			packed.pack(root)
			root.free()
			return packed
		return load(path) as PackedScene

func _walk(node: Node) -> Array[Node]:
	var nodes: Array[Node] = [node]
	for child in node.get_children():
		nodes.append_array(_walk(child))
	return nodes

func test_tracks_match_metric_manifests(tracks: Script, t: RefCounted) -> void:
	var entries: Array[Dictionary] = tracks.call("all")
	t.expect(entries.size() == 2, "two trusted circuits")
	t.expect(tracks.get("DEFAULT_ID") == "sochi-2021", "legacy default")
	for entry in entries:
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(entry.manifest_path))
		t.expect(manifest.circuit_id == entry.id and manifest.units == "m", "matching metric identity: " + entry.id)
		t.expect(manifest.official_length_m == entry.official_length_m and manifest.turns.size() == entry.turn_count,
			"metadata derives from the accepted metric manifest: " + entry.id)
		t.expect(ResourceLoader.exists(entry.scene_path), "selected model is an importable resource: " + entry.id)
	var monza: Dictionary = tracks.call("get_track", "monza-2026")
	t.expect(monza.turn_count == 11 and monza.official_length_m == 5793, "accepted Monza configuration")
	monza.name = "corrupted local copy"
	entries[0].manifest_path = "invalid local copy"
	t.expect(tracks.call("get_track", "monza-2026").name == "Монца", "catalog getters return copies")
	t.expect(tracks.call("all")[0].manifest_path == "res://assets/track/track_manifest.json", "all returns copies")
	t.expect(tracks.call("get_track", "unknown").is_empty(), "unknown catalog ID is not Sochi")

func test_configure_before_tree_avoids_default_sochi_instance(tree: SceneTree, t: RefCounted) -> void:
	var runtime := RuntimeScene.instantiate()
	var loader := runtime.get_node("World/TrackRoot")
	t.expect(loader.get("_track") == null, "detached runtime did not instantiate default Sochi")
	t.expect(runtime.call("configure_track", "monza-2026").ok, "configure selected runtime while detached")
	t.expect(loader.call("get_track_id") == "monza-2026" and loader.get("_track") == null,
		"existing child configured before its ready, without loading a model early")
	tree.root.add_child(runtime)
	await tree.physics_frame
	var manifest: Dictionary = loader.call("get_manifest")
	t.expect(manifest.get("circuit_id") == "monza-2026", "ready consumes selected manifest")
	t.expect(loader.call("get_manifest") == manifest, "repeated manifest getter is stable")
	var imported: Node3D = loader.call("instantiate_track")
	t.expect(imported != null and loader.call("instantiate_track") == imported, "only one selected model instance")
	if imported != null:
		var road_count := 0
		var foreign_count := 0
		for node in _walk(imported):
			var extras: Dictionary = node.get_meta("extras", {})
			if extras.get("generator_part") == "road":
				road_count += 1
			if extras.has("generator_owner") and extras.generator_owner != "monza_2026":
				foreign_count += 1
		t.expect(road_count >= 90 and foreign_count == 0, "actual Monza road/collisions, no default Sochi nodes")
	t.expect(runtime.call("snapshot").get("track_id") == "monza-2026", "snapshot identifies the selected track")
	t.expect(not runtime.call("configure_track", "sochi-2021").ok, "cannot change a live runtime")
	t.expect(runtime.call("snapshot").get("track_id") == "monza-2026", "late configuration cannot rewrite identity")
	t.expect(runtime.call("start", "fixture-owner").ok, "selected metric route starts")
	# Arrange earned session progress and observe the final crossing only.
	# This is a controller boundary fixture, NOT a full physical three-lap run.
	var completed: Array[Dictionary] = []
	runtime.finished.connect(func(result: Dictionary): completed.append(result))
	var session: RefCounted = runtime.get("_session")
	var route: RefCounted = runtime.get("_route")
	var length: float = route.call("get_length_m")
	session.call("tick", .1, 0.0, .5)
	for lap in range(2):
		for fraction in [.25,.5,.75]:
			session.call("tick", 1.0, length*fraction)
		session.call("tick", .1, 0.0, .5)
	for fraction in [.25,.5,.75]:
		session.call("tick", 1.0, length*fraction)
	runtime.set("_hint", length-1)
	runtime.set("_previous", route.call("point_at", length-1).pose.origin)
	runtime.get_node("World/TestVehicle").global_position = route.call("point_at", 1.0).pose.origin
	runtime.call("_observe_physics", 1.0/60)
	t.expect(completed.size() == 1 and completed[0].get("track_id") == "monza-2026",
		"finished payload retains selected circuit")
	var weak: WeakRef = weakref(imported)
	runtime.queue_free()
	await tree.process_frame
	t.expect(weak.get_ref() == null, "previous heavy track released before another world")
	var default_world := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(default_world)
	await tree.process_frame
	t.expect(default_world.get_node("TrackRoot").call("get_manifest").get("circuit_id") == "sochi-2021",
		"direct legacy world still defaults to Sochi")
	default_world.queue_free()
	await tree.process_frame

func test_explicit_monza_failure_never_falls_back(tree: SceneTree, t: RefCounted) -> void:
	for mode in ["manifest_missing","manifest_identity","manifest_units","manifest_schema","route","spawn","scene_missing","scene_identity","scene_unowned"]:
		var runtime := RuntimeScene.instantiate()
		var world := runtime.get_node("World")
		var previous := world.get_node("TrackRoot")
		world.remove_child(previous)
		previous.free()
		var loader := BrokenLoader.new()
		loader.name = "TrackRoot"
		loader.failure_mode = mode
		world.add_child(loader)
		t.expect(runtime.call("configure_track", "monza-2026").ok, "known selection accepted before loading: " + mode)
		tree.root.add_child(runtime)
		await tree.process_frame
		var started: Dictionary = runtime.call("start", "fixture-owner")
		t.expect(not started.ok and not str(started.get("error", "")).is_empty(), "controlled start failure: " + mode)
		t.expect(loader.get("_track") == null, "no Sochi fallback or unvalidated model: " + mode)
		t.expect(not str(loader.call("get_load_error")).is_empty(), "diagnostic retained: " + mode)
		t.expect(loader.call("get_track_id") == "monza-2026", "failed explicit selection remains Monza: " + mode)
		t.expect(loader.scene_requests.all(func(path: String): return path == "res://assets/track/monza_2026/monza_2026.glb"),
			"production requested only the selected trusted model: " + mode)
		runtime.queue_free()
		await tree.process_frame
	var unknown := RuntimeScene.instantiate()
	t.expect(not unknown.call("configure_track", "unknown").ok, "unknown selection rejected")
	tree.root.add_child(unknown)
	await tree.process_frame
	t.expect(not unknown.call("start", "fixture-owner").ok, "unknown selection cannot start")
	t.expect(unknown.get_node("World/TrackRoot").get("_track") == null, "unknown selection never creates Sochi")
	unknown.queue_free()
	await tree.process_frame

func _wind_uv_spans_blade(mesh: Mesh, surface: int) -> bool:
	var arrays := mesh.surface_get_arrays(surface)
	var coordinates: Variant = arrays[Mesh.ARRAY_TEX_UV2]
	if not coordinates is PackedVector2Array or coordinates.size() != arrays[Mesh.ARRAY_VERTEX].size():
		return false
	var minimum := INF
	var maximum := -INF
	for uv in coordinates:
		minimum = minf(minimum, uv.x)
		maximum = maxf(maximum, uv.x)
	return is_zero_approx(minimum) and is_equal_approx(maximum, 1.0)

func test_monza_grass_materials_are_scoped(t: RefCounted) -> void:
	var loader := Loader.new()
	t.expect(loader.configure_track("monza-2026").ok, "configure actual Monza model")
	var model := loader.instantiate_track()
	t.expect(model != null, "Monza loads with its grass resources")
	if model == null:
		loader.free()
		return
	var ground_count := 0
	var grass_count := 0
	var failures: Array[String] = []
	var blade_mesh: Mesh
	for node in _walk(model):
		var visual := node as MeshInstance3D
		if visual == null or visual.mesh == null:
			continue
		var extras: Dictionary = visual.get_meta("extras", {})
		var ground := bool(extras.get("terrain_tile", false))
		var grass := bool(extras.get("grass_patch", false))
		if ground:
			ground_count += 1
		if grass:
			grass_count += 1
			blade_mesh = visual.mesh
			if not extras.get("grass_wind_uv", false):
				failures.append("%s has no imported wind metadata" % visual.name)
		for surface in visual.mesh.get_surface_count():
			var override := visual.get_surface_override_material(surface)
			if not ground and not grass:
				if override != null:
					failures.append("unrelated material changed on %s" % visual.name)
				continue
			var material := override as ShaderMaterial
			var path := "res://shaders/monza_grass_ground.gdshader" if ground else "res://shaders/monza_grass_wind.gdshader"
			if material == null or material.shader == null or material.shader.resource_path != path:
				failures.append("wrong material on %s" % visual.name)
				continue
			var original := visual.mesh.surface_get_material(surface) as StandardMaterial3D
			if original == null or material.get_shader_parameter("base_texture") != original.albedo_texture:
				failures.append("original texture lost on %s" % visual.name)
			if grass and (not _wind_uv_spans_blade(visual.mesh, surface)
					or not is_equal_approx(float(material.get_shader_parameter("wind_amplitude_m")), .04)):
				failures.append("incorrect root, tip or wind bound on %s" % visual.name)
	t.expect(ground_count > 0 and grass_count > 0, "actual terrain tiles and grass patches were inspected")
	t.expect(failures.is_empty(), "only intended nodes use grass shaders: %s (%d deviations)" % [str(failures.slice(0, 5)), failures.size()])
	if blade_mesh != null and loader.has_method("_apply_monza_grass"):
		var legacy_model := Node3D.new()
		var legacy := MeshInstance3D.new()
		legacy.mesh = blade_mesh
		legacy.set_meta("extras", {"grass_patch":true})
		legacy_model.add_child(legacy)
		loader.call("_apply_monza_grass", legacy_model)
		t.expect(legacy.get_surface_override_material(0) == null, "old grass without wind metadata stays visible and static")
		legacy_model.free()
	loader.free()

	var sochi := Loader.new()
	var sochi_model := sochi.instantiate_track()
	t.expect(sochi_model != null, "default Sochi model still loads")
	if sochi_model != null:
		t.expect(_walk(sochi_model).all(func(node: Node):
			var visual := node as MeshInstance3D
			return visual == null or visual.mesh == null or visual.get_surface_override_material(0) == null),
			"Sochi kept its imported materials")
	sochi.free()

func run(tree: SceneTree, t: RefCounted) -> void:
	var probe := Loader.new()
	var runtime := RuntimeScene.instantiate()
	var available := ResourceLoader.exists("res://scripts/race_tracks.gd")
	t.expect(available, "trusted circuit catalog exists")
	t.expect(probe.has_method("configure_track"), "loader supports detached circuit configuration")
	t.expect(runtime.has_method("configure_track"), "runtime forwards detached circuit configuration")
	var supported := available and probe.has_method("configure_track") and runtime.has_method("configure_track")
	probe.free()
	runtime.free()
	if not supported:
		return
	var tracks := load("res://scripts/race_tracks.gd") as Script
	test_tracks_match_metric_manifests(tracks,t)
	test_monza_grass_materials_are_scoped(t)
	await test_configure_before_tree_avoids_default_sochi_instance(tree,t)
	await test_explicit_monza_failure_never_falls_back(tree,t)

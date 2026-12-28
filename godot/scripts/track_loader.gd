class_name TrackLoader
extends Node3D

# Legacy constants remain available to direct Sochi tools.
const ASSET_PATH := "res://assets/track/sochi_2021.glb"
const MANIFEST_PATH := "res://assets/track/track_manifest.json"
const Tracks = preload("res://scripts/race_tracks.gd")
const Route = preload("res://scripts/race_route.gd")
const GRASS_GROUND = preload("res://shaders/monza_grass_ground.gdshader")
const GRASS_WIND = preload("res://shaders/monza_grass_wind.gdshader")

var _track: Node3D
var _manifest: Dictionary = {}
var _track_id := Tracks.DEFAULT_ID
var _definition: Dictionary = Tracks.get_track(Tracks.DEFAULT_ID)
var _load_error := ""

func configure_track(track_id: String) -> Dictionary:
	if is_inside_tree() or is_instance_valid(_track):
		return {"ok":false,"error":"track_configuration_after_load"}
	_track_id = track_id
	_definition = Tracks.get_track(track_id)
	_manifest = {}
	_load_error = ""
	if _definition.is_empty():
		_fail("Неизвестная трасса")
		return {"ok":false,"error":_load_error}
	return {"ok":true}

func get_track_id() -> String:
	return _track_id

func get_load_error() -> String:
	return _load_error

func has_offtrack_support() -> bool:
	if not is_instance_valid(_track):
		return false
	for collider in _track.find_children("*", "StaticBody3D", true, false):
		var extras: Variant = collider.get_meta("extras", {})
		if extras is Dictionary and extras.get("surface") == "offtrack_ground":
			return true
	return false

func _fail(message: String) -> void:
	_load_error = "[%s] %s" % [_track_id,message]

func _read_manifest(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK or not parser.data is Dictionary:
		return {}
	return parser.data

func _load_scene(path: String) -> PackedScene:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as PackedScene

func _valid_vector(value: Variant) -> bool:
	if not value is Array or value.size() != 3:
		return false
	for item in value:
		if not (item is float or item is int) or not is_finite(float(item)):
			return false
	return true

func _valid_samples(value: Variant, minimum: int) -> bool:
	if not value is Array or value.size() < minimum:
		return false
	var previous := -1.0
	for row in value:
		if not row is Dictionary:
			return false
		for key in ["position","forward","left"]:
			if not _valid_vector(row.get(key)):
				return false
		for key in ["s_m","left_width_m","right_width_m"]:
			if not (row.get(key) is float or row.get(key) is int) or not is_finite(float(row[key])):
				return false
		if float(row.s_m) <= previous or minf(float(row.left_width_m),float(row.right_width_m)) <= 0:
			return false
		previous = float(row.s_m)
	return true

func _ready() -> void:
	instantiate_track()

func get_manifest() -> Dictionary:
	if not _load_error.is_empty():
		return {}
	if not _manifest.is_empty():
		return _manifest
	if _definition.is_empty():
		_fail("Неизвестная трасса")
		return {}
	var path: String = _definition.manifest_path
	var data := _read_manifest(path)
	if data.is_empty():
		_fail("Не найден или повреждён манифест: " + path)
		return {}
	var turns: Variant = data.get("turns")
	if data.get("schema_version") != 1 or data.get("units") != "m" or data.get("circuit_id") != _track_id or \
			data.get("generator_owner") != _definition.generator_owner or \
			data.get("official_length_m") != _definition.official_length_m or \
			not turns is Array or turns.size() != _definition.turn_count:
		_fail("Метрический манифест не соответствует выбранной трассе: " + path)
		return {}
	if not _valid_vector(data.get("spawn_position")) or not _valid_vector(data.get("spawn_forward")) or \
			not _valid_samples(data.get("route_samples"),3) or not _valid_samples(data.get("pit_samples"),2):
		_fail("Некорректные координаты маршрута/старта: " + path)
		return {}
	var forward: Array = data.spawn_forward
	if Vector3(forward[0],forward[1],forward[2]).length_squared() < .01:
		_fail("Некорректное направление старта: " + path)
		return {}
	var validated := Route.new().configure(data)
	if not validated.ok:
		_fail("Некорректный маршрут: " + str(validated.error))
		return {}
	_manifest = data
	return _manifest

func _model_identity(node: Node) -> Dictionary:
	var road := false
	var pending: Array[Node] = [node]
	while not pending.is_empty():
		var current: Node = pending.pop_back()
		var extras: Variant = current.get_meta("extras", {})
		if not extras is Dictionary:
			return {"ok":false}
		if extras.has("generator_owner") and extras.generator_owner != _definition.generator_owner:
			return {"ok":false}
		road = road or (extras.get("generator_part") == "road" and
			extras.get("generator_owner") == _definition.generator_owner)
		pending.append_array(current.get_children())
	return {"ok":road}

func _apply_monza_grass(model: Node3D) -> void:
	var materials := {GRASS_GROUND:{}, GRASS_WIND:{}}
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var visual := node as MeshInstance3D
		if visual.mesh == null:
			continue
		var extras: Dictionary = visual.get_meta("extras", {})
		var shader: Shader
		if extras.get("terrain_tile", false):
			shader = GRASS_GROUND
		elif extras.get("grass_patch", false) and extras.get("grass_wind_uv", false):
			shader = GRASS_WIND
		else:
			continue
		var overrides: Dictionary = materials[shader]
		for surface in visual.mesh.get_surface_count():
			var source := visual.mesh.surface_get_material(surface) as StandardMaterial3D
			if source == null or source.albedo_texture == null:
				continue
			var material: ShaderMaterial = overrides.get(source)
			if material == null:
				material = ShaderMaterial.new()
				material.shader = shader
				material.set_shader_parameter("base_texture", source.albedo_texture)
				material.set_shader_parameter("base_color", source.albedo_color)
				material.set_shader_parameter("roughness", source.roughness)
				if shader == GRASS_WIND:
					material.set_shader_parameter("wind_amplitude_m", .04)
				overrides[source] = material
			visual.set_surface_override_material(surface, material)

func instantiate_track() -> Node3D:
	if is_instance_valid(_track):
		return _track
	if get_manifest().is_empty():
		return null
	var path: String = _definition.scene_path
	var packed := _load_scene(path)
	if packed == null:
		_fail("Не удалось загрузить модель: " + path)
		return null
	var node := packed.instantiate()
	if not node is Node3D or not _model_identity(node).ok:
		node.free()
		_fail("Модель не соответствует выбранной трассе: " + path)
		return null
	_track = node as Node3D
	_track.name = "ImportedTrack"
	if _track_id == "monza-2026":
		_apply_monza_grass(_track)
	# Standard Blender GLB already maps (E,N,U) to (E,U,-N).
	add_child(_track)
	return _track

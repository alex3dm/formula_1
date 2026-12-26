extends Node3D

const Platform = preload("res://scripts/race_platform.gd")
const Tracks = preload("res://scripts/race_tracks.gd")

# Direction from the scene toward the sun: ahead/right of the start straight,
# about 16 degrees above the horizon (kept low enough to sit inside the
# default chase frame). Fixed dry-day scene, no time of day.
const SUN_DIRECTION := Vector3(-0.816, 0.276, 0.507)
const TRACK_RETURN_MARGIN_M := 10.0
const TRACK_RETURN_OFFSET_M := 0.2
const TRACK_SEARCH_WINDOW := 96

var track_return_enabled := true
var _car: CharacterBody3D
var _track_samples: Array[Dictionary] = []
var _last_track_index := 0

func _ready() -> void:
	var loader := get_node("TrackRoot") as TrackLoader
	var manifest: Dictionary = loader.call("get_manifest")
	if manifest.is_empty():
		return
	get_node("HudLayer/Hud").set_track_context(Tracks.get_track(str(manifest.circuit_id)))
	var position_: Array = manifest["spawn_position"]
	var forward_: Array = manifest["spawn_forward"]
	var position := Vector3(position_[0], position_[1], position_[2]) + Vector3.UP * 0.2
	var forward := Vector3(forward_[0], forward_[1], forward_[2]).normalized()
	_car = get_node("TestVehicle") as CharacterBody3D
	_build_track_samples(manifest)
	if not loader.has_offtrack_support():
		_setup_offtrack_ground(manifest)
	_car.call("reset_to", Transform3D(Basis.looking_at(forward, Vector3.UP), position))
	_setup_daylight()
	get_node("CameraRig").call("bind", _car)
	_last_track_index = _nearest_track_index(_car.global_position, true)

func _setup_offtrack_ground(manifest: Dictionary) -> void:
	# Legacy tracks have a visual ParkGround only. Give the whole park
	# block a real floor at the racing-surface level: leaving the road must not
	# lower the car by 0.18 m. It is game-side, so a later GLB re-export cannot
	# remove it.
	var samples: Array = manifest.get("route_samples", [])
	if samples.is_empty() or get_node_or_null("OffTrackGround") != null:
		return
	var min_x: float = INF
	var max_x: float = -INF
	var min_z: float = INF
	var max_z: float = -INF
	for point in samples:
		var p: Array = point["position"]
		min_x = minf(min_x, float(p[0]))
		max_x = maxf(max_x, float(p[0]))
		min_z = minf(min_z, float(p[2]))
		max_z = maxf(max_z, float(p[2]))
	var body := StaticBody3D.new()
	body.name = "OffTrackGround"
	body.set_meta("surface", "offtrack_ground")
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = Vector3(max_x - min_x + 320.0, 1.0, max_z - min_z + 320.0)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	body.position = Vector3((min_x + max_x) * 0.5, -0.5, (min_z + max_z) * 0.5)
	add_child(body)


func _build_track_samples(manifest: Dictionary) -> void:
	_track_samples.clear()
	for point in manifest.get("route_samples", []):
		var position: Array = point["position"]
		var forward: Array = point["forward"]
		var left: Array = point["left"]
		_track_samples.append({
			"position": Vector3(position[0], position[1], position[2]),
			"forward": Vector3(forward[0], forward[1], forward[2]).normalized(),
			"left": Vector3(left[0], left[1], left[2]).normalized(),
			"left_width": float(point["left_width_m"]),
			"right_width": float(point["right_width_m"]),
		})


func _nearest_track_index(position: Vector3, full_scan: bool) -> int:
	var count := _track_samples.size()
	if count == 0:
		return -1
	var best_index := _last_track_index
	var best_distance := INF
	var first := 0
	var last := count - 1
	if not full_scan:
		first = -TRACK_SEARCH_WINDOW
		last = TRACK_SEARCH_WINDOW
	for offset in range(first, last + 1):
		var index := posmod(_last_track_index + offset, count)
		var sample: Dictionary = _track_samples[index]
		var delta: Vector3 = position - (sample["position"] as Vector3)
		var distance := delta.x * delta.x + delta.z * delta.z
		if distance < best_distance:
			best_distance = distance
			best_index = index
	if not full_scan:
		var low := posmod(_last_track_index - TRACK_SEARCH_WINDOW, count)
		var high := posmod(_last_track_index + TRACK_SEARCH_WINDOW, count)
		if best_index == low or best_index == high or best_distance > 8.0 * 8.0:
			return _nearest_track_index(position, true)
	return best_index


func _physics_process(_delta: float) -> void:
	if not track_return_enabled or _car == null or _track_samples.is_empty():
		return
	var index := _nearest_track_index(_car.global_position, false)
	if index < 0:
		return
	var sample: Dictionary = _track_samples[index]
	var delta: Vector3 = _car.global_position - (sample["position"] as Vector3)
	var lateral := delta.dot(sample["left"] as Vector3)
	var outside := maxf(lateral - float(sample["left_width"]),
		-lateral - float(sample["right_width"]))
	if outside > TRACK_RETURN_MARGIN_M:
		_return_to_track(sample, index)


func _return_to_track(sample: Dictionary, index: int) -> void:
	var forward: Vector3 = sample["forward"]
	var position: Vector3 = (sample["position"] as Vector3) + Vector3.UP * TRACK_RETURN_OFFSET_M
	_car.call("rescue_to", Transform3D(Basis.looking_at(forward, Vector3.UP), position))
	_last_track_index = index

func _process(_delta: float) -> void:
	var hud := get_node_or_null("HudLayer/Hud")
	if hud != null:
		hud.call("set_status", get_node("TestVehicle").call("get_speed_kph"), get_node("CameraRig").call("get_mode_label"))

func _setup_daylight() -> void:
	if not has_node("Daylight"):
		var sun := DirectionalLight3D.new()
		sun.name = "Daylight"
		sun.basis = Basis.looking_at(-SUN_DIRECTION.normalized(), Vector3.UP)
		sun.light_color = Color(1.0, 0.88, 0.72)
		sun.light_energy = 2.1
		sun.light_specular = 0.1
		sun.shadow_enabled = true
		sun.directional_shadow_max_distance = 150.0
		add_child(sun)
	if not has_node("WorldEnvironment"):
		var environment := Environment.new()
		environment.background_mode = Environment.BG_SKY
		var sky_material := ProceduralSkyMaterial.new()
		sky_material.sky_top_color = Color(0.26, 0.49, 0.78)
		sky_material.sky_horizon_color = Color(0.74, 0.82, 0.91)
		sky_material.ground_bottom_color = Color(0.15, 0.17, 0.14)
		sky_material.ground_horizon_color = Color(0.72, 0.76, 0.71)
		sky_material.sun_angle_max = 7.0
		sky_material.sun_curve = 0.08
		var sky := Sky.new()
		sky.sky_material = sky_material
		environment.sky = sky
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		environment.ambient_light_energy = 0.8
		environment.glow_intensity = 0.35
		environment.glow_strength = 1.0
		environment.glow_bloom = 0.05
		environment.glow_hdr_threshold = 1.8
		environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
		environment.fog_sky_affect = 0.0
		environment.fog_light_color = Color(0.72, 0.81, 0.89)
		environment.fog_density = 0.00045
		apply_environment_profile(environment,Platform.is_tv() or Platform.is_touch())
		var world := WorldEnvironment.new()
		world.name = "WorldEnvironment"
		world.environment = environment
		add_child(world)

func apply_environment_profile(environment: Environment, tv_mode: bool) -> void:
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR if tv_mode else Environment.TONE_MAPPER_FILMIC
	environment.glow_enabled = not tv_mode
	environment.fog_enabled = not tv_mode

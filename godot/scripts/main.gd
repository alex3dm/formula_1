extends Node3D

func _ready() -> void:
	var loader := get_node("TrackRoot") as Node3D
	var manifest: Dictionary = loader.call("get_manifest")
	if manifest.is_empty():
		return
	var position_: Array = manifest["spawn_position"]
	var forward_: Array = manifest["spawn_forward"]
	var position := Vector3(position_[0], position_[1], position_[2]) + Vector3.UP * 0.2
	var forward := Vector3(forward_[0], forward_[1], forward_[2]).normalized()
	get_node("TestVehicle").call("reset_to", Transform3D(Basis.looking_at(forward, Vector3.UP), position))
	_setup_daylight()
	get_node("CameraRig").call("bind", get_node("TestVehicle"))

func _process(_delta: float) -> void:
	var hud := get_node_or_null("HudLayer/Hud")
	if hud != null:
		hud.call("set_status", get_node("TestVehicle").call("get_speed_kph"), get_node("CameraRig").call("get_mode_label"))

func _setup_daylight() -> void:
	if not has_node("Daylight"):
		var sun := DirectionalLight3D.new()
		sun.name = "Daylight"
		sun.rotation_degrees = Vector3(-42, -30, 0)
		sun.light_energy = 1.8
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
		var sky := Sky.new()
		sky.sky_material = sky_material
		environment.sky = sky
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		environment.ambient_light_energy = 0.6
		environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		environment.fog_enabled = true
		environment.fog_light_color = Color(0.72, 0.81, 0.89)
		environment.fog_density = 0.00045
		var world := WorldEnvironment.new()
		world.name = "WorldEnvironment"
		world.environment = environment
		add_child(world)

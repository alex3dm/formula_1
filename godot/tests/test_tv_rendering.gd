extends RefCounted

func test_tv_environment_avoids_unsupported_effects(tree: SceneTree, t: RefCounted) -> void:
	var world := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(world)
	await tree.process_frame
	t.expect(world.has_method("apply_environment_profile"),"world exposes a renderer-only TV adaptation")
	if world.has_method("apply_environment_profile"):
		var environment: Environment = world.get_node("WorldEnvironment").environment
		var sun_pose: Transform3D = world.get_node("Daylight").transform
		var car_pose: Transform3D = world.get_node("TestVehicle").transform
		var collision_count: int = world.find_children("*","CollisionShape3D",true,false).size()
		world.apply_environment_profile(environment,true)
		t.expect(not environment.glow_enabled and not environment.fog_enabled,"TV disables unsupported effects")
		t.expect(environment.tonemap_mode == Environment.TONE_MAPPER_LINEAR,"TV uses compatible tonemap")
		t.expect(world.get_node("Daylight").transform == sun_pose and world.get_node("TestVehicle").transform == car_pose,"graphics adaptation cannot move lights or vehicle")
		t.expect(world.find_children("*","CollisionShape3D",true,false).size() == collision_count,"graphics adaptation keeps actual track/car collisions")
		world.apply_environment_profile(environment,false)
		t.expect(environment.glow_enabled and environment.fog_enabled and environment.tonemap_mode == Environment.TONE_MAPPER_FILMIC,"desktop filmic glow/fog profile unchanged")
		t.expect(is_equal_approx(environment.glow_intensity,0.35) and is_equal_approx(environment.fog_density,0.00045),"desktop lighting values unchanged")
	world.queue_free()
	await tree.process_frame

func test_desktop_profile_and_save_name_unchanged(_tree: SceneTree, t: RefCounted) -> void:
	t.expect(ProjectSettings.get_setting_with_override("application/config/name") == "Сочи Автодром — реконструкция 2021","desktop application/save identity unchanged")
	t.expect(ProjectSettings.get_setting_with_override("rendering/renderer/rendering_method") == "mobile","effective desktop renderer remains Mobile")
	t.expect(ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile") == "gl_compatibility","mobile exporter chooses GLES, not required Vulkan")
	t.expect(ProjectSettings.get_setting("application/config/name.android_tv","") == "Race: Time Attack","export feature owns new TV display name")
	t.expect(ProjectSettings.get_setting("display/window/size/viewport_width") == 1920 and ProjectSettings.get_setting("display/window/size/viewport_height") == 1080,"TV viewport stays 1080p")
	t.expect(ProjectSettings.get_setting("display/window/size/mode.android_tv",-1) == Window.MODE_FULLSCREEN,"TV fullscreen override does not change desktop mode")

func run(tree: SceneTree, t: RefCounted) -> void:
	await test_tv_environment_avoids_unsupported_effects(tree,t)
	test_desktop_profile_and_save_name_unchanged(tree,t)

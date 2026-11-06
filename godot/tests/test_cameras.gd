extends RefCounted

func _walk(node: Node) -> Array[Node]:
	var result: Array[Node] = [node]
	for child in node.get_children():
		result.append_array(_walk(child))
	return result

func _current_count(node: Node) -> int:
	var count: int = 0
	for child in _walk(node):
		if child is Camera3D and child.current:
			count += 1
	return count

func _ticks(tree: SceneTree, count: int) -> void:
	for i in range(count):
		await tree.physics_frame

func _key(physical: int, pressed: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical
	event.keycode = physical
	event.pressed = pressed
	event.echo = echo
	Input.parse_input_event(event)

func run(tree: SceneTree, t: RefCounted) -> void:
	var rig_exists := FileAccess.file_exists("res://scenes/camera_rig.tscn")
	var hud_exists := FileAccess.file_exists("res://scenes/hud.tscn")
	t.expect(rig_exists, "three-camera rig scene exists")
	t.expect(hud_exists, "speed/mode HUD scene exists")
	if not (rig_exists and hud_exists):
		return
	var rig_scene := load("res://scenes/camera_rig.tscn") as PackedScene
	var car_scene := load("res://scenes/test_vehicle.tscn") as PackedScene
	var ground_scene := load("res://tests/fixtures/vehicle_ground.tscn") as PackedScene
	t.expect(rig_scene != null, "camera script compiles and scene loads")
	if rig_scene == null:
		return
	var fixture := ground_scene.instantiate() as Node3D
	tree.root.add_child(fixture)
	var car := car_scene.instantiate() as CharacterBody3D
	car.set("read_player_input", false)
	fixture.add_child(car)
	car.call("reset_to", Transform3D(Basis.IDENTITY, Vector3(0, 0.35, 0)))
	car.call("set_controls", 1.0, 0.2)
	await _ticks(tree, 60)
	var rig := rig_scene.instantiate() as Node3D
	fixture.add_child(rig)
	var before_pose := car.global_transform
	var before_velocity := car.velocity
	rig.call("bind", car)
	t.expect(car.global_transform.is_equal_approx(before_pose) and car.velocity.is_equal_approx(before_velocity), "binding preserves moving vehicle")
	var cameras: Array[Camera3D] = []
	var viewports: int = 0
	for node in _walk(rig):
		if node is Camera3D:
			cameras.append(node)
		if node is SubViewport:
			viewports += 1
	t.expect(cameras.size() == 3 and viewports == 0, "three cameras share one viewport")
	var notifications: Array = []
	rig.connect("mode_changed", func(mode: int, label: String): notifications.append([mode, label]))
	var labels := ["Сверху", "Сзади", "Из машины"]
	for mode in range(3):
		# No await here: any pose/velocity difference would be a switching side effect.
		rig.call("set_mode", mode)
		t.expect(car.global_transform.is_equal_approx(before_pose), "same-frame camera preserves pose: " + str(mode))
		t.expect(car.velocity.is_equal_approx(before_velocity), "same-frame camera preserves velocity: " + str(mode))
		t.expect(rig.call("get_mode_label") == labels[mode], "Russian camera label: " + str(mode))
		t.expect(_current_count(rig) == 1, "exactly one active camera: " + str(mode))
	t.expect(notifications.size() == 3 and notifications[-1] == [2, "Из машины"], "mode_changed reports selected mode and label")
	rig.call("set_mode", 0)
	for expected in [1, 2, 0]:
		rig.call("cycle_mode")
		t.expect(rig.call("get_mode_label") == labels[expected] and _current_count(rig) == 1, "TOP CHASE COCKPIT cycle: " + str(expected))
	rig.call("set_mode", 99)
	t.expect(rig.call("get_mode_label") == "Сверху", "invalid camera mode does not corrupt selection")

	_key(KEY_TAB, true)
	await tree.process_frame
	await tree.process_frame
	t.expect(rig.call("get_mode_label") == "Сзади", "Tab press cycles once")
	for i in range(3):
		_key(KEY_TAB, true, true)
		await tree.process_frame
	t.expect(rig.call("get_mode_label") == "Сзади", "held/echo Tab never cycles repeatedly")
	_key(KEY_TAB, false)
	for mode in range(3):
		_key(KEY_1 + mode, true)
		await tree.process_frame
		await tree.process_frame
		t.expect(rig.call("get_mode_label") == labels[mode], "physical direct camera key: " + str(mode + 1))
		_key(KEY_1 + mode, false)

	for mode in range(3):
		car.call("reset_to", Transform3D(Basis.IDENTITY, Vector3(30, 0.35, -40)))
		rig.call("set_mode", mode)
		await _ticks(tree, 4)
		t.expect(_current_count(rig) == 1, "reset preserves working camera: " + str(mode))
		var camera := tree.root.get_camera_3d()
		t.expect(camera.global_position.is_finite(), "reset camera finite: " + str(mode))
		if mode == 0:
			t.expect(camera.global_position.y > car.global_position.y + 20, "top camera has overview height")
			t.expect(Vector2(camera.global_position.x, camera.global_position.z).distance_to(Vector2(car.global_position.x, car.global_position.z)) < 0.01, "top camera follows relocated car")
		if mode == 2:
			t.expect(car.has_method("get_driver_view"), "vehicle exposes driver view for cockpit")
			if car.has_method("get_driver_view"):
				var driver_view: Transform3D = car.call("get_driver_view")
				t.expect(camera.global_position.distance_to(driver_view.origin) < 0.01,
					"cockpit uses McLaren DriverEye")
			var local := car.global_transform.affine_inverse() * camera.global_position
			t.expect(local.y > 0.5 and local.y < 1.0 and absf(local.x) < 0.1 and absf(local.z) < 1.0,
				"cockpit sits in the McLaren cockpit")
			t.expect((-camera.global_basis.z).dot(-car.global_basis.z) > 0.99, "cockpit looks forward independently of control input")

	# A high, actual physics wall behind the car must shorten the chase arm.
	car.call("reset_to", Transform3D(Basis.IDENTITY, Vector3(0, 0.35, 0)))
	var wall := StaticBody3D.new()
	wall.position = Vector3(0, 1.5, 4)
	var shape := BoxShape3D.new()
	shape.size = Vector3(40, 3, 1)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	wall.add_child(collision)
	fixture.add_child(wall)
	rig.call("set_mode", 1)
	await _ticks(tree, 5)
	var chase := tree.root.get_camera_3d()
	t.expect(chase.global_position.z < 3.5 and chase.global_position.distance_to(car.global_position) > 1.0, "chase remains outside obstructing wall and own collider")
	wall.queue_free()
	await tree.process_frame
	await _ticks(tree, 5)
	t.expect(tree.root.get_camera_3d().global_position.distance_to(car.global_position) > 5, "unblocked chase arm recovers without own-body collision")

	# Ray-test the actual McLaren visual model, not its simplified car collider.
	rig.call("set_mode", 2)
	for node in _walk(car.get_node("Visual")):
		if not node is MeshInstance3D:
			continue
		var body := StaticBody3D.new()
		body.collision_layer = 8
		body.collision_mask = 0
		var visual_shape := CollisionShape3D.new()
		visual_shape.shape = node.mesh.create_trimesh_shape()
		body.add_child(visual_shape)
		fixture.add_child(body)
		body.global_transform = node.global_transform
	await _ticks(tree, 3)
	var cockpit := tree.root.get_camera_3d()
	var query := PhysicsRayQueryParameters3D.create(cockpit.global_position, cockpit.global_position - cockpit.global_basis.z * 3, 8)
	var hit := cockpit.get_world_3d().direct_space_state.intersect_ray(query)
	t.expect(hit.is_empty(), "cockpit centre view is not occluded by its actual visual body")
	var lower_direction := (-cockpit.global_basis.z - Vector3.UP * 0.2).normalized()
	query.to = cockpit.global_position + lower_direction * 3.0
	hit = cockpit.get_world_3d().direct_space_state.intersect_ray(query)
	t.expect(hit.is_empty(), "cockpit lower-middle road view is not filled by its own body")
	fixture.queue_free()
	await tree.process_frame

	var hud_scene := load("res://scenes/hud.tscn") as PackedScene
	var hud := hud_scene.instantiate() as Control
	tree.root.add_child(hud)
	hud.call("set_status", 123.4, "Из машины")
	t.expect(hud.get_node("SpeedLabel").text == "123 км/ч", "HUD displays speed in kilometres per hour")
	t.expect(hud.get_node("ModeLabel").text == "Из машины", "HUD displays active camera")
	t.expect("Tab" in hud.get_node("ControlsLabel").text and "R" in hud.get_node("ControlsLabel").text, "HUD shows switching and reset controls")
	var attribution := hud.get_node("Attribution") as RichTextLabel
	t.expect("OpenStreetMap" in attribution.text and "ODbL" in attribution.text, "HUD retains mandatory OSM/ODbL attribution")
	t.expect("openstreetmap.org/copyright" in attribution.text, "HUD attribution links to the required source page")
	t.expect("dark_igorek" in attribution.text and "CC BY 4.0" in attribution.text, "HUD carries McLaren CC BY attribution")
	t.expect("sketchfab.com/3d-models/mclaren-mp45-formula-1" in attribution.text, "HUD attribution links to the McLaren source page")
	t.expect(attribution.meta_clicked.get_connections().size() > 0, "HUD attribution link remains wired")
	hud.queue_free()
	await tree.process_frame
	var main_scene := load("res://scenes/main.tscn") as PackedScene
	var main := main_scene.instantiate() as Node3D
	tree.root.add_child(main)
	await _ticks(tree, 3)
	t.expect(main.get_node_or_null("CameraRig") != null and tree.root.get_camera_3d() != null, "actual main scene binds an active camera")
	t.expect(main.get_node_or_null("HudLayer/Hud") != null, "actual main scene contains HUD")
	var environment: Environment = main.get_node("WorldEnvironment").environment
	var sky_material := environment.sky.sky_material as ProceduralSkyMaterial
	t.expect(sky_material != null, "daylight uses ProceduralSkyMaterial")
	t.expect(sky_material.sun_angle_max >= 6.0 and sky_material.sun_angle_max <= 9.0,
		"sun disc has a readable angular size")
	t.expect(sky_material.sun_curve >= 0.05 and sky_material.sun_curve <= 0.12,
		"sun disc has a soft edge")
	t.expect(environment.fog_sky_affect <= 0.05, "distance fog does not erase the sky sun")
	t.expect(environment.glow_enabled, "sun halo glow is enabled")
	t.expect(environment.glow_bloom >= 0.03 and environment.glow_bloom <= 0.20,
		"sun glow stays moderate")
	var sun := main.get_node("Daylight") as DirectionalLight3D
	t.expect(sun.light_color.r > sun.light_color.g and sun.light_color.g >= sun.light_color.b,
		"sunlight is warm")
	t.expect(sun.light_energy >= 1.7 and sun.light_energy <= 2.2,
		"sunlight is bright but not blown out")
	t.expect(sun.light_specular <= 0.6, "sunlight specular is controlled")
	var sun_direction := sun.global_basis.z.normalized()
	var car_forward: Vector3 = -main.get_node("TestVehicle").global_basis.z
	car_forward.y = 0.0
	car_forward = car_forward.normalized()
	t.expect(sun_direction.y > 0.2, "sun is above the horizon")
	t.expect(Vector2(sun_direction.x, sun_direction.z).dot(Vector2(car_forward.x, car_forward.z)) > 0.2,
		"sun is ahead of the start straight, not behind the chase camera")
	t.expect(environment.background_mode == Environment.BG_SKY, "sky background is actually rendered")
	t.expect(sun.visible, "sun light is visible to the sky renderer")
	t.expect(environment.glow_intensity >= 0.2 and environment.glow_intensity <= 0.7,
		"sun halo intensity is moderate")
	t.expect(environment.glow_hdr_threshold >= 1.2 and environment.glow_hdr_threshold <= 2.2,
		"sun halo threshold is tuned")
	var active_camera := tree.root.get_camera_3d()
	t.expect(active_camera != null and active_camera.is_position_in_frustum(active_camera.global_position + sun_direction * 1000.0),
		"sun disc is inside the default chase camera frustum")
	main.queue_free()
	await tree.process_frame

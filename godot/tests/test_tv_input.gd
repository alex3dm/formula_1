extends RefCounted

const Events = preload("res://tests/fixtures/tv_events.gd")

func test_tv_axes_release_and_opposites(tree: SceneTree, t: RefCounted, router: Node) -> void:
	router.clear_held()
	Events.send(Events.key(KEY_UP,true))
	Events.send(Events.key(KEY_LEFT,true))
	t.expect(router.driving_axes() == Vector2(1,-1),"TV logical-only gas + left")
	for tick in range(125):
		await tree.physics_frame
	t.expect(router.driving_axes() == Vector2(1,-1),"normal hold has no input timeout")
	Events.send(Events.key(KEY_RIGHT,true))
	Events.send(Events.key(KEY_DOWN,true))
	t.expect(router.driving_axes() == Vector2.ZERO,"opposite directions neutralize both axes")
	Events.send(Events.key(KEY_RIGHT,false))
	Events.send(Events.key(KEY_DOWN,false))
	t.expect(router.driving_axes() == Vector2(1,-1),"opposing release restores remaining held directions")
	Events.send(Events.key(KEY_UP,false))
	Events.send(Events.key(KEY_LEFT,false))
	t.expect(router.driving_axes() == Vector2.ZERO,"release clears gas and steering")
	Events.send(Events.joy(JOY_BUTTON_DPAD_UP,true,2))
	Events.send(Events.joy(JOY_BUTTON_DPAD_RIGHT,true,2))
	t.expect(router.driving_axes() == Vector2(1,1),"joypad D-pad representation")
	Events.send(Events.key(KEY_UP,true))
	Events.send(Events.joy(JOY_BUTTON_DPAD_UP,false,2))
	t.expect(router.driving_axes().x == 1,"one source release does not cancel another source")
	Events.send(Events.key(KEY_UP,false))
	Events.send(Events.joy(JOY_BUTTON_DPAD_RIGHT,false,2))
	t.expect(router.driving_axes() == Vector2.ZERO,"all sources released")

func test_fresh_edge_and_context_boundary(tree: SceneTree, t: RefCounted, router: Node) -> void:
	Events.send(Events.key(KEY_UP,true))
	Events.send(Events.key(KEY_LEFT,true))
	router.set_driving_enabled(false)
	t.expect(router.driving_axes() == Vector2.ZERO,"menu driving gate")
	router.set_driving_enabled(true)
	Events.send(Events.key(KEY_UP,true,true))
	Events.send(Events.key(KEY_LEFT,true,true))
	t.expect(router.driving_axes() == Vector2.ZERO,"old repeats cannot revive controls after menu")
	Events.send(Events.key(KEY_UP,false))
	Events.send(Events.key(KEY_UP,true))
	t.expect(router.driving_axes() == Vector2(1,0),"fresh gas does not revive stale steering")
	router.clear_held()
	# A new non-echo press after Home must work even if its old release was lost.
	Events.send(Events.key(KEY_UP,true))
	t.expect(router.driving_axes().x == 1,"fresh non-echo press after missing release")
	Events.send(Events.key(KEY_UP,false))
	var event := Events.key(KEY_ESCAPE,true)
	Events.send(event)
	t.expect(router.accept_once(event,&"race_back"),"new command edge accepted")
	t.expect(not router.accept_once(event,&"race_back"),"same dispatch accepted only once")
	event = Events.key(KEY_ESCAPE,true,true)
	Events.send(event)
	t.expect(not router.accept_once(event,&"race_back"),"command echo ignored")
	Events.send(Events.key(KEY_ESCAPE,false))
	event = Events.key(KEY_ESCAPE,true)
	Events.send(event)
	t.expect(router.accept_once(event,&"race_back"),"second real command works")
	Events.send(Events.key(KEY_ESCAPE,false))
	var button := Button.new()
	button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	tree.root.add_child(button)
	button.grab_focus()
	var activated := [0]
	button.pressed.connect(func() -> void: activated[0] += 1)
	await tree.process_frame
	Events.send(Events.key(KEY_ENTER,true))
	for repeat in range(5):
		Events.send(Events.key(KEY_ENTER,true,true))
	Events.send(Events.key(KEY_ENTER,false))
	t.expect(activated[0] == 1,"UI OK echoes cannot repeatedly activate a control")
	button.queue_free()
	await tree.process_frame

func test_desktop_and_direct_world_controls(tree: SceneTree, t: RefCounted, router: Node) -> void:
	router.clear_held()
	var world := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(world)
	await tree.physics_frame
	var car: Node = world.get_node("TestVehicle")
	var event := Events.key(KEY_W,true,true,true)
	event.echo = false
	event.keycode = KEY_Q
	Events.send(event)
	for tick in range(30):
		await tree.physics_frame
	t.expect(car.get_speed_kph() > 5,"direct world keeps physical W despite logical Q")
	event = event.duplicate()
	event.pressed = false
	Events.send(event)
	Input.action_press("vehicle_brake_reverse")
	t.expect(router.driving_axes().x == -1,"programmatic semantic action remains supported")
	Input.action_release("vehicle_brake_reverse")
	var rig: Node = world.get_node("CameraRig")
	var changes := [0]
	rig.mode_changed.connect(func(_mode: int,_label: String) -> void: changes[0] += 1)
	Events.send(Events.key(KEY_ENTER,true))
	for repeat in range(5):
		Events.send(Events.key(KEY_ENTER,true,true))
	Events.send(Events.key(KEY_ENTER,false))
	t.expect(changes[0] == 1,"remote OK cycles camera once")
	await Events.tap_joy(tree,JOY_BUTTON_A)
	t.expect(changes[0] == 2,"joy OK cycles next camera")
	router.set_driving_enabled(false)
	await Events.tap_key(tree,KEY_ENTER)
	t.expect(changes[0] == 2,"menu gate also suppresses racing camera commands")
	router.set_driving_enabled(true)
	Events.send(Events.key(KEY_TAB,true,false,true))
	Events.send(Events.key(KEY_TAB,false,false,true))
	t.expect(changes[0] == 3,"desktop Tab still cycles")
	for code in [KEY_1,KEY_2,KEY_3]:
		Events.send(Events.key(code,true,false,true))
		Events.send(Events.key(code,false,false,true))
	t.expect(changes[0] == 6,"desktop direct camera keys remain")
	world.queue_free()
	await tree.process_frame

func run(tree: SceneTree, t: RefCounted) -> void:
	var router := tree.root.get_node_or_null("RaceInputRouter")
	t.expect(router != null,"central input is installed before any vehicle exists")
	if router == null:
		return
	var saved := Events.save_bindings()
	var enabled: bool = router.is_driving_enabled()
	router.install_actions(true)
	router.set_driving_enabled(true)
	await test_tv_axes_release_and_opposites(tree,t,router)
	await test_fresh_edge_and_context_boundary(tree,t,router)
	await test_desktop_and_direct_world_controls(tree,t,router)
	router.set_driving_enabled(enabled)
	router.install_actions(false)
	Events.restore_bindings(saved)

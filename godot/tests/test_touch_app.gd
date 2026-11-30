extends RefCounted

const Store = preload("res://scripts/race_store.gd")
const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
const AppTests = preload("res://tests/test_race_app.gd")
const MenuTests = preload("res://tests/test_touch_menu.gd")
const Events = preload("res://tests/fixtures/touch_events.gd")
const Keys = preload("res://tests/fixtures/tv_events.gd")

func _frames(tree: SceneTree, count: int = 3) -> void:
	for frame in range(count):
		await tree.process_frame

func _fixture(tree: SceneTree, real: bool = true, touch: bool = true, tv: bool = false, native_back: bool = true) -> Dictionary:
	var io := MemoryIO.new()
	io.files["touch-app.json"] = JSON.stringify(Fixtures.document_with_history())
	var store := Store.new("touch-app.json",io)
	var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	app.configure(store,Callable() if real else func() -> Node: return AppTests.StubRuntime.new())
	app.configure_platform(tv,(touch and native_back) or tv,touch)
	tree.root.add_child(app)
	await _frames(tree)
	app.continue_to_profiles()
	await _frames(tree)
	return {"app":app,"menu":app.get_node("Menu"),"store":store,"io":io}

func _cleanup(tree: SceneTree, app: Node) -> void:
	for index: int in Events._positions.keys():
		Events.send(Events.touch(index,Events._positions[index],false,true))
	app.free()
	await _frames(tree)

func _running(tree: SceneTree, app: Node, t: RefCounted) -> void:
	for tick in range(300):
		await tree.physics_frame
		if app.get_runtime().snapshot().phase == "running":
			break
	t.expect(app.get_runtime().snapshot().phase == "running","real mobile 75m rolling start crosses line")

func _press_menu(tree: SceneTree, menu: Control, path: String, t: RefCounted) -> void:
	var reached: bool = await MenuTests.new()._reveal(tree,menu,path)
	t.expect(reached,"touch app reaches "+path)
	if reached:
		await Events.tap(tree,menu.get_control(path).get_global_rect().get_center())

func _hold(controls: Control) -> Dictionary:
	var zones: Dictionary = controls.get_zones()
	var gas: Vector2 = zones[&"accelerate"].get_center()
	var stick: Rect2 = zones[&"steer"]
	var turn := stick.get_center()+Vector2(45.92*stick.size.y/140,0)
	Events.send(Events.touch(0,gas,true))
	Events.send(Events.touch(1,stick.get_center(),true))
	Events.send(Events.drag(1,turn))
	return {"gas":gas,"turn":turn}

func test_touch_roll_in_running_and_camera_once(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var app: Node = fixture.app
	var controls: Control = app.get_touch_controls()
	t.expect(not controls.visible and RaceInputRouter.driving_axes() == Vector2.ZERO,"profiles cannot drive")
	t.expect(app.start_race().ok,"mobile real runtime starts")
	var runtime: Node = app.get_runtime()
	var car: CharacterBody3D = runtime.get_vehicle()
	t.expect(controls.visible and runtime.snapshot().phase == "roll_in","roll-in exposes command buttons")
	var held := _hold(controls)
	t.expect(RaceInputRouter.driving_axes() == Vector2.ZERO,"held roll-in touch cannot override autopilot")
	var rig: Node = runtime.get_node("World/CameraRig")
	var changed := [0]
	rig.mode_changed.connect(func(_mode: int, _label: String) -> void: changed[0] += 1)
	var camera: Vector2 = controls.get_zones()[&"camera"].get_center()
	Events.send(Events.touch(2,camera,true))
	await _frames(tree)
	t.expect(changed[0] == 0,"camera waits for completed tap")
	Events.send(Events.touch(2,camera,false))
	await _frames(tree)
	t.expect(changed[0] == 1,"third finger camera with mouse emulation cycles exactly once")
	await _running(tree,app,t)
	Events.send(Events.drag(0,held.gas))
	Events.send(Events.drag(1,held.turn))
	t.expect(RaceInputRouter.driving_axes() == Vector2.ZERO,"start line requires fresh down, not old drag")
	Events.send(Events.touch(0,held.gas,false))
	Events.send(Events.touch(1,held.turn,false))
	_hold(controls)
	t.expect(RaceInputRouter.driving_axes().is_equal_approx(Vector2(1,0.5)),"running gas and fractional steering reach common router")
	var position := car.global_position
	var forward := -car.global_basis.z
	for tick in range(12):
		await tree.physics_frame
	t.expect(car.global_position.distance_to(position) > 1,"touch causes real body movement")
	t.expect((-car.global_basis.z).distance_to(forward) > 0.005,"fractional steering changes real heading")
	t.expect(RaceInputRouter.driving_axes().is_equal_approx(Vector2(1,0.5)),"unchanged snapshots preserve held axes")
	var hud: Control = runtime.get_node("World/HudLayer/Hud")
	var rect: Rect2 = hud.get_node("SpeedLabel").get_rect()
	hud.set_touch_mode(true)
	hud.set_touch_mode(true)
	t.expect(hud.get_node("SpeedLabel").get_rect().is_equal_approx(rect),"repeated touch presentation preserves geometry")
	t.expect(hud.get_node("ControlsLabel").text.contains("Стик") and not hud.get_node("ControlsLabel").text.contains("Esc"),"mobile HUD has touch hints")
	t.expect(hud.get_node("Attribution").text.contains("dark_igorek"),"mobile keeps visible attribution")
	await _cleanup(tree,app)

func test_touch_pause_click_through_and_background(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var app: Node = fixture.app
	app.start_race()
	await _running(tree,app,t)
	var runtime: Node = app.get_runtime()
	var car: CharacterBody3D = runtime.get_vehicle()
	var controls: Control = app.get_touch_controls()
	var held := _hold(controls)
	await Events.tap(tree,controls.get_zones()[&"pause"].get_center(),2)
	t.expect(app.get_state().screen == "pause" and tree.paused and not controls.visible,"third-finger pause cannot click through to Resume")
	t.expect(RaceInputRouter.driving_axes() == Vector2.ZERO,"pause clears every touch axis")
	app.set_paused(false)
	Events.send(Events.drag(0,held.gas))
	Events.send(Events.drag(1,held.turn))
	t.expect(RaceInputRouter.driving_axes() == Vector2.ZERO,"resume does not revive held contacts")
	Events.send(Events.touch(0,held.gas,false))
	Events.send(Events.touch(1,held.turn,false))
	_hold(controls)
	t.expect(RaceInputRouter.driving_axes().x == 1,"same indices work after fresh down")
	app.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var frozen_position := car.global_position
	var frozen_ms: int = runtime.snapshot().elapsed_lap_ms
	for tick in range(90):
		await tree.physics_frame
	t.expect(app.get_state().screen == "pause" and car.global_position.is_equal_approx(frozen_position),"background freezes real motion")
	t.expect(runtime.snapshot().elapsed_lap_ms == frozen_ms and RaceInputRouter.driving_axes() == Vector2.ZERO,"background time and controls excluded")
	app.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	app.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	t.expect(app.get_state().screen == "pause","foreground requires explicit resume")
	await _press_menu(tree,fixture.menu,"PausePage/ResumeButton",t)
	t.expect(app.get_state().screen == "race" and RaceInputRouter.driving_axes() == Vector2.ZERO,"touch resume is neutral")
	Events.send(Events.touch(0,held.gas,false))
	Events.send(Events.touch(1,held.turn,false))
	_hold(controls)
	var metrics: Dictionary = controls.get("_metrics").duplicate(true)
	metrics.safe_rect = (metrics.safe_rect as Rect2).grow(-24)
	controls.set_layout_metrics(metrics)
	Events.send(Events.drag(0,held.gas))
	t.expect(RaceInputRouter.driving_axes() == Vector2.ZERO,"safe-area reflow cannot retain or revive gas")
	t.expect(runtime.snapshot().driver_id == "ivan","layout keeps session owner")
	await _cleanup(tree,app)

func _pair(tree: SceneTree, app: Node, key_first: bool) -> void:
	if key_first:
		Keys.send(Keys.key(KEY_ESCAPE,true))
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	if not key_first:
		Keys.send(Keys.key(KEY_ESCAPE,true))
	await _frames(tree)

func _release(tree: SceneTree) -> void:
	Keys.send(Keys.key(KEY_ESCAPE,false))
	await _frames(tree)

func test_mobile_back_ime_confirmation_priority(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree,false)
	var app: Node = fixture.app
	var menu: Control = fixture.menu
	var field: LineEdit = menu.get_control("ProfilePage/NameInput")
	field.text = "Ёж7"
	field.grab_focus()
	await _pair(tree,app,false)
	t.expect(app.get_state().screen == "profiles" and not field.has_focus() and field.text == "Ёж7","one native/key Back only closes zero-height IME")
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	Keys.send(Keys.key(KEY_ESCAPE,true,true))
	await _frames(tree)
	t.expect(app.get_state().confirm_action.is_empty(),"IME Back echo cannot open root exit")
	await _release(tree)
	await _pair(tree,app,true)
	t.expect(app.get_state().screen == "tracks" and app.get_state().confirm_action.is_empty(),"next Back pair returns mobile profiles to tracks only")
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	Keys.send(Keys.key(KEY_ESCAPE,true,true))
	await _frames(tree)
	t.expect(app.get_state().screen == "tracks","profile Back echo cannot also quit from tracks")
	await _release(tree)
	await _pair(tree,app,false)
	var dialog: ConfirmationDialog = menu.get_node("ConfirmDialog")
	t.expect(app.get_state().screen == "confirm" and dialog.get_cancel_button().has_focus(),"next Back safely confirms mobile root exit")
	await _release(tree)
	await _pair(tree,app,false)
	t.expect(app.get_state().screen == "tracks" and app.get_state().confirm_action.is_empty(),"Back cancels confirmation only once")
	await _release(tree)
	app.continue_to_profiles()
	await _frames(tree)
	await _press_menu(tree,menu,"ProfilePage/HistoryButton",t)
	t.expect(app.get_state().screen == "history","touch opens original history")
	await _pair(tree,app,true)
	t.expect(app.get_state().screen == "profiles" and app.get_state().confirm_action.is_empty(),"key/native pair closes history without opening root exit")
	await _release(tree)
	menu.show_credits()
	await _pair(tree,app,false)
	t.expect(menu.get_node("ProfilePage").visible and app.get_state().screen == "profiles","Back closes offline credits first")
	await _release(tree)
	await _cleanup(tree,app)

func test_hidden_ime_cache_cannot_block_back_or_touch_pause(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree,false)
	var app: Node = fixture.app
	var menu: Control = fixture.menu
	var layout: Script = load("res://scripts/race_touch_layout.gd")
	var box: Array[Dictionary] = [layout.make_metrics(menu.get_viewport_rect(),Rect2(),240)]
	menu.set("_touch_metrics_provider",func() -> Dictionary: return box[0])
	menu.refresh_touch_layout(true)
	var field: LineEdit = menu.get_control("ProfilePage/NameInput")
	field.text = "Ёж7"
	field.grab_focus()
	t.expect(app.start_race().ok,"selected profile starts with positive-height name IME")
	# The OS hides IME after start; hidden menu layout deliberately stays cached.
	box[0] = layout.make_metrics(menu.get_viewport_rect(),Rect2(),0)
	t.expect(float(menu.get("_touch_metrics").keyboard_height) > 0,"fixture retains the old hidden layout height")
	await _pair(tree,app,false)
	t.expect(app.get_state().screen == "pause","real Back pauses despite stale hidden IME layout")
	await _release(tree)
	app.set_paused(false)
	await Events.tap(tree,app.get_touch_controls().get_zones()[&"pause"].get_center(),2)
	t.expect(app.get_state().screen == "pause","touch pause also ignores stale hidden IME layout")
	await _cleanup(tree,app)

func test_touch_rescue_and_result_retry_preserve_owner(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var app: Node = fixture.app
	app.start_race()
	app.set_paused(true)
	t.expect(fixture.menu.get_control("PausePage/RescueButton").disabled and not app.rescue_from_pause().ok,"roll-in cannot rescue")
	app.set_paused(false)
	await _running(tree,app,t)
	var runtime: Node = app.get_runtime()
	var car: CharacterBody3D = runtime.get_vehicle()
	var before: Dictionary = runtime.snapshot()
	var rescues: int = car.get_rescue_count()
	app.set_paused(true)
	app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	await _press_menu(tree,fixture.menu,"PausePage/RescueButton",t)
	var after: Dictionary = runtime.snapshot()
	t.expect(app.get_state().screen == "race" and car.get_rescue_count() == rescues+1,"touch pause performs real rescue once")
	t.expect(after.driver_id == before.driver_id and after.lap_number == before.lap_number and after.lap_times_ms == before.lap_times_ms and after.elapsed_lap_ms >= before.elapsed_lap_ms,"real rescue preserves progress and timer")
	await _cleanup(tree,app)
	# Only the finish is replayed for failure orchestration; motion above is real.
	fixture = await _fixture(tree,false)
	app = fixture.app
	app.start_race()
	fixture.io.fail_next_rename_to("touch-app.json")
	var times: Array[int] = [134832,132516,131764]
	app.get_runtime().finish_for_test(times)
	var pending: String = app.get_state().pending_run_id
	t.expect(app.get_state().save_status == "failed" and not pending.is_empty(),"mobile failed write retains pending run")
	t.expect(not app.get_touch_controls().visible and RaceInputRouter.driving_axes() == Vector2.ZERO,"results stop touch driving")
	t.expect(not app.select_profile("marina").ok,"unsaved run cannot change owner")
	app.handle_back()
	t.expect(app.get_state().screen == "confirm","unsaved result leave is guarded")
	app.handle_back()
	t.expect(app.get_state().screen == "results" and app.get_state().pending_run_id == pending,"cancel keeps identical pending run")
	await _press_menu(tree,fixture.menu,"ResultPage/RetrySaveButton",t)
	t.expect(app.get_state().save_status == "saved" and fixture.store.history("ivan").size() == 3 and fixture.store.history("marina").size() == 1,"touch retry saves once for original owner")
	t.expect(app.save_pending_result().ok and fixture.store.history("ivan").size() == 3,"repeat retry is idempotent")
	await _cleanup(tree,app)

func test_non_touch_modes_have_no_overlay(tree: SceneTree, t: RefCounted) -> void:
	var mouse := Input.emulate_mouse_from_touch
	var touch := Input.emulate_touch_from_mouse
	var aspect := tree.root.content_scale_aspect
	for tv in [false,true]:
		var fixture := await _fixture(tree,false,false,tv)
		t.expect(fixture.app.get_touch_controls() == null,"desktop/TV never instantiates touch overlay")
		fixture.app.start_race()
		if not tv:
			fixture.app.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
			t.expect(fixture.app.get_state().screen == "race","desktop Alt-Tab behavior remains unchanged")
		await _cleanup(tree,fixture.app)
	var fixture := await _fixture(tree,false,true,true)
	t.expect(fixture.app.get_touch_controls() == null,"injected TV wins over touch")
	await _cleanup(tree,fixture.app)
	fixture = await _fixture(tree,false,true,false,false)
	t.expect(Input.emulate_touch_from_mouse and Input.emulate_mouse_from_touch and tree.root.content_scale_aspect == Window.CONTENT_SCALE_ASPECT_EXPAND,"desktop touch seam enables mouse preview and expanded aspect")
	fixture.app.start_race()
	fixture.app.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	t.expect(fixture.app.get_state().screen == "pause","touch preview suspends even without native Android Back")
	await _cleanup(tree,fixture.app)
	t.expect(Input.emulate_touch_from_mouse == touch and Input.emulate_mouse_from_touch == mouse and tree.root.content_scale_aspect == aspect,"touch exit restores host input and aspect")

func test_touch_compatibility_environment_preserves_scene(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	fixture.app.start_race()
	var world: Node3D = fixture.app.get_runtime().get_node("World")
	var environment: Environment = world.get_node("WorldEnvironment").environment
	t.expect(environment.tonemap_mode == Environment.TONE_MAPPER_LINEAR and not environment.glow_enabled and not environment.fog_enabled,"injected touch world uses actual Compatibility profile")
	var sun: Transform3D = world.get_node("Daylight").transform
	var car: Transform3D = world.get_node("TestVehicle").transform
	var collisions: int = world.find_children("*","CollisionShape3D",true,false).size()
	fixture.app.call("_configure_runtime_presentation")
	t.expect(world.get_node("Daylight").transform == sun and world.get_node("TestVehicle").transform == car and world.find_children("*","CollisionShape3D",true,false).size() == collisions,"presentation cannot change sun, body or collisions")
	world.apply_environment_profile(environment,false)
	t.expect(environment.tonemap_mode == Environment.TONE_MAPPER_FILMIC and environment.glow_enabled and environment.fog_enabled and is_equal_approx(environment.glow_intensity,0.35) and is_equal_approx(environment.fog_density,0.00045),"desktop environment values remain available")
	await _cleanup(tree,fixture.app)

func run(tree: SceneTree, t: RefCounted) -> void:
	var probe := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	var available := probe.has_method("get_touch_controls")
	t.expect(available,"application exposes touch integration")
	probe.free()
	if not available:
		return
	var bindings := Keys.save_bindings()
	var enabled := RaceInputRouter.is_driving_enabled()
	await test_touch_roll_in_running_and_camera_once(tree,t)
	await test_touch_pause_click_through_and_background(tree,t)
	await test_mobile_back_ime_confirmation_priority(tree,t)
	await test_hidden_ime_cache_cannot_block_back_or_touch_pause(tree,t)
	await test_touch_rescue_and_result_retry_preserve_owner(tree,t)
	await test_non_touch_modes_have_no_overlay(tree,t)
	await test_touch_compatibility_environment_preserves_scene(tree,t)
	RaceInputRouter.install_actions(false)
	RaceInputRouter.set_driving_enabled(enabled)
	Keys.restore_bindings(bindings)

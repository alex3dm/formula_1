extends RefCounted

const Store = preload("res://scripts/race_store.gd")
const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
const AppTests = preload("res://tests/test_race_app.gd")
const Events = preload("res://tests/fixtures/tv_events.gd")

func _frames(tree: SceneTree) -> void:
	for frame in range(3):
		await tree.process_frame

func _fixture(tree: SceneTree, real: bool = false) -> Dictionary:
	var io := MemoryIO.new()
	io.files["tv-app.json"] = JSON.stringify(Fixtures.document_with_history())
	var store := Store.new("tv-app.json",io)
	var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	app.configure(store,Callable() if real else func() -> Node: return AppTests.StubRuntime.new())
	app.configure_platform(true,true)
	tree.root.add_child(app)
	await _frames(tree)
	app.continue_to_profiles()
	await _frames(tree)
	return {"app":app,"menu":app.get_node("Menu"),"store":store,"io":io}

func _pair(tree: SceneTree, app: Node, key_first: bool = false) -> void:
	if key_first:
		Events.send(Events.key(KEY_ESCAPE,true))
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	if not key_first:
		Events.send(Events.key(KEY_ESCAPE,true))
	await _frames(tree)

func _release(tree: SceneTree) -> void:
	Events.send(Events.key(KEY_ESCAPE,false))
	await _frames(tree)

func test_android_back_pair_echo_and_next_press(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var app: Node = fixture.app
	t.expect(not tree.quit_on_go_back,"Android automatic Back exit disabled")
	t.expect(app.start_race().ok,"TV stub race starts")
	await _pair(tree,app)
	t.expect(app.get_state().screen == "pause","notification + key pauses once")
	for repeat in range(3):
		app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
		Events.send(Events.key(KEY_ESCAPE,true,true))
		await _frames(tree)
		t.expect(app.get_state().screen == "pause","Back repeat cannot resume race")
	await _release(tree)
	await _pair(tree,app,true)
	t.expect(app.get_state().screen == "race","next physical Back works in key-first order")
	await _release(tree)
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await _frames(tree)
	t.expect(app.get_state().screen == "pause","notification-only request coalesces once")
	await Events.tap_joy(tree,JOY_BUTTON_B)
	t.expect(app.get_state().screen == "race","joy Back resumes")
	Events.send(Events.joy(JOY_BUTTON_BACK,true,3))
	t.expect(app.get_state().screen == "pause","second joy Back representation pauses")
	Events.send(Events.joy(JOY_BUTTON_BACK,true,3))
	t.expect(app.get_state().screen == "pause","duplicate held joy press cannot resume")
	Events.send(Events.joy(JOY_BUTTON_BACK,false,3))
	app.free()
	await _frames(tree)

func test_back_top_layer_and_safe_root_exit(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var app: Node = fixture.app
	var menu: Control = fixture.menu
	t.expect(await Events.navigate(tree,menu.get_node("ProfilePage/CreateButton")),"TV reaches new profile")
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	t.expect(menu.get_node("NameKeyboard").visible,"name entry opened")
	await _pair(tree,app)
	t.expect(not menu.get_node("NameKeyboard").visible and app.get_state().screen == "profiles" and app.get_state().confirm_action.is_empty(),"one Back only closes name layer")
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	Events.send(Events.key(KEY_ESCAPE,true,true))
	await _frames(tree)
	t.expect(app.get_state().screen == "profiles","echo cannot open root exit after closing keyboard")
	await _release(tree)
	await _pair(tree,app,true)
	t.expect(app.get_state().screen == "tracks" and app.get_state().confirm_action.is_empty(),"next Back pair returns profiles to circuit picker only")
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	Events.send(Events.key(KEY_ESCAPE,true,true))
	await _frames(tree)
	t.expect(app.get_state().screen == "tracks","profile Back echo cannot also open root exit")
	await _release(tree)
	await Events.tap_key(tree,KEY_ESCAPE)
	await _frames(tree)
	var dialog: ConfirmationDialog = menu.get_node("ConfirmDialog")
	t.expect(app.get_state().screen == "confirm" and app.get_state().confirm_action == "quit" and dialog.get_cancel_button().has_focus(),"root Back requires safe exit confirmation")
	await _pair(tree,app)
	t.expect(app.get_state().screen == "tracks" and app.get_state().confirm_action.is_empty(),"Back in focused confirmation cancels without second root action")
	app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	Events.send(Events.key(KEY_ESCAPE,true,true))
	await _frames(tree)
	t.expect(app.get_state().screen == "tracks","confirmation Back echo cannot reopen or quit")
	await _release(tree)
	app.continue_to_profiles()
	await _frames(tree)
	t.expect(await Events.navigate(tree,menu.get_node("ProfilePage/CreditsButton")),"credits reachable from profiles")
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	await Events.tap_key(tree,KEY_ESCAPE)
	await _frames(tree)
	t.expect(menu.get_node("ProfilePage").visible and app.get_state().confirm_action.is_empty(),"Back closes credits, not application")
	app.start_race()
	fixture.io.fail_next_rename_to("tv-app.json")
	var times: Array[int] = [130000,131000,132000]
	app.get_runtime().finish_for_test(times)
	await _frames(tree)
	var pending: String = app.get_state().pending_run_id
	app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	app.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	t.expect(app.get_state().screen == "results" and app.get_state().pending_run_id == pending,"background preserves failed pending result")
	await Events.tap_key(tree,KEY_ESCAPE)
	await _frames(tree)
	t.expect(app.get_state().screen == "confirm","unsaved result Back is guarded")
	await _pair(tree,app,true)
	t.expect(app.get_state().screen == "results" and app.get_state().pending_run_id == pending,"cancel returns to same unsaved result")
	await _release(tree)
	t.expect(await Events.navigate(tree,menu.get_node("ResultPage/HistoryButton")),"history reachable from failed result")
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	t.expect(app.get_state().screen == "history","history opens before retry")
	await Events.tap_key(tree,KEY_ESCAPE)
	await _frames(tree)
	t.expect(app.get_state().screen == "results" and app.get_state().pending_run_id == pending,"history Back restores originating result")
	t.expect(app.save_pending_result().ok and fixture.store.history("ivan").size() == 3,"original pending result retries once for original owner")
	app.free()
	await _frames(tree)

func _running(tree: SceneTree, app: Node, t: RefCounted) -> void:
	for tick in range(300):
		await tree.physics_frame
		if app.get_runtime().snapshot().phase == "running":
			break
	t.expect(app.get_runtime().snapshot().phase == "running","actual 75m rolling start crosses timing line")

func test_load_error_exit_cancel_restores_retry(tree: SceneTree, t: RefCounted) -> void:
	for cancel_with in ["back","stay"]:
		var io := MemoryIO.new()
		io.files["load-error.json"] = JSON.stringify(Fixtures.document_with_history())
		io.denied_reads["load-error.json"] = true
		var store := Store.new("load-error.json",io)
		var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
		app.configure(store)
		app.configure_platform(true,true)
		tree.root.add_child(app)
		await _frames(tree)
		var menu: Control = app.get_node("Menu")
		var diagnostic: String = menu.get_node("LoadErrorPage/Message").text
		t.expect(app.get_state().screen == "load_error","unreadable save opens recovery screen")
		await Events.tap_key(tree,KEY_ESCAPE)
		await _frames(tree)
		t.expect(app.get_state().screen == "confirm","load error root exit is safely confirmed")
		if cancel_with == "back":
			await _pair(tree,app)
			await _release(tree)
		else:
			t.expect(menu.get_node("ConfirmDialog").get_cancel_button().has_focus(),"Stay remains the safe default")
			await Events.tap_key(tree,KEY_ENTER)
			await _frames(tree)
		t.expect(app.get_state().screen == "load_error" and menu.get_node("LoadErrorPage/RetryButton").is_visible_in_tree(),"cancel exit restores load error Retry via "+cancel_with)
		t.expect(menu.get_node("LoadErrorPage/Message").text == diagnostic,"cancel exit preserves original load diagnostic")
		t.expect(tree.root.gui_get_focus_owner() == menu.get_node("LoadErrorPage/RetryButton"),"cancel exit restores usable Retry focus")
		io.denied_reads.erase("load-error.json")
		if menu.get_node("LoadErrorPage/RetryButton").is_visible_in_tree():
			await Events.tap_key(tree,KEY_ENTER)
			await _frames(tree)
		t.expect(app.get_state().screen == "tracks" and store.snapshot().profiles.size() == 2 and store.snapshot().runs.size() == 3,"remote retry recovers original profiles/history before circuit selection after "+cancel_with)
		app.free()
		await _frames(tree)

func test_background_and_reconnect_clear_controls(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree,true)
	var app: Node = fixture.app
	app.start_race()
	await _running(tree,app,t)
	var runtime: Node = app.get_runtime()
	var car: CharacterBody3D = runtime.get_vehicle()
	Events.send(Events.key(KEY_UP,true))
	Events.send(Events.key(KEY_LEFT,true))
	await tree.physics_frame
	t.expect(RaceInputRouter.driving_axes() == Vector2(1,-1),"real race receives simultaneous remote commands")
	app.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var frozen_position := car.global_position
	var frozen_ms: int = runtime.snapshot().elapsed_lap_ms
	for tick in range(90):
		await tree.physics_frame
	t.expect(tree.paused and app.get_state().screen == "pause","Home suspends active race")
	t.expect(car.global_position.is_equal_approx(frozen_position) and runtime.snapshot().elapsed_lap_ms == frozen_ms,"background physics and lap time are excluded")
	app.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	app.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	t.expect(app.get_state().screen == "pause","foreground requires explicit continue")
	Events.send(Events.key(KEY_UP,true,true))
	Events.send(Events.key(KEY_LEFT,true,true))
	await Events.tap_key(tree,KEY_ESCAPE)
	t.expect(not tree.paused and app.get_state().screen == "race" and RaceInputRouter.driving_axes() == Vector2.ZERO,"resume cannot revive old gas/turn")
	Events.send(Events.key(KEY_UP,true))
	t.expect(RaceInputRouter.driving_axes() == Vector2(1,0),"fresh gas works despite lost old release")
	Events.send(Events.key(KEY_UP,false))
	Input.joy_connection_changed.emit(2,false)
	Input.joy_connection_changed.emit(2,true)
	t.expect(app.get_state().screen == "pause" and RaceInputRouter.driving_axes() == Vector2.ZERO,"disconnect/reconnect pauses without stuck commands")
	var hud: Control = runtime.get_node("World/HudLayer/Hud")
	t.expect(hud.get_node("ControlsLabel").text.contains("OK") and not hud.get_node("ControlsLabel").text.contains("Esc"),"actual TV HUD uses remote hints")
	Events.send(Events.key(KEY_LEFT,false))
	app.free()
	await _frames(tree)

func test_pause_rescue_eligibility_and_progress(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree,true)
	var app: Node = fixture.app
	app.start_race()
	app.set_paused(true)
	await _frames(tree)
	t.expect(fixture.menu.get_node("PausePage/RescueButton").disabled and not app.rescue_from_pause().ok,"roll-in recovery is refused")
	app.set_paused(false)
	await _running(tree,app,t)
	var runtime: Node = app.get_runtime()
	var car: CharacterBody3D = runtime.get_vehicle()
	var before: Dictionary = runtime.snapshot()
	var rescues: int = car.get_rescue_count()
	app.set_paused(true)
	app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	await _frames(tree)
	t.expect(not fixture.menu.get_node("PausePage/RescueButton").disabled,"duplicate suspend preserves running rescue eligibility")
	t.expect(await Events.navigate(tree,fixture.menu.get_node("PausePage/RescueButton")),"remote can select pause recovery")
	await Events.tap_key(tree,KEY_ENTER)
	t.expect(app.get_state().screen == "race" and not tree.paused and car.get_rescue_count() == rescues+1,"pause recovery resumes then calls real rescue once")
	var after: Dictionary = runtime.snapshot()
	t.expect(after.driver_id == before.driver_id and after.lap_number == before.lap_number and after.lap_times_ms == before.lap_times_ms and after.elapsed_lap_ms >= before.elapsed_lap_ms,"recovery keeps original owner/earned laps/current timer")
	t.expect(not app.rescue_from_pause().ok,"recovery action cannot retrigger outside pause")
	app.free()
	await _frames(tree)

func run(tree: SceneTree, t: RefCounted) -> void:
	var probe := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	t.expect(probe.has_method("configure_platform"),"application exposes explicit TV/native Back seam")
	var available := probe.has_method("configure_platform")
	probe.free()
	if not available:
		return
	var saved := Events.save_bindings()
	var enabled := RaceInputRouter.is_driving_enabled()
	var previous_back := tree.quit_on_go_back
	RaceInputRouter.install_actions(true)
	RaceInputRouter.set_driving_enabled(false)
	await test_android_back_pair_echo_and_next_press(tree,t)
	await test_back_top_layer_and_safe_root_exit(tree,t)
	await test_load_error_exit_cancel_restores_retry(tree,t)
	await test_background_and_reconnect_clear_controls(tree,t)
	await test_pause_rescue_eligibility_and_progress(tree,t)
	t.expect(tree.quit_on_go_back == previous_back and not tree.paused,"application cleanup restores host Back/pause configuration")
	RaceInputRouter.install_actions(false)
	RaceInputRouter.set_driving_enabled(enabled)
	Events.restore_bindings(saved)

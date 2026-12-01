extends RefCounted

const Store = preload("res://scripts/race_store.gd")
const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
const AppTests = preload("res://tests/test_race_app.gd")
const Keys = preload("res://tests/fixtures/tv_events.gd")
const MONZA_LAPS: Array[int] = [101000,100000,99000]
const SOCHI_LAPS: Array[int] = [141000,140000,139000]

class HudRecorder extends Node:
	var states: Array[Dictionary] = []
	func set_tv_mode(_enabled: bool) -> void:
		pass
	func set_touch_mode(_enabled: bool) -> void:
		pass
	func set_race_state(state: Dictionary, _driver: String, _record: Variant) -> void:
		states.append(state.duplicate(true))

class BoundaryRuntime extends AppTests.StubRuntime:
	var configure_failure := false
	var start_failure := false
	var finish_on_cancel := false
	var journal: Array[Dictionary] = []
	func _init() -> void:
		var world := Node.new()
		world.name = "World"
		var layer := Node.new()
		layer.name = "HudLayer"
		var hud := HudRecorder.new()
		hud.name = "Hud"
		layer.add_child(hud)
		world.add_child(layer)
		add_child(world)
	func configure_track(id: String) -> Dictionary:
		journal.append({"event":"configure","inside":is_inside_tree(),"track":id})
		if configure_failure:
			return {"ok":false,"error":"test_configure_refused"}
		return super.configure_track(id)
	func _ready() -> void:
		journal.append({"event":"ready","track":track_id})
	func start(id: String) -> Dictionary:
		if start_failure:
			return {"ok":false,"error":"test_start_refused"}
		return super.start(id)
	func cancel() -> void:
		journal.append({"event":"cancel","inside":is_inside_tree()})
		if finish_on_cancel:
			var times: Array[int] = [90000,91000,92000]
			finish_for_test(times)
			state_changed.emit(snapshot())
		super.cancel()

func _frames(tree: SceneTree) -> void:
	for frame in range(3):
		await tree.process_frame

func _fixture(tree: SceneTree, factory: Callable = Callable(), mode: String = "desktop") -> Dictionary:
	var io := MemoryIO.new()
	io.files["track-app.json"] = JSON.stringify(Fixtures.document_with_history())
	var store := Store.new("track-app.json",io)
	var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	app.configure(store,factory if factory.is_valid() else func() -> Node: return BoundaryRuntime.new())
	app.configure_platform(mode == "tv",mode != "desktop",mode == "touch")
	tree.root.add_child(app)
	await _frames(tree)
	return {"app":app,"menu":app.get_node("Menu"),"store":store,"io":io}

func test_track_profile_race_results_navigation(tree: SceneTree, t: RefCounted) -> void:
	var previous: Array[WeakRef] = []
	var lifecycle: Array[Dictionary] = []
	var fixture := await _fixture(tree,func() -> Node:
		lifecycle.append({"event":"factory","old_alive":not previous.is_empty() and previous[-1].get_ref() != null})
		var runtime := BoundaryRuntime.new()
		runtime.journal = lifecycle
		previous.append(weakref(runtime))
		return runtime)
	var app: Node = fixture.app
	var menu: Control = fixture.menu
	var store: RefCounted = fixture.store
	var before: Dictionary = fixture.io.files.duplicate(true)
	t.expect(app.get_state().selected_track_id == "sochi-2021" and app.get_state().active_track_id == "","new launch defaults to Sochi without a live world")
	t.expect(not app.select_track("unknown-track").ok and app.get_state().selected_track_id == "sochi-2021","unknown circuit cannot replace trusted selection")
	for row in menu.get_control("TrackPage/TrackList/Rows").get_children():
		if row.get_meta("track_id","") == "monza-2026":
			row.pressed.emit()
	t.expect(app.get_state().screen == "tracks" and app.get_state().selected_track_id == "monza-2026","row signal changes circuit but does not advance")
	t.expect(fixture.io.files == before,"track selection writes no setting or save")
	menu.get_control("TrackPage/NextButton").pressed.emit()
	t.expect(app.get_state().screen == "profiles" and menu.get_control("ProfilePage/TrackLabel").text.contains("Монца"),"Next enters profiles in selected context")
	t.expect(store.snapshot().last_profile_id == "ivan" and menu.get_control("ProfilePage/SelectedInfo").text.contains("—"),"shared driver has no borrowed Sochi record")
	for row in menu.get_control("ProfilePage/DriverList/Rows").get_children():
		if row.get_meta("driver_id","") == "ivan":
			t.expect(row.text.contains("Заездов: 0"),"Monza run count excludes Sochi history")
	t.expect(not app.select_track("sochi-2021").ok and not app.continue_to_profiles().ok,"track mutation/navigation APIs are tracks-only")
	t.expect(app.start_race().ok and app.get_state().active_track_id == "monza-2026","selected circuit is fixed at race start")
	t.expect(lifecycle[1] == {"event":"configure","inside":false,"track":"monza-2026"} and lifecycle[2].track == "monza-2026","runtime receives selected circuit before entering tree")
	t.expect(app.get_runtime().snapshot().track_id == "monza-2026","configured runtime agrees with active circuit")
	t.expect(not app.select_profile("marina").ok and not app.select_track("sochi-2021").ok,"active owner and track cannot be changed")
	app.get_runtime().finish_for_test(MONZA_LAPS)
	t.expect(app.get_state().screen == "results" and store.history("ivan","monza-2026").size() == 1 and store.history("ivan","sochi-2021").size() == 2,"finish writes only the selected track")
	t.expect(menu.get_control("ResultPage/TrackLabel").text.contains("Монца"),"result names the actual circuit")
	menu.get_control("ResultPage/HistoryButton").pressed.emit()
	t.expect(app.get_state().screen == "history" and menu.get_control("HistoryPage/TrackLabel").text.contains("Монца"),"result history retains circuit context")
	menu.get_control("HistoryPage/BackButton").pressed.emit()
	t.expect(app.get_state().screen == "results","history returns to original result")
	app.request_leave("restart")
	t.expect(app.get_state().screen == "race" and app.get_state().active_track_id == "monza-2026" and app.get_runtime().driver_id == "ivan","repeat keeps original driver and circuit")
	t.expect(previous[0].get_ref() == null,"repeat releases previous runtime immediately")
	app.request_leave("profiles")
	app.confirm_leave(true)
	t.expect(app.get_state().screen == "profiles" and app.get_state().selected_track_id == "monza-2026","driver picker preserves circuit")
	app.select_profile("marina")
	app.start_race()
	var running: WeakRef = weakref(app.get_runtime())
	app.request_leave("tracks")
	t.expect(app.get_state().screen == "confirm" and app.get_state().confirm_action == "tracks","switching an active race needs confirmation")
	app.confirm_leave(false)
	t.expect(app.get_state().screen == "pause" and app.get_runtime() == running.get_ref() and app.get_state().active_track_id == "monza-2026","decline keeps same paused attempt")
	app.request_leave("tracks")
	app.confirm_leave(true)
	t.expect(app.get_state().screen == "tracks" and running.get_ref() == null and not tree.paused and app.get_state().active_track_id == "","confirmed leave releases world and active context")
	t.expect(store.snapshot().last_profile_id == "marina" and store.snapshot().runs.size() == 4,"track picker keeps selected driver and acknowledged results")
	app.select_track("sochi-2021")
	app.continue_to_profiles()
	app.start_race()
	app.get_runtime().finish_for_test(SOCHI_LAPS)
	t.expect(store.history("marina","sochi-2021").size() == 2 and store.history("marina","monza-2026").is_empty(),"switch back saves under the same shared driver")
	for event in lifecycle:
		if event.event == "factory":
			t.expect(not event.old_alive,"no second heavy runtime is created while previous one is alive")
	app.free()
	var reopened := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	reopened.configure(store)
	reopened.configure_platform(false,false)
	tree.root.add_child(reopened)
	await _frames(tree)
	t.expect(reopened.get_state().screen == "tracks" and reopened.get_state().selected_track_id == "sochi-2021" and store.snapshot().last_profile_id == "marina","new launch resets circuit, not driver or results")
	reopened.free()
	await _frames(tree)

func test_late_finish_keeps_original_track_and_is_ignored_after_leave(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var app: Node = fixture.app
	app.select_track("monza-2026")
	app.continue_to_profiles()
	app.start_race()
	var runtime: Node = app.get_runtime()
	var old_finish: Callable = runtime.finished.get_connections()[0].callable
	var old_state: Callable = runtime.state_changed.get_connections()[0].callable
	var late := {"driver_id":"ivan","track_id":"monza-2026","lap_times_ms":[101000,100000,99000]}
	runtime.finished.emit({"driver_id":"ivan","track_id":"sochi-2021","lap_times_ms":[1,2,3]})
	t.expect(app.get_state().screen == "race" and fixture.store.snapshot().runs.size() == 3,"mismatched runtime identity cannot produce a run")
	fixture.io.fail_next_rename_to("track-app.json")
	runtime.finish_for_test(MONZA_LAPS)
	var pending: String = app.get_state().pending_run_id
	t.expect(app.get_state().save_status == "failed" and not pending.is_empty(),"failed write retains immutable Monza result")
	app.request_leave("tracks")
	t.expect(app.get_state().screen == "confirm","unsaved circuit change needs confirmation")
	app.confirm_leave(false)
	t.expect(app.get_state().pending_run_id == pending and app.get_state().active_track_id == "monza-2026" and app.get_state().screen == "results","declining loss restores same result and context")
	t.expect(not app.select_track("sochi-2021").ok and not app.select_profile("marina").ok,"pending result ownership cannot drift")
	t.expect(app.save_pending_result().ok and app.save_pending_result().ok,"same immutable result retries idempotently")
	var history: Array[Dictionary] = fixture.store.history("ivan","monza-2026")
	t.expect(history.size() == 1 and history[0].id == pending and history[0].track_id == "monza-2026" and history[0].profile_run_number == 3,"retry keeps original ID, circuit and global number")
	old_finish.call(late)
	t.expect(fixture.store.snapshot().runs.size() == 4,"duplicate completion does not allocate another run")
	app.request_leave("restart")
	var hud: Node = app.get_runtime().get_node("World/HudLayer/Hud")
	old_finish.call(late)
	old_state.call({"phase":"running","lap_number":3,"track_id":"monza-2026"})
	t.expect(app.get_state().screen == "race" and fixture.store.snapshot().runs.size() == 4 and hud.states.is_empty(),"old finish and state callbacks cannot affect new run even on same driver/circuit")
	app.get_runtime().finish_on_cancel = true
	app.request_leave("tracks")
	app.confirm_leave(true)
	old_finish.call(late)
	t.expect(app.get_state().screen == "tracks" and fixture.store.snapshot().runs.size() == 4,"cancel reentrancy and delayed finish after leave cannot save")
	app.select_track("sochi-2021")
	app.continue_to_profiles()
	app.start_race()
	old_finish.call(late)
	t.expect(app.get_state().active_track_id == "sochi-2021" and fixture.store.snapshot().runs.size() == 4,"previous circuit completion cannot finish current circuit")
	app.get_runtime().finish_for_test(SOCHI_LAPS)
	fixture.io.fail_next_rename_to("track-app.json")
	app.request_leave("restart")
	app.get_runtime().finish_for_test(SOCHI_LAPS)
	app.request_leave("tracks")
	app.confirm_leave(true)
	t.expect(app.get_state().screen == "tracks" and fixture.store.snapshot().runs.size() == 5 and fixture.store.history("ivan","monza-2026").size() == 1,"accepting unsaved loss drops only that attempt")
	app.free()
	await _frames(tree)

func _back(tree: SceneTree, app: Node, native: bool) -> void:
	if native:
		app.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	Keys.send(Keys.key(KEY_ESCAPE,true))
	await _frames(tree)
	Keys.send(Keys.key(KEY_ESCAPE,false))
	await _frames(tree)

func test_track_navigation_preserves_back_layer_priority(tree: SceneTree, t: RefCounted) -> void:
	for mode in ["desktop","tv","touch"]:
		var fixture := await _fixture(tree,Callable(),mode)
		var app: Node = fixture.app
		var menu: Control = fixture.menu
		app.continue_to_profiles()
		await _frames(tree)
		var field: LineEdit = menu.get_control("ProfilePage/NameInput")
		if mode == "touch":
			field.text = "Черновик Ёж7"
			field.grab_focus()
		elif mode == "tv":
			menu.get_control("ProfilePage/CreateButton").pressed.emit()
			await _frames(tree)
		if mode != "desktop":
			await _back(tree,app,true)
			var keyboard := menu.get_node_or_null("NameKeyboard")
			t.expect(app.get_state().screen == "profiles" and not field.has_focus() and (keyboard == null or not keyboard.visible),"Back closes only input layer: "+mode)
		menu.show_credits()
		await _back(tree,app,mode != "desktop")
		t.expect(app.get_state().screen == "profiles" and menu.get_node("ProfilePage").visible,"Back closes reader before parent: "+mode)
		menu.get_control("ProfilePage/HistoryButton").pressed.emit()
		await _back(tree,app,mode != "desktop")
		t.expect(app.get_state().screen == "profiles","history Back restores profile origin: "+mode)
		await _back(tree,app,mode != "desktop")
		t.expect(app.get_state().screen == "tracks" and app.get_state().confirm_action.is_empty(),"one Back pair returns profiles to tracks only: "+mode)
		app.select_track("monza-2026")
		app.continue_to_profiles()
		if mode == "touch":
			t.expect(field.text == "Черновик Ёж7","circuit round trip preserves native name draft")
		await _back(tree,app,mode != "desktop")
		await _back(tree,app,mode != "desktop")
		t.expect(app.get_state().screen == "confirm" and app.get_state().confirm_action == "quit","root track Back requests safe quit: "+mode)
		await _back(tree,app,mode != "desktop")
		t.expect(app.get_state().screen == "tracks" and app.get_state().selected_track_id == "monza-2026" and fixture.store.snapshot().last_profile_id == "ivan","Back cancels quit without changing selections: "+mode)
		app.free()
		await _frames(tree)

func test_runtime_failures_and_store_recovery_are_safe(tree: SceneTree, t: RefCounted) -> void:
	for failure in ["configure","start","missing_method","null"]:
		var journal: Array[Dictionary] = []
		var fixture := await _fixture(tree,func() -> Node:
			if failure == "missing_method":
				return Node.new()
			if failure == "null":
				return null
			var runtime := BoundaryRuntime.new()
			runtime.journal = journal
			runtime.configure_failure = failure == "configure"
			runtime.start_failure = failure == "start"
			return runtime)
		var app: Node = fixture.app
		var before: Dictionary = fixture.io.files.duplicate(true)
		app.select_track("monza-2026")
		app.continue_to_profiles()
		t.expect(not app.start_race().ok and app.get_state().screen == "tracks" and app.get_runtime() == null,"runtime failure returns to safe circuit picker: "+failure)
		t.expect(app.get_state().active_track_id == "" and app.get_state().selected_track_id == "monza-2026" and fixture.io.files == before,"failure cannot fallback or write result: "+failure)
		t.expect(not fixture.menu.get_control("TrackPage/ErrorLabel").text.is_empty(),"failed circuit has actionable diagnostic: "+failure)
		if failure == "configure":
			t.expect(journal.size() == 1 and journal[0].event == "configure" and not journal[0].inside,"detached configure failure never readies or cancels unready runtime")
		app.free()
		await _frames(tree)
	var io := MemoryIO.new()
	io.files["recover-track.json"] = JSON.stringify(Fixtures.document_with_history())
	io.denied_reads["recover-track.json"] = true
	var store := Store.new("recover-track.json",io)
	var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	app.configure(store)
	app.configure_platform(false,false)
	tree.root.add_child(app)
	await _frames(tree)
	t.expect(app.get_state().screen == "load_error" and not app.select_track("monza-2026").ok and not app.continue_to_profiles().ok,"unreadable save cannot bypass recovery through track APIs")
	app.request_leave("tracks")
	t.expect(app.get_state().screen == "load_error","track-picker request cannot hide unresolved save recovery")
	io.denied_reads.erase("recover-track.json")
	app.get_node("Menu").get_control("LoadErrorPage/RetryButton").pressed.emit()
	t.expect(app.get_state().screen == "tracks" and store.snapshot().runs.size() == 3,"successful recovery returns to tracks without losing history")
	app.free()
	await _frames(tree)

func test_selected_monza_starts_real_runtime(tree: SceneTree, t: RefCounted) -> void:
	var io := MemoryIO.new()
	io.files["real-monza-app.json"] = JSON.stringify(Fixtures.document_with_history())
	var store := Store.new("real-monza-app.json",io)
	var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	app.configure(store)
	app.configure_platform(false,false)
	tree.root.add_child(app)
	app.select_track("monza-2026")
	app.continue_to_profiles()
	var started: Dictionary = app.start_race()
	t.expect(started.ok,"actual app starts selected Monza runtime")
	if started.ok:
		var runtime: Node = app.get_runtime()
		var manifest: Dictionary = runtime.get_node("World/TrackRoot").get_manifest()
		t.expect(manifest.circuit_id == "monza-2026" and runtime.snapshot().track_id == "monza-2026","real loaded world and session are Monza, not a relabelled Sochi")
		var title: Label = runtime.get_node("World/HudLayer/Hud/Title")
		t.expect(title.text.contains("МОНЦА") and title.text.contains("2026") and not title.text.contains("СОЧИ"),"actual Monza gameplay HUD cannot claim Sochi")
		for frame in range(300):
			await tree.physics_frame
			if runtime.snapshot().phase == "running":
				break
		t.expect(runtime.snapshot().phase == "running","Monza app completes real physical 75m rolling start")
		app.request_leave("tracks")
		app.confirm_leave(true)
		t.expect(app.get_state().screen == "tracks" and app.get_runtime() == null and store.snapshot().runs.size() == 3,"real Monza cancel releases world without saving partial run")
	app.free()
	await _frames(tree)

func run(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var supported: bool = fixture.app.has_method("select_track") and fixture.app.has_method("continue_to_profiles")
	t.expect(fixture.app.get_state().screen == "tracks","startup chooses track before driver")
	t.expect(supported,"application exposes controlled circuit selection/navigation")
	fixture.app.free()
	await _frames(tree)
	if not supported:
		return
	var bindings := Keys.save_bindings()
	var enabled := RaceInputRouter.is_driving_enabled()
	await test_track_profile_race_results_navigation(tree,t)
	await test_late_finish_keeps_original_track_and_is_ignored_after_leave(tree,t)
	await test_track_navigation_preserves_back_layer_priority(tree,t)
	await test_runtime_failures_and_store_recovery_are_safe(tree,t)
	await test_selected_monza_starts_real_runtime(tree,t)
	RaceInputRouter.set_driving_enabled(enabled)
	Keys.restore_bindings(bindings)

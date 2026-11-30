extends RefCounted

const Store = preload("res://scripts/race_store.gd")
const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
const Tracks = preload("res://scripts/race_tracks.gd")

class StubRuntime extends Node:
	signal state_changed(state: Dictionary)
	signal finished(result: Dictionary)
	var driver_id := ""
	var track_id := "sochi-2021"
	var phase := "idle"
	var laps: Array = []
	var resume_phase := "running"
	var rescue_count := 0
	var rescue_while_paused := 0
	func configure_track(id: String) -> Dictionary:
		if is_inside_tree() or Tracks.get_track(id).is_empty():
			return {"ok":false,"error":"invalid_detached_track_configuration"}
		track_id = id
		return {"ok":true}
	func start(driver_id: String) -> Dictionary:
		self.driver_id = driver_id
		phase = "running"
		return {"ok":true}
	func snapshot() -> Dictionary:
		return {"phase":phase,"driver_id":driver_id,"track_id":track_id,"lap_number":mini(3,laps.size()+1),"elapsed_lap_ms":2500,"lap_times_ms":laps.duplicate(),"completed":phase == "finished","finish_armed":false,"countdown":0,"speed_kph":0.0}
	func set_paused(paused: bool) -> void:
		if paused and phase in ["running","roll_in"]:
			resume_phase = phase
			phase = "paused"
		elif not paused and phase == "paused":
			phase = resume_phase
	func request_rescue() -> void:
		if phase == "paused":
			rescue_while_paused += 1
		elif phase == "running":
			rescue_count += 1
	func cancel() -> void:
		phase = "cancelled"
	func get_vehicle() -> CharacterBody3D:
		return null
	func finish_for_test(times: Array[int]) -> void:
		laps = times.duplicate()
		phase = "finished"
		finished.emit({"driver_id":driver_id,"track_id":track_id,"lap_times_ms":times.duplicate()})

func _esc() -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_ESCAPE
	event.keycode = KEY_ESCAPE
	event.pressed = true
	return event

func run(tree: SceneTree, t: RefCounted) -> void:
	var packed := load("res://scenes/race_app.tscn") as PackedScene
	t.expect(packed != null, "profile racing application exists")
	if packed == null:
		return
	var io := MemoryIO.new()
	io.files["memory/app.json"] = JSON.stringify(Fixtures.document_with_history())
	var store := Store.new("memory/app.json",io)
	var app := packed.instantiate()
	app.configure(store,func() -> Node: return StubRuntime.new())
	tree.root.add_child(app)
	await tree.process_frame
	t.expect(app.get_state().screen == "tracks" and app.get_runtime() == null, "startup selects circuit, no automatic race")
	t.expect(app.continue_to_profiles().ok, "default circuit proceeds to shared profiles")
	for selected_id in ["marina","ivan"]:
		await tree.process_frame
		var rows := app.get_node("Menu/ProfilePage/DriverList/Rows")
		var button: Button
		for row in rows.get_children():
			if row.get_meta("driver_id","") == selected_id:
				button = row
		if button != null:
			var point := button.get_global_rect().get_center()
			for pressed in [true,false]:
				var event := InputEventMouseButton.new()
				event.position = point
				event.global_position = point
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = pressed
				tree.root.push_input(event,true)
				await tree.process_frame
		t.expect(store.snapshot().last_profile_id == selected_id,"real mouse selects existing driver: "+selected_id)
		t.expect(rows.get_child_count() == 2,"selection rerender retains exactly two live profile rows")
	t.expect(app.start_race().ok, "stored selected profile can start")
	t.expect(not app.select_profile("marina").ok and store.snapshot().last_profile_id == "ivan", "cannot change running owner")
	io.fail_next_rename_to("memory/app.json")
	var times: Array[int] = [134832,132516,131764]
	app.get_runtime().finish_for_test(times)
	var pending_id: String = app.get_state().pending_run_id
	t.expect(app.get_state().save_status == "failed" and not pending_id.is_empty(), "failed save retains pending record")
	t.expect(store.history("ivan").size() == 2, "failed save leaves old history")
	app.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	t.expect(app.get_state().screen == "confirm", "window close guarded for unsaved result")
	app.confirm_leave(false)
	t.expect(app.get_state().pending_run_id == pending_id and app.get_state().screen == "results", "declining exit returns to same result")
	t.expect(app.save_pending_result().ok and app.save_pending_result().ok, "pending save can be retried")
	t.expect(store.history("ivan").size() == 3 and store.history("marina").size() == 1, "one saved result, stable owner")
	t.expect(app.get_node("Menu/ResultPage/ComparisonRecord").text.contains("−0.476"), "retry preserves pre-save baseline")
	app.get_runtime().finish_for_test(times)
	t.expect(store.history("ivan").size() == 3 and app.get_state().pending_run_id == pending_id, "duplicate finish cannot allocate another run")
	app.request_leave("restart")
	t.expect(app.get_state().screen == "race", "repeat starts without profile entry")
	io.fail_next_rename_to("memory/app.json")
	app.get_runtime().finish_for_test(times)
	app.request_leave("profiles")
	t.expect(app.get_state().screen == "confirm", "discard failed result asks confirmation")
	app.confirm_leave(true)
	t.expect(app.get_state().screen == "profiles" and store.history("ivan").size() == 3, "explicit discard keeps prior history")
	app.start_race()
	app.get_runtime().laps = [5000]
	app.request_leave("profiles")
	app.confirm_leave(true)
	t.expect(store.history("ivan").size() == 3, "cancelled partial attempt not saved")
	app.free()
	t.expect(not tree.paused, "stub application cleanup unpauses tree")
	# Real world and actual pause; no finish stub in these checks.
	var real_io := MemoryIO.new()
	var real_store := Store.new("memory/real.json",real_io)
	app = packed.instantiate()
	app.configure(real_store)
	tree.root.add_child(app)
	await tree.process_frame
	t.expect(app.continue_to_profiles().ok, "real application proceeds through default circuit")
	t.expect(not app.start_race().ok, "empty profile prevents start")
	var input: LineEdit = app.get_node("Menu/ProfilePage/NameInput")
	input.text = "Иван"
	input.grab_focus()
	for key in [KEY_W,KEY_A,KEY_R]:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.keycode = key
		event.unicode = key
		event.pressed = true
		Input.parse_input_event(event)
		event = event.duplicate()
		event.pressed = false
		Input.parse_input_event(event)
	for tick in range(5):
		await tree.process_frame
	t.expect(app.get_runtime() == null and app.get_state().screen == "profiles", "typing controls cannot create or move car")
	input.text = "Иван"
	real_io.fail_next_write("memory/real.json.tmp")
	app.create_profile(input.text)
	t.expect(input.text == "Иван" and real_store.list_profiles().is_empty(), "create failure retains name and no phantom profile")
	var created: Dictionary = app.create_profile(input.text)
	t.expect(created.ok, "profile created persistently")
	app.get_node("Menu/ProfilePage/HistoryButton").pressed.emit()
	t.expect(app.get_state().screen == "history", "history accessible before start")
	app.get_node("Menu/HistoryPage/BackButton").pressed.emit()
	t.expect(app.start_race().ok, "real runtime starts")
	for tick in range(300):
		await tree.physics_frame
		if app.get_runtime().snapshot().phase == "running":
			break
	var runtime: Node = app.get_runtime()
	t.expect(runtime.snapshot().phase == "running", "real runtime after physical lead-in")
	var car: CharacterBody3D = runtime.get_vehicle()
	var hud: Control = runtime.get_node("World/HudLayer/Hud")
	t.expect(hud.get_node("RacePanel").visible and hud.get_node("RacePanel/DriverLabel").text.contains("Иван"), "game HUD shows active driver")
	t.expect(hud.get_node("ControlsLabel").text.contains("R — на трассу") and hud.get_node("Attribution").text.contains("dark_igorek"), "mode controls change without dropping credits")
	app.call("_unhandled_key_input",_esc())
	var paused_position := car.global_position
	var paused_ms: int = runtime.snapshot().elapsed_lap_ms
	for tick in range(60):
		await tree.process_frame
	t.expect(tree.paused and app.get_state().screen == "pause", "Escape opens responsive pause menu")
	t.expect(car.global_position.is_equal_approx(paused_position) and runtime.snapshot().elapsed_lap_ms == paused_ms, "pause freezes physics and clock")
	app.get_node("Menu/PausePage/ResumeButton").pressed.emit()
	for tick in range(30):
		await tree.physics_frame
	t.expect(not tree.paused and car.global_position.distance_to(paused_position) > 1.0 and runtime.snapshot().elapsed_lap_ms > paused_ms, "resume restores movement and time")
	for number in [1,2,3]:
		var state: Dictionary = runtime.snapshot()
		state.lap_number = number
		hud.call("set_race_state",state,"Иван",null)
		t.expect(hud.get_node("RacePanel/LapLabel").text.contains(str(number)+" / 3"), "HUD lap number rendered")
	app.set_paused(true)
	app.request_leave("profiles")
	app.confirm_leave(true)
	t.expect(not tree.paused and app.get_runtime() == null and real_store.history(created.profile.id).is_empty(), "leaving pause cancels without saving partial run")
	app.free()
	var bad_io := MemoryIO.new()
	bad_io.files["memory/bad.json"] = "unreadable json"
	app = packed.instantiate()
	app.configure(Store.new("memory/bad.json",bad_io))
	tree.root.add_child(app)
	await tree.process_frame
	t.expect(app.get_state().screen == "load_error" and not app.create_profile("Новый").ok, "load failure cannot overwrite old profiles")
	app.free()

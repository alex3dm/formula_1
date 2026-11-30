extends SceneTree

const Store = preload("res://scripts/race_store.gd")
const IO = preload("res://scripts/race_file_io.gd")
const Records = preload("res://scripts/race_records.gd")
const AppScene = preload("res://scenes/race_app.tscn")
const AppTests = preload("res://tests/test_race_app.gd")
const Events = preload("res://tests/fixtures/tv_events.gd")
const TouchEvents = preload("res://tests/fixtures/touch_events.gd")
const TouchMenuTests = preload("res://tests/test_touch_menu.gd")
const Platform = preload("res://scripts/race_platform.gd")
const Tracks = preload("res://scripts/race_tracks.gd")

class FailResultIO extends IO:
	var primary := ""
	var armed := false
	func rename_file(from: String, to: String) -> Dictionary:
		if armed and to == primary:
			var candidate: Variant = JSON.parse_string(FileAccess.get_file_as_string(from))
			var previous: Variant = JSON.parse_string(FileAccess.get_file_as_string(to)) if FileAccess.file_exists(to) else null
			var old_count: int = previous.runs.size() if previous is Dictionary and previous.get("runs") is Array else 0
			if candidate is Dictionary and candidate.get("runs") is Array and candidate.runs.size() > old_count:
				armed = false
				return {"ok":false,"error":"Проверочный отказ записи результата"}
		return super.rename_file(from,to)

var _save_path := ""
var _track_id := Tracks.DEFAULT_ID
var _capture_dir := ""
var _app: Node
var _store: RefCounted
var _io: RefCounted
var _touch_captures: Array[String] = []
var _touch_source_path := ""
var _touch_raw: Variant
var _touch_failed := false

static func canonical_report(raw: Variant, track_id: String = "") -> Dictionary:
	if not raw is Dictionary or not raw.get("game") is Dictionary or raw.game.get("completed") != true:
		return {"ok":false,"error":"missing_completed_flow"}
	var validated := Records.validate_document(raw.get("save"))
	if not validated.ok or validated.document.runs.is_empty() or not raw.get("snapshots") is Array:
		return {"ok":false,"error":"invalid_flow_save"}
	var recorded_track: String = validated.document.runs[-1].track_id
	if raw.game.get("track_id",recorded_track) != recorded_track or (not track_id.is_empty() and recorded_track != track_id):
		return {"ok":false,"error":"flow_track_mismatch"}
	var report: Dictionary = raw.duplicate(true)
	report.save = validated.document
	for snapshot in report.snapshots:
		if not snapshot is Dictionary:
			return {"ok":false,"error":"invalid_flow_snapshot"}
		for key in ["lap_number","elapsed_lap_ms"]:
			var value: Variant = snapshot.get(key)
			if not (value is float or value is int) or not is_finite(float(value)) or value < 0 or floor(float(value)) != float(value):
				return {"ok":false,"error":"invalid_flow_snapshot_number"}
			snapshot[key] = int(value)
		if snapshot.lap_number < 1 or snapshot.lap_number > 3:
			return {"ok":false,"error":"invalid_flow_snapshot_lap"}
	return {"ok":true,"report":report}

static func touch_capture_report(captures: Array[String], source_report: String, raw: Variant, track_id: String = "") -> Dictionary:
	var checked := canonical_report(raw,track_id)
	if not checked.ok:
		return checked
	return {"ok":true,"report":{
		"environment":"desktop Compatibility GPU, not Android",
		"desktop_touch_preview":true,"android_runtime":"not_run","native_ime":"not_run",
		"native_exports":"not_run","universal_intel_runtime":"not_run",
		"windows_runtime":"not_run","linux_runtime":"not_run",
		"multitouch_source":"synthetic_indices","finish_data_replayed":true,
		"source_report":source_report,"captures":captures.duplicate(),
		"track_id":checked.report.save.runs[-1].track_id,
		"lap_times_ms":checked.report.save.runs[-1].lap_times_ms.duplicate()}}

func _arg(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	return args[index+1] if index >= 0 and index+1 < args.size() else ""

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	_save_path = _arg("--save-path")
	_capture_dir = _arg("--capture-dir")
	if not _save_path.is_absolute_path():
		print("SMOKE: --save-path must be an absolute path to an isolated test save")
		quit(2)
		return
	var requested := _arg("--track")
	_track_id = Tracks.DEFAULT_ID if requested.is_empty() else requested
	if Tracks.get_track(_track_id).is_empty():
		print("SMOKE: unknown track: ",_track_id)
		quit(2)
		return
	var automated := OS.get_cmdline_user_args().has("--auto-capture")
	if automated:
		for suffix in ["",".bak",".tmp",".bak.tmp"]:
			if FileAccess.file_exists(_save_path+suffix):
				print("SMOKE: automated capture requires a fresh isolated save path")
				quit(2)
				return
	if automated and (DisplayServer.get_name() == "headless" or not _capture_dir.is_absolute_path()):
		print("SMOKE: graphical --auto-capture requires a display and an absolute --capture-dir")
		quit(2)
		return
	if automated and Platform.is_touch():
		_touch_source_path = _arg("--source-report")
		if _touch_source_path.is_empty():
			_touch_source_path = ProjectSettings.globalize_path("res://").get_base_dir().path_join(".verification/race-flow.json")
		if FileAccess.file_exists(_touch_source_path):
			_touch_raw = JSON.parse_string(FileAccess.get_file_as_string(_touch_source_path))
		if not touch_capture_report([],_touch_source_path,_touch_raw,_track_id).ok:
			print("SMOKE: successful physical race-flow report is required for labelled touch replay")
			quit(2)
			return
	var io := FailResultIO.new()
	io.primary = _save_path
	io.armed = OS.get_cmdline_user_args().has("--fail-result-save")
	_io = io
	_store = Store.new(_save_path,_io)
	_app = AppScene.instantiate()
	_app.configure(_store)
	root.add_child(_app)
	await process_frame
	if _app.get_state().screen == "tracks" and _app.select_track(_track_id).ok:
		print("SMOKE TRACK: ",_app.get_state().selected_track_id)
	if automated:
		if Platform.is_touch():
			await _capture_touch("touch00-track-selection")
		else:
			await _capture("tv00-track-selection" if Platform.is_tv() else "00-track-selection")
		if not _enter_profiles():
			return
		if Platform.is_tv():
			await _automated_tv()
		elif Platform.is_touch():
			await _automated_touch()
		else:
			await _automated()

func _enter_profiles() -> bool:
	var selected: Dictionary = _app.select_track(_track_id)
	var continued: Dictionary = _app.continue_to_profiles() if selected.ok else selected
	if not continued.ok:
		print("SMOKE: cannot enter selected circuit profiles: ",continued.error)
		quit(1)
		return false
	return true

func _capture(label: String) -> void:
	DirAccess.make_dir_recursive_absolute(_capture_dir)
	for window_size in [Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size = window_size
		await process_frame
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image.get_size() != window_size:
			image.resize(window_size.x,window_size.y,Image.INTERPOLATE_BILINEAR)
		var path := _capture_dir.path_join(label+"-"+str(window_size.x)+"x"+str(window_size.y)+".png")
		var status := image.save_png(path)
		if status != OK:
			print("SMOKE: capture failed: ",error_string(status))
			quit(1)
			return
		print("SMOKE CAPTURE: ",path)

func _automated() -> void:
	await _capture("01-empty-profiles")
	var input: LineEdit = _app.get_node("Menu/ProfilePage/NameInput")
	input.text = "А".repeat(24)
	_app.get_node("Menu/ProfilePage/CreateButton").pressed.emit()
	input.text = "Графическая проверка"
	_app.get_node("Menu/ProfilePage/CreateButton").pressed.emit()
	await _capture("02-select-or-create")
	_app.get_node("Menu/ProfilePage/HistoryButton").pressed.emit()
	await _capture("03-empty-history")
	_app.get_node("Menu/HistoryPage/BackButton").pressed.emit()
	_app.get_node("Menu/ProfilePage/StartButton").pressed.emit()
	var runtime: Node = _app.get_runtime()
	if runtime == null:
		print("SMOKE: real runtime did not start")
		quit(1)
		return
	await _capture("04-real-roll-in")
	for tick in range(300):
		await physics_frame
		if runtime.snapshot().phase == "running":
			break
	_app.set_paused(true)
	await _capture("05-real-pause")
	_app.set_paused(false)
	for mode in range(3):
		runtime.get_node("World/CameraRig").call("set_mode",mode)
		await _capture("06-real-camera-"+str(mode+1))
	runtime.request_rescue()
	await _capture("07-real-recovery")
	_app.set_paused(true)
	_app.get_node("Menu").hide()
	var report_path := _arg("--source-report")
	if report_path.is_empty():
		report_path = ProjectSettings.globalize_path("res://").get_base_dir().path_join(".verification/race-flow.json")
	var checked := canonical_report(JSON.parse_string(FileAccess.get_file_as_string(report_path)),_track_id)
	if not checked.ok:
		print("SMOKE: a successful real headless race-flow report is required for result replay")
		quit(1)
		return
	var report: Dictionary = checked.report
	# These later HUD/results images replay independently measured headless data.
	# They do not claim that three full laps were driven in this graphical run.
	var source_doc: Dictionary = report.save
	var source_run: Dictionary = source_doc.runs[-1]
	var source_driver := {}
	for profile in source_doc.profiles:
		if profile.id == source_run.driver_id:
			source_driver = profile
	var hud := runtime.get_node("World/HudLayer/Hud")
	for snapshot in report.snapshots:
		if snapshot.phase == "running" and snapshot.lap_number in [2,3]:
			hud.call("set_race_state",snapshot,str(source_driver.name),null)
			await _capture("08-recorded-hud-lap-"+str(snapshot.lap_number))
	_app.get_node("Menu").show_result(source_driver,source_run,Records.summarize(source_doc,source_run),true)
	await _capture("09-recorded-result")
	_app.get_node("Menu").show_history(source_driver,Records.history(source_doc,source_run.driver_id,_track_id,1))
	await _capture("10-recorded-history")
	_app.free()
	await process_frame
	# Exercise real app save/error/retry UI with a test runtime replay, as in the
	# orchestration suite; all files still belong to this fresh isolated save.
	_app = AppScene.instantiate()
	_app.configure(Store.new(_save_path,_io),func() -> Node: return AppTests.StubRuntime.new())
	root.add_child(_app)
	await process_frame
	if not _enter_profiles():
		return
	_app.start_race()
	_io.armed = true
	var replay_times: Array[int] = []
	replay_times.assign(source_run.lap_times_ms)
	_app.get_runtime().finish_for_test(replay_times)
	await _capture("11-replayed-save-error")
	_app.request_leave("quit")
	await _capture("12-unsaved-exit-confirmation")
	_app.confirm_leave(false)
	_app.get_node("Menu/ResultPage/RetrySaveButton").pressed.emit()
	await _capture("13-replayed-save-retry")
	_app.free()
	await process_frame
	_app = AppScene.instantiate()
	_app.configure(Store.new(_save_path))
	root.add_child(_app)
	await process_frame
	if not _enter_profiles():
		return
	await _capture("14-real-reload-profiles")
	print("SMOKE: graphical capture complete; lap 2/3 and final data are labelled headless-result replays, not a manual full-race claim")
	_app.free()
	quit(0)

func _touch_check(condition: bool, message: String) -> bool:
	if not condition:
		_touch_failed = true
		print("SMOKE: ",message)
		quit(1)
	return condition

func _capture_touch(label: String) -> void:
	DirAccess.make_dir_recursive_absolute(_capture_dir)
	for window_size in [Vector2i(1280,720),Vector2i(1600,720),Vector2i(960,720)]:
		root.size = window_size
		for frame in range(3):
			await process_frame
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image.get_size() != window_size:
			image.resize(window_size.x,window_size.y,Image.INTERPOLATE_BILINEAR)
		var path := _capture_dir.path_join(label+"-"+str(window_size.x)+"x"+str(window_size.y)+".png")
		if not _touch_check(image.save_png(path) == OK,"touch capture failed: "+path):
			return
		_touch_captures.append(path)
		print("SMOKE CAPTURE: ",path)

func _touch_menu(path: String) -> bool:
	var menu: Control = _app.get_node("Menu")
	if not _touch_check(await TouchMenuTests.new()._reveal(self,menu,path),"touch control is not reachable: "+path):
		return false
	await TouchEvents.tap(self,menu.get_control(path).get_global_rect().get_center())
	return true

func _automated_touch() -> void:
	await _capture_touch("touch01-empty-profiles")
	for name_ in ["А".repeat(24),"Ёж7"]:
		if not await _touch_menu("ProfilePage/NameInput"):
			return
		await TouchEvents.type_text(self,name_)
		if not await _touch_menu("ProfilePage/CreateButton"):
			return
	if not _touch_check(_store.list_profiles(_track_id).size() == 2,"touch text/create did not persist two profiles"):
		return
	if not await _touch_menu("ProfilePage/SelectedInfo"):
		return
	await _capture_touch("touch02-saved-profiles")
	# Scroll the real profile list; the gesture must not select a different owner.
	var menu: Control = _app.get_node("Menu")
	if not await _touch_menu("ProfilePage/ListLabel"):
		return
	var list: Control = menu.get_control("ProfilePage/DriverList")
	var owner: String = _store.snapshot().last_profile_id
	await TouchMenuTests.new()._swipe(self,list.get_global_rect())
	if not _touch_check(_store.snapshot().last_profile_id == owner,"profile swipe accidentally selected a row"):
		return
	if not await _touch_menu("ProfilePage/HistoryButton"):
		return
	await _capture_touch("touch03-empty-history")
	await Events.tap_key(self,KEY_ESCAPE)
	if not await _touch_menu("ProfilePage/CreditsButton"):
		return
	await _capture_touch("touch04-offline-credits")
	await Events.tap_key(self,KEY_ESCAPE)
	if not await _touch_menu("ProfilePage/StartButton"):
		return
	var runtime: Node = _app.get_runtime()
	if not _touch_check(runtime != null,"touch did not start real runtime"):
		return
	await _capture_touch("touch05-real-roll-in")
	for tick in range(300):
		await physics_frame
		if runtime.snapshot().phase == "running":
			break
	if not _touch_check(runtime.snapshot().phase == "running","touch rolling start did not finish"):
		return
	var controls: Control = _app.get_touch_controls()
	var zones: Dictionary = controls.get_zones()
	var stick: Rect2 = zones[&"steer"]
	var gas: Vector2 = zones[&"accelerate"].get_center()
	var turn := stick.get_center()+Vector2(45.92*stick.size.y/140,0)
	var car: CharacterBody3D = runtime.get_vehicle()
	var before := car.global_transform
	TouchEvents.send(TouchEvents.touch(0,gas,true))
	TouchEvents.send(TouchEvents.touch(1,stick.get_center(),true))
	TouchEvents.send(TouchEvents.drag(1,turn))
	if not _touch_check(root.get_node("RaceInputRouter").driving_axes().is_equal_approx(Vector2(1,0.5)),"touch did not reach fractional steering"):
		return
	for tick in range(12):
		await physics_frame
	if not _touch_check(car.global_position.distance_to(before.origin) > 1 and (-car.global_basis.z).distance_to(-before.basis.z) > 0.005,"touch did not move/turn the real car"):
		return
	TouchEvents.send(TouchEvents.touch(0,gas,false))
	TouchEvents.send(TouchEvents.touch(1,turn,false))
	await _capture_touch("touch06-real-running-hud")
	await TouchEvents.tap(self,controls.get_zones()[&"camera"].get_center(),2)
	await _capture_touch("touch07-real-camera")
	await TouchEvents.tap(self,controls.get_zones()[&"pause"].get_center(),2)
	if not _touch_check(_app.get_state().screen == "pause","touch pause clicked through"):
		return
	await _capture_touch("touch08-real-pause")
	var rescues: int = car.get_rescue_count()
	if not await _touch_menu("PausePage/RescueButton"):
		return
	if not _touch_check(car.get_rescue_count() == rescues+1 and _app.get_state().screen == "race","touch pause rescue failed"):
		return
	await _capture_touch("touch09-real-recovery")
	_app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	var frozen_ms: int = runtime.snapshot().elapsed_lap_ms
	for tick in range(90):
		await physics_frame
	_app.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	if not _touch_check(_app.get_state().screen == "pause" and runtime.snapshot().elapsed_lap_ms == frozen_ms,"touch background advanced/resumed the clock"):
		return
	await _capture_touch("touch10-simulated-background-pause")
	if not await _touch_menu("PausePage/ResumeButton"):
		return
	_app.set_paused(true)
	_app.get_node("Menu").hide()
	var checked := canonical_report(_touch_raw,_track_id)
	var report: Dictionary = checked.report
	var source_run: Dictionary = report.save.runs[-1]
	var source_driver := {}
	for profile in report.save.profiles:
		if profile.id == source_run.driver_id:
			source_driver = profile
	# Later HUD/finish are labelled replays, never a graphical three-lap claim.
	for snapshot in report.snapshots:
		if snapshot.phase == "running" and snapshot.lap_number in [2,3]:
			runtime.get_node("World/HudLayer/Hud").set_race_state(snapshot,str(source_driver.name),null)
			await _capture_touch("touch11-replayed-hud-lap-"+str(snapshot.lap_number))
	_app.free()
	await process_frame
	_app = AppScene.instantiate()
	_app.configure(Store.new(_save_path,_io),func() -> Node: return AppTests.StubRuntime.new())
	root.add_child(_app)
	if not _enter_profiles():
		return
	if not await _touch_menu("ProfilePage/StartButton"):
		return
	_io.armed = true
	var times: Array[int] = []
	times.assign(source_run.lap_times_ms)
	_app.get_runtime().finish_for_test(times)
	await _capture_touch("touch12-replayed-result-save-error")
	if not await _touch_menu("ResultPage/ProfilesButton"):
		return
	await _capture_touch("touch13-unsaved-result-confirmation")
	await Events.tap_key(self,KEY_ESCAPE)
	if not await _touch_menu("ResultPage/RetrySaveButton"):
		return
	if not _touch_check(_app.get_state().save_status == "saved","touch retry did not save result"):
		return
	if not await _touch_menu("ResultPage/BestTimeLabel"):
		return
	await _capture_touch("touch14-replayed-result-saved")
	if not await _touch_menu("ResultPage/HistoryButton"):
		return
	await _capture_touch("touch15-history-of-replayed-result")
	_app.free()
	await process_frame
	_app = AppScene.instantiate()
	var reopened := Store.new(_save_path)
	_app.configure(reopened)
	root.add_child(_app)
	if not _enter_profiles():
		return
	if not _touch_check(reopened.list_profiles(_track_id).size() == 2 and reopened.snapshot().runs.size() == 1,"touch isolated save did not reload"):
		return
	await _capture_touch("touch16-real-reload-profiles")
	var final := touch_capture_report(_touch_captures,_touch_source_path,_touch_raw,_track_id)
	final.report.save_path = _save_path
	var output := FileAccess.open(_capture_dir.path_join("touch-preview-report.json"),FileAccess.WRITE)
	if not _touch_check(output != null,"touch report file could not be created"):
		return
	output.store_string(JSON.stringify(final.report,"  "))
	output.close()
	_app.free()
	if not _touch_failed:
		print("SMOKE: graphical touch capture complete (synthetic indices/Unicode, labelled physical-flow finish replay; native Android/IME/performance not tested)")
		quit(0)

func _tv_press(control: Control) -> bool:
	await process_frame
	await process_frame
	if control == null or not await Events.navigate(self,control):
		print("SMOKE: TV control is not reachable by D-pad: ",control)
		quit(1)
		return false
	await Events.tap_key(self,KEY_ENTER)
	return true

func _tv_menu(path: String) -> bool:
	return await _tv_press(_app.get_node_or_null("Menu/"+path) as Control)

func _tv_key(text: String) -> bool:
	for button in _app.get_node("Menu/NameKeyboard").find_children("*","Button",true,false):
		if button.text == text:
			return await _tv_press(button)
	print("SMOKE: TV keyboard key is missing: ",text)
	quit(1)
	return false

func _automated_tv() -> void:
	await _capture("tv01-empty-profiles")
	if not await _tv_menu("ProfilePage/CreateButton"):
		return
	if not await _tv_key("Готово"):
		return
	await _capture("tv02-empty-name-validation")
	for key in ["Ё","а / А","ж","7"]:
		if not await _tv_key(key):
			return
	await _capture("tv03-remote-name-keyboard")
	if not await _tv_key("Готово"):
		return
	await _capture("tv04-saved-profile")
	if not await _tv_menu("ProfilePage/HistoryButton"):
		return
	await _capture("tv05-empty-history")
	await Events.tap_key(self,KEY_ESCAPE)
	if not await _tv_menu("ProfilePage/CreditsButton"):
		return
	await _capture("tv06-offline-credits")
	await Events.tap_key(self,KEY_ESCAPE)
	if not await _tv_menu("ProfilePage/StartButton"):
		return
	var runtime: Node = _app.get_runtime()
	if runtime == null:
		print("SMOKE: TV input did not start the real runtime")
		quit(1)
		return
	await _capture("tv07-real-start")
	for tick in range(300):
		await physics_frame
		if runtime.snapshot().phase == "running":
			break
	if runtime.snapshot().phase != "running":
		print("SMOKE: TV rolling start did not finish")
		quit(1)
		return
	await Events.tap_key(self,KEY_ESCAPE)
	await _capture("tv08-real-pause")
	if not await _tv_menu("PausePage/RescueButton"):
		return
	await _capture("tv09-real-recovery")
	for camera in range(3):
		await Events.tap_key(self,KEY_ENTER)
		await _capture("tv10-real-camera-"+str(camera+1))
	_app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	await _capture("tv11-simulated-background-pause")
	_app.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	if _app.get_state().screen != "pause":
		print("SMOKE: foreground resumed the race without confirmation")
		quit(1)
		return
	await Events.tap_key(self,KEY_ESCAPE)
	_app.set_paused(true)
	_app.get_node("Menu").hide()
	var report_path := _arg("--source-report")
	if report_path.is_empty():
		report_path = ProjectSettings.globalize_path("res://").get_base_dir().path_join(".verification/android-tv/tv-race-flow.json")
	var checked := canonical_report(JSON.parse_string(FileAccess.get_file_as_string(report_path)),_track_id)
	if not checked.ok:
		print("SMOKE: successful physical TV-flow report is required for labelled replay")
		quit(1)
		return
	var report: Dictionary = checked.report
	var source_run: Dictionary = report.save.runs[-1]
	var source_driver := {}
	for profile in report.save.profiles:
		if profile.id == source_run.driver_id:
			source_driver = profile
	# These are recorded headless physical times, not GPU-driven full laps.
	for snapshot in report.snapshots:
		if snapshot.phase == "running" and snapshot.lap_number in [2,3]:
			runtime.get_node("World/HudLayer/Hud").set_race_state(snapshot,str(source_driver.name),null)
			await _capture("tv12-recorded-hud-lap-"+str(snapshot.lap_number))
	_app.free()
	await process_frame
	_app = AppScene.instantiate()
	_app.configure(Store.new(_save_path,_io),func() -> Node: return AppTests.StubRuntime.new())
	_app.configure_platform(true,false)
	root.add_child(_app)
	if not _enter_profiles():
		return
	if not await _tv_menu("ProfilePage/StartButton"):
		return
	_io.armed = true
	var times: Array[int] = []
	times.assign(source_run.lap_times_ms)
	# Replay only the finish input; app/store/error/remote navigation remain real.
	_app.get_runtime().finish_for_test(times)
	await _capture("tv13-replayed-save-error")
	await Events.tap_key(self,KEY_ESCAPE)
	await _capture("tv14-unsaved-result-confirmation")
	await Events.tap_key(self,KEY_ESCAPE)
	if not await _tv_menu("ResultPage/RetrySaveButton"):
		return
	await _capture("tv15-replayed-save-retry")
	if not await _tv_menu("ResultPage/HistoryButton"):
		return
	await _capture("tv16-history-of-replayed-result")
	await Events.tap_key(self,KEY_ESCAPE)
	if not await _tv_menu("ResultPage/ProfilesButton"):
		return
	_app.free()
	await process_frame
	_app = AppScene.instantiate()
	_app.configure(Store.new(_save_path))
	root.add_child(_app)
	if not _enter_profiles():
		return
	await _capture("tv17-real-reload-profiles")
	var output := FileAccess.open(_capture_dir.path_join("tv-preview-report.json"),FileAccess.WRITE)
	if output != null:
		output.store_string(JSON.stringify({"environment":"desktop Compatibility GPU, not Android","remote_ui_events":true,"source_report":report_path,"track_id":_track_id,"finish_data_replayed":true,"lap_times_ms":times,"save_path":_save_path},"  "))
		output.close()
	print("SMOKE: graphical capture complete (TV remote events; labelled headless finish replay; not Android/device performance)")
	_app.free()
	quit(0)

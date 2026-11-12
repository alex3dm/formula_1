extends SceneTree

const Store = preload("res://scripts/race_store.gd")
const IO = preload("res://scripts/race_file_io.gd")
const Records = preload("res://scripts/race_records.gd")
const AppScene = preload("res://scenes/race_app.tscn")
const AppTests = preload("res://tests/test_race_app.gd")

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
var _capture_dir := ""
var _app: Node
var _store: RefCounted
var _io: RefCounted

static func canonical_report(raw: Variant) -> Dictionary:
	if not raw is Dictionary or not raw.get("game") is Dictionary or raw.game.get("completed") != true:
		return {"ok":false,"error":"missing_completed_flow"}
	var validated := Records.validate_document(raw.get("save"))
	if not validated.ok or validated.document.runs.is_empty() or not raw.get("snapshots") is Array:
		return {"ok":false,"error":"invalid_flow_save"}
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
	var automated := OS.get_cmdline_user_args().has("--auto-capture")
	if automated and (DisplayServer.get_name() == "headless" or not _capture_dir.is_absolute_path()):
		print("SMOKE: graphical --auto-capture requires a display and an absolute --capture-dir")
		quit(2)
		return
	if automated:
		for suffix in ["",".bak",".tmp",".bak.tmp"]:
			if FileAccess.file_exists(_save_path+suffix):
				print("SMOKE: automated capture requires a fresh isolated save path")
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
	if automated:
		await _automated()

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
	var checked := canonical_report(JSON.parse_string(FileAccess.get_file_as_string(report_path)))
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
	_app.get_node("Menu").show_history(source_driver,Records.history(source_doc,source_run.driver_id,"sochi-2021",1))
	await _capture("10-recorded-history")
	_app.free()
	await process_frame
	# Exercise real app save/error/retry UI with a test runtime replay, as in the
	# orchestration suite; all files still belong to this fresh isolated save.
	_app = AppScene.instantiate()
	_app.configure(Store.new(_save_path,_io),func() -> Node: return AppTests.StubRuntime.new())
	root.add_child(_app)
	await process_frame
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
	await _capture("14-real-reload-profiles")
	print("SMOKE: graphical capture complete; lap 2/3 and final data are labelled headless-result replays, not a manual full-race claim")
	_app.free()
	quit(0)

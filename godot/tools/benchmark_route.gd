extends SceneTree

const Tracks = preload("res://scripts/race_tracks.gd")

var _driver: RefCounted
var _car: CharacterBody3D
var _manifest: Dictionary
var _driving_active: bool = false
var _stop: bool = false
var _report: Dictionary = {}
var _phase: String = "initializing"
var _last_status_usec: int = 0
var _main: Node3D
var _output: String = ""
var _finishing: bool = false

func _process(_delta: float) -> bool:
	var now := Time.get_ticks_usec()
	if _phase in ["warmup", "measurement"] and not _finishing and not DisplayServer.window_can_draw():
		_finishing = true
		_stop = true
		_report["failures"].append("Benchmark window cannot draw; interrupted run is invalid, not a paused/resumed success")
		_report["interrupted_at_uptime_s"] = now / 1000000.0
		call_deferred("_abort_window_loss")
	if now - _last_status_usec > 5000000:
		_last_status_usec = now
		print("BENCHMARK STATUS: phase=", _phase, " uptime_s=", now / 1000000.0,
			" driving=", _driving_active, " laps=", _report.get("completed_laps", 0),
			" speed=", _car.call("get_speed_kph") if is_instance_valid(_car) else 0,
			" position=", _car.global_position if is_instance_valid(_car) else Vector3.ZERO,
			" focused=", DisplayServer.window_is_focused(), " can_draw=", DisplayServer.window_can_draw(),
			" failures=", _report.get("failures", []))
	return false

func _abort_window_loss() -> void:
	_phase = "stopping route"
	if is_instance_valid(_driver):
		_driver.set("stop_requested", true)
	while _driving_active:
		await physics_frame
	await _finish_report(false)

func _finish_report(completed: bool) -> void:
	_report["completed"] = completed
	_report["final_position"] = [_car.global_position.x, _car.global_position.y, _car.global_position.z]
	_report["final_velocity"] = [_car.velocity.x, _car.velocity.y, _car.velocity.z]
	_report["final_window_state"] = {"focused": DisplayServer.window_is_focused(), "can_draw": DisplayServer.window_can_draw()}
	var file := FileAccess.open(_output, FileAccess.WRITE)
	if file == null:
		push_error("Cannot save benchmark report")
		quit(1)
		return
	file.store_string(JSON.stringify(_report, "\t"))
	file.close()
	_phase = "done"
	_main.queue_free()
	_driver = null
	await process_frame
	print("BENCHMARK: ", "PASSED" if completed else "FAILED", " actual seconds=", _report["measurement_seconds"])
	quit(0 if completed else 1)

func _initialize() -> void:
	call_deferred("_benchmark")

func _argument(args: PackedStringArray, key: String, fallback: String) -> String:
	var index := args.find(key)
	return args[index + 1] if index >= 0 and index + 1 < args.size() else fallback

func _drive_routes() -> void:
	_driving_active = true
	while not _stop:
		var lap: Dictionary = await _driver.call("run_lap", self, _car, _manifest, 480.0)
		_report["resets"] += int(lap["resets"])
		_report["fell_through"] = _report["fell_through"] or lap["fell_through"]
		_report["failures"].append_array(lap["failures"])
		if not lap["failures"].is_empty():
			_report["failed_route"] = lap
		if lap["completed"]:
			_report["completed_laps"] += 1
			print("BENCHMARK PHYSICAL LAP: ", _report["completed_laps"], " ", lap["distance_m"], " m")
		elif not lap.get("cancelled", false):
			_stop = true
			break
	_driving_active = false

func _benchmark() -> void:
	var args := OS.get_cmdline_user_args()
	var output := _argument(args, "--report", "")
	var seconds := _argument(args, "--seconds", "600").to_float()
	var warmup := _argument(args, "--warmup", "60").to_float()
	var track_id := _argument(args,"--track",Tracks.DEFAULT_ID)
	var track := Tracks.get_track(track_id)
	if not output.is_absolute_path() or seconds <= 0 or warmup < 0:
		push_error("Use --seconds 600 --report <absolute_json>; optional --warmup defaults to 60")
		quit(1)
		return
	if track.is_empty():
		push_error("Benchmark unknown track: "+track_id)
		quit(1)
		return
	if DisplayServer.get_name() == "headless" or OS.get_cmdline_args().has("--fixed-fps"):
		push_error("Benchmark requires real rendering and real-time physics, no headless/fixed-fps")
		quit(1)
		return
	# The measurement window must not be occluded by the terminal/editor; macOS
	# can report can_draw=false for a covered window even though physics runs.
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, true)
	DisplayServer.window_move_to_foreground()
	if FileAccess.file_exists(output):
		var previous: Variant = JSON.parse_string(FileAccess.get_file_as_string(output))
		if not previous is Dictionary or previous.get("generator_owner") != track.generator_owner or previous.get("track_id","sochi-2021") != track_id:
			push_error("Refusing foreign benchmark report")
			quit(1)
			return
	if DirAccess.make_dir_recursive_absolute(output.get_base_dir()) != OK:
		push_error("Cannot create benchmark report directory")
		quit(1)
		return
	_output = output
	_report = {"generator_owner": track.generator_owner, "track_id":track_id, "completed": false, "failures": [], "resets": 0, "fell_through": false,
		"completed_laps": 0, "distance_m": 0.0, "warmup_seconds": 0.0, "measurement_seconds": 0.0,
		"display_server": DisplayServer.get_name(), "renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(), "device": RenderingServer.get_video_adapter_name(),
		"graphics_api": RenderingServer.get_video_adapter_api_version(), "os": OS.get_name(),
		"godot_version": Engine.get_version_info()["string"], "vsync_mode": DisplayServer.window_get_vsync_mode(),
		"max_fps": Engine.max_fps, "physics_ticks_per_second": Engine.physics_ticks_per_second,
		"time_scale": Engine.time_scale, "camera_segments": [], "timestamp_utc": Time.get_datetime_string_from_system(true)}
	_main = (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	var configured: Dictionary = _main.get_node("TrackRoot").configure_track(track_id)
	if not configured.ok:
		push_error("Benchmark track configuration failed: "+str(configured.error))
		_main.free()
		quit(1)
		return
	root.add_child(_main)
	_car = _main.get_node("TestVehicle") as CharacterBody3D
	_car.set("read_player_input", false)
	_manifest = _main.get_node("TrackRoot").call("get_manifest")
	if _manifest.get("circuit_id") != track_id:
		push_error("Benchmark did not load selected circuit")
		_main.free()
		quit(1)
		return
	_driver = (load("res://tests/qa_lap.gd") as Script).new()
	for i in range(40):
		await physics_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	_report["internal_resolution"] = [image.get_width(), image.get_height()]
	if image.get_size() != Vector2i(1920, 1080):
		_report["failures"].append("Internal resolution is not 1920x1080")
	call_deferred("_drive_routes")
	_phase = "warmup"
	var begin := Time.get_ticks_usec()
	while float(Time.get_ticks_usec() - begin) / 1000000.0 < warmup and not _stop:
		await RenderingServer.frame_post_draw
	if _finishing:
		return
	_report["warmup_seconds"] = float(Time.get_ticks_usec() - begin) / 1000000.0
	print("BENCHMARK WARMUP: ", _report["warmup_seconds"], " seconds")
	for mode in range(3):
		_report["camera_segments"].append({"mode": mode, "seconds": 0.0, "frame_times_us": []})
	var rig := _main.get_node("CameraRig")
	_phase = "measurement"
	begin = Time.get_ticks_usec()
	var previous := begin
	var last_position := _car.global_position
	var last_mode: int = -1
	while float(previous - begin) / 1000000.0 < seconds and not _stop:
		var mode := mini(2, floori(float(previous - begin) / 1000000.0 / (seconds / 3.0)))
		if mode != last_mode:
			rig.call("set_mode", mode)
			last_mode = mode
		await RenderingServer.frame_post_draw
		if _finishing:
			return
		var now := Time.get_ticks_usec()
		var interval := now - previous
		_report["camera_segments"][mode]["frame_times_us"].append(interval)
		_report["camera_segments"][mode]["seconds"] += float(interval) / 1000000.0
		_report["distance_m"] += _car.global_position.distance_to(last_position)
		last_position = _car.global_position
		previous = now
		_report["measurement_seconds"] = float(previous - begin) / 1000000.0
	if _finishing:
		return
	_report["measurement_seconds"] = float(previous - begin) / 1000000.0
	_finishing = true
	_stop = true
	_phase = "stopping route"
	_driver.set("stop_requested", true)
	while _driving_active:
		await physics_frame
	await _finish_report(_report["failures"].is_empty() and float(_report["measurement_seconds"]) >= seconds)

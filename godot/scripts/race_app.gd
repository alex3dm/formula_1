class_name RaceApp
extends Node

const Store = preload("res://scripts/race_store.gd")
const RuntimeScene = preload("res://scenes/time_attack.tscn")
const Platform = preload("res://scripts/race_platform.gd")
const TouchControls = preload("res://scripts/race_touch_controls.gd")
const Tracks = preload("res://scripts/race_tracks.gd")

var _store: RefCounted
var _runtime_factory: Callable
var _runtime: Node
var _menu: RaceMenu
var _loaded := false
var _screen := "tracks"
var _selected_track_id := Tracks.DEFAULT_ID
var _active_track_id := ""
var _run_token := 0
var _save_status := "none"
var _active_driver := {}
var _record_before: Variant = null
var _pending := {}
var _comparison := {}
var _save_error := ""
var _load_error := ""
var _confirm_action := ""
var _before_confirm := ""
var _previous_auto_quit := true
var _previous_back_quit := true
var _previous_driving_enabled := true
var _tv_mode := Platform.is_tv()
var _touch_mode := Platform.is_touch()
var _touch_controls: Control
var _touch_preview_configured := false
var _previous_touch_emulation := false
var _previous_mouse_emulation := true
var _previous_scale_aspect := Window.CONTENT_SCALE_ASPECT_IGNORE
var _android_back_notifications := Platform.uses_android_back()
var _pause_origin := ""
var _input_router: Node
var _pending_native_back := false
var _native_back_scheduled := false
var _last_raw_back_frame := -1

func configure(store: RefCounted, runtime_factory: Callable = Callable()) -> void:
	assert(not is_node_ready(),"Configure the application before adding it to the tree")
	_store = store
	_runtime_factory = runtime_factory

func configure_platform(tv_mode: bool, android_back_notifications: bool, touch_mode: bool = false) -> void:
	assert(not is_inside_tree(),"Configure platform before entering the tree")
	_tv_mode = tv_mode
	_touch_mode = touch_mode and not tv_mode
	_android_back_notifications = android_back_notifications

func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_previous_auto_quit = get_tree().auto_accept_quit
	_previous_back_quit = get_tree().quit_on_go_back
	get_tree().auto_accept_quit = false
	get_tree().quit_on_go_back = false
	_input_router = get_node("/root/RaceInputRouter")
	_previous_driving_enabled = _input_router.is_driving_enabled()
	_input_router.install_actions(_tv_mode)
	_input_router.set_driving_enabled(false)
	_menu = get_node("Menu") as RaceMenu
	_menu.configure_tv(_tv_mode)
	_menu.configure_touch(_touch_mode)
	if _touch_mode and not OS.has_feature("android"):
		_touch_preview_configured = true
		_previous_touch_emulation = Input.emulate_touch_from_mouse
		_previous_mouse_emulation = Input.emulate_mouse_from_touch
		_previous_scale_aspect = get_tree().root.content_scale_aspect
		Input.emulate_touch_from_mouse = true
		Input.emulate_mouse_from_touch = true
		get_tree().root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND

func _ready() -> void:
	_menu.track_selected.connect(select_track)
	_menu.track_continue_requested.connect(continue_to_profiles)
	_menu.track_picker_requested.connect(func() -> void: request_leave("tracks"))
	_menu.profile_create_requested.connect(create_profile)
	_menu.profile_selected.connect(select_profile)
	_menu.start_requested.connect(start_race)
	_menu.history_requested.connect(_show_history)
	_menu.repeat_requested.connect(func() -> void: request_leave("restart"))
	_menu.profile_picker_requested.connect(_back_or_profiles)
	_menu.pause_resume_requested.connect(func() -> void: set_paused(false))
	_menu.rescue_requested.connect(rescue_from_pause)
	_menu.restart_requested.connect(func() -> void: request_leave("restart"))
	_menu.retry_save_requested.connect(save_pending_result)
	_menu.retry_load_requested.connect(_load)
	_menu.quit_requested.connect(func() -> void: request_leave("quit"))
	_menu.leave_confirmed.connect(confirm_leave)
	if _tv_mode or _touch_mode or _android_back_notifications:
		var dialog := _menu.get_node("ConfirmDialog") as ConfirmationDialog
		# Native AcceptDialog handles Escape before window_input, so let the
		# application own cancellation as well as the pending native request.
		dialog.dialog_close_on_escape = false
		dialog.window_input.connect(func(event: InputEvent) -> void: _route_back_event(event,dialog))
	Input.joy_connection_changed.connect(_joy_connection_changed)
	if _touch_mode:
		_touch_controls = TouchControls.new()
		_touch_controls.name = "TouchControls"
		_touch_controls.axes_changed.connect(_input_router.set_touch_axes)
		_touch_controls.command_requested.connect(_on_touch_command)
		_input_router.controls_cleared.connect(_touch_controls.reset)
		add_child(_touch_controls)
	if _store == null:
		_store = Store.new()
	_load()

func get_touch_controls() -> Control:
	return _touch_controls

func _sync_touch_context() -> void:
	if not is_instance_valid(_touch_controls):
		return
	var phase: String = str(_runtime.snapshot().phase) if is_instance_valid(_runtime) else ""
	var active := _screen == "race" and phase in ["roll_in","running"]
	_touch_controls.set_context(active,phase == "running")

func _on_touch_command(command: StringName) -> void:
	if _screen != "race" or not is_instance_valid(_runtime) or _runtime.snapshot().phase not in ["roll_in","running"]:
		return
	if command == &"camera_cycle":
		var rig := _runtime.get_node_or_null("World/CameraRig")
		if rig != null:
			rig.cycle_mode()
	elif command == &"race_back":
		handle_back()

func _configure_runtime_presentation() -> void:
	if not is_instance_valid(_runtime):
		return
	var hud := _runtime.get_node_or_null("World/HudLayer/Hud")
	if hud != null:
		hud.set_tv_mode(_tv_mode)
		hud.set_touch_mode(_touch_mode)
	var world := _runtime.get_node_or_null("World")
	if world != null and world.has_method("apply_environment_profile"):
		var environment := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
		if environment != null:
			world.apply_environment_profile(environment.environment,_tv_mode or _touch_mode)

func _load() -> void:
	_input_router.set_driving_enabled(false)
	var opened: Dictionary = _store.open()
	_loaded = opened.ok
	if not opened.ok:
		_show_load_error(opened.error)
	else:
		_load_error = ""
		_render_tracks("История восстановлена из резервной копии." if opened.recovered else "")

func _show_load_error(message: String) -> void:
	_input_router.set_driving_enabled(false)
	_load_error = message
	_screen = "load_error"
	_menu.show_load_error(message)
	_sync_touch_context()

func _error(message: String) -> Dictionary:
	return {"ok":false,"error":message}

func _selected_id() -> String:
	return str(_store.snapshot().last_profile_id) if _store != null else ""

func _driver(id: String, track_id: String = "") -> Dictionary:
	for profile in _store.list_profiles(_selected_track_id if track_id.is_empty() else track_id):
		if profile.id == id:
			return profile
	return {}

func _render_tracks(error: String = "") -> void:
	_input_router.set_driving_enabled(false)
	_screen = "tracks"
	_menu.set_track_context(Tracks.get_track(_selected_track_id))
	_menu.show_tracks(Tracks.all(),_selected_track_id,error)
	_sync_touch_context()

func select_track(track_id: String) -> Dictionary:
	if not _loaded or _screen != "tracks":
		return _error("Сначала вернитесь к выбору трассы.")
	if Tracks.get_track(track_id).is_empty():
		var rejected := _error("Неизвестная трасса.")
		_render_tracks(rejected.error)
		return rejected
	_selected_track_id = track_id
	_render_tracks()
	return {"ok":true}

func continue_to_profiles() -> Dictionary:
	if not _loaded or _screen != "tracks":
		return _error("Сначала выберите трассу.")
	_render_profiles()
	return {"ok":true}

func _render_profiles(error: String = "") -> void:
	_input_router.set_driving_enabled(false)
	_screen = "profiles"
	_menu.set_track_context(Tracks.get_track(_selected_track_id))
	_menu.show_profiles(_store.list_profiles(_selected_track_id),_selected_id(),error)
	_sync_touch_context()

func create_profile(raw_name: String) -> Dictionary:
	if not _loaded or _screen != "profiles":
		return _error("Сначала вернитесь к выбору гонщика.")
	var result: Dictionary = _store.create_profile(raw_name)
	_render_profiles("" if result.ok else result.error)
	_menu.profile_create_finished(result)
	return result

func select_profile(driver_id: String) -> Dictionary:
	if not _loaded or _screen != "profiles":
		return _error("Нельзя менять гонщика во время заезда или несохранённого результата.")
	var selected: Dictionary = _store.select_profile(driver_id)
	_render_profiles("" if selected.ok else selected.error)
	return selected

func start_race() -> Dictionary:
	if not _loaded or _screen != "profiles" or is_instance_valid(_runtime):
		return _error("Начать заезд сейчас нельзя.")
	var profile := _driver(_selected_id())
	if profile.is_empty():
		return _error("Выберите или создайте гонщика.")
	_active_driver = profile.duplicate(true)
	_active_track_id = _selected_track_id
	_run_token += 1
	_record_before = profile.best_ms
	_runtime = _runtime_factory.call() if _runtime_factory.is_valid() else RuntimeScene.instantiate()
	if not is_instance_valid(_runtime) or not _runtime.has_method("configure_track") or not _runtime.has_method("start") or not _runtime.has_signal("finished") or not _runtime.has_signal("state_changed"):
		return _runtime_failed("Неполный механизм загрузки трассы.")
	var configured: Dictionary = _runtime.configure_track(_active_track_id)
	if not configured.ok:
		return _runtime_failed(str(configured.error))
	_runtime.finished.connect(_on_finished.bind(_run_token))
	_runtime.state_changed.connect(_on_runtime_state.bind(_run_token))
	get_node("RuntimeHost").add_child(_runtime)
	_configure_runtime_presentation()
	_screen = "race"
	_menu.get_node("ConfirmDialog").hide()
	_menu.hide()
	_menu.dismiss_touch_keyboard()
	_input_router.set_driving_enabled(true)
	var started: Dictionary = _runtime.start(profile.id)
	if not started.ok:
		return _runtime_failed(str(started.error))
	_sync_touch_context()
	return started

func _runtime_failed(message: String) -> Dictionary:
	_discard_runtime()
	var result := _error("Не удалось загрузить выбранную трассу: "+message)
	_render_tracks(result.error)
	return result

func get_runtime() -> Node:
	return _runtime

func get_state() -> Dictionary:
	return {"screen":_screen,"selected_profile_id":_selected_id(),
		"selected_track_id":_selected_track_id,"active_track_id":_active_track_id,
		"pending_run_id":_pending.get("id",""),"save_status":_save_status,"confirm_action":_confirm_action}

func _on_runtime_state(state: Dictionary, run_token: int) -> void:
	if run_token != _run_token or not is_instance_valid(_runtime) or _active_driver.is_empty() or state.get("track_id") != _active_track_id:
		return
	_sync_touch_context()
	var hud := _runtime.get_node_or_null("World/HudLayer/Hud")
	if hud != null:
		hud.call("set_race_state",state,str(_active_driver.name),_record_before)

func _on_finished(result: Dictionary, run_token: int) -> void:
	if run_token != _run_token or _screen != "race" or not _pending.is_empty() or _active_track_id.is_empty() or result.get("track_id") != _active_track_id or result.get("driver_id") != _active_driver.get("id"):
		return
	var times: Array[int] = []
	if result.get("lap_times_ms") is Array:
		for value in result.lap_times_ms:
			if not value is int or value <= 0:
				return
			times.append(value)
	var made: Dictionary = _store.make_run(str(_active_driver.id),times,_active_track_id)
	if not made.ok:
		_show_load_error("Не удалось подготовить результат: "+str(made.error))
		return
	_pending = made.run
	_comparison = _store.comparison(_pending)
	_save_status = "pending"
	_screen = "results"
	save_pending_result()

func _render_result() -> void:
	_input_router.set_driving_enabled(false)
	_screen = "results"
	_menu.set_track_context(Tracks.get_track(str(_pending.track_id)))
	_menu.show_result(_driver(str(_pending.driver_id),str(_pending.track_id)),_pending,_comparison,_save_status == "saved",_save_error)
	_sync_touch_context()

func save_pending_result() -> Dictionary:
	if _pending.is_empty():
		return _error("Нет завершённого заезда для записи.")
	if _save_status == "saved":
		return {"ok":true,"run":_pending.duplicate(true)}
	var written: Dictionary = _store.save_run(_pending)
	_save_status = "saved" if written.ok else "failed"
	_save_error = "" if written.ok else "Не удалось сохранить: "+str(written.error)
	_render_result()
	return written

func _show_history() -> void:
	if not _loaded or _is_active():
		return
	var id: String = _pending.driver_id if not _pending.is_empty() else _selected_id()
	var track_id: String = _pending.track_id if not _pending.is_empty() else _selected_track_id
	var profile := _driver(id,track_id)
	if profile.is_empty():
		return
	_screen = "history"
	_input_router.set_driving_enabled(false)
	_menu.set_track_context(Tracks.get_track(track_id))
	_menu.show_history(profile,_store.history(id,track_id))
	_menu.get_control("HistoryPage/BackButton").text = "← К результату" if not _pending.is_empty() else "← К профилю"
	_sync_touch_context()

func _back_or_profiles() -> void:
	if _screen == "history" and not _pending.is_empty():
		_render_result()
	else:
		request_leave("profiles")

func _is_active() -> bool:
	return is_instance_valid(_runtime) and _runtime.snapshot().phase in ["running","roll_in","paused"]

func set_paused(paused: bool) -> void:
	if not is_instance_valid(_runtime) or _screen not in ["race","pause"]:
		return
	if paused and _screen == "pause":
		_input_router.clear_held()
		return
	if paused:
		_pause_origin = str(_runtime.snapshot().phase)
	_input_router.set_driving_enabled(not paused)
	_runtime.set_paused(paused)
	get_tree().paused = paused
	_screen = "pause" if paused else "race"
	if paused:
		_menu.show_pause(_pause_origin == "running")
	else:
		_menu.hide()
	_sync_touch_context()

func rescue_from_pause() -> Dictionary:
	if _screen != "pause" or _pause_origin != "running" or not is_instance_valid(_runtime):
		return _error("Возврат на трассу доступен из паузы после старта круга.")
	set_paused(false)
	_runtime.request_rescue()
	return {"ok":true}

func request_leave(action: String) -> void:
	if action not in ["restart","profiles","tracks","quit"] or not _confirm_action.is_empty() or (not _loaded and action != "quit"):
		return
	var unsaved := not _pending.is_empty() and _save_status != "saved"
	if _is_active() or unsaved or (action == "quit" and (_screen == "tracks" or _tv_mode or _touch_mode)):
		_before_confirm = _screen
		if _is_active():
			set_paused(true)
		_confirm_action = action
		_screen = "confirm"
		_input_router.set_driving_enabled(false)
		var message := "Результат ещё не сохранён. Продолжить и потерять только этот заезд?" if unsaved else ("Заезд не завершён. Прервать его без сохранения?" if _is_active() else "Выйти из игры?")
		_menu.show_confirmation(message)
		_sync_touch_context()
	else:
		_execute_leave(action)

func confirm_leave(accepted: bool) -> void:
	if _confirm_action.is_empty():
		return
	var action := _confirm_action
	_confirm_action = ""
	_menu.get_node("ConfirmDialog").hide()
	if accepted:
		_execute_leave(action)
	elif _before_confirm in ["race","pause"]:
		_screen = "pause"
		_menu.show_pause(_pause_origin == "running")
	elif _before_confirm == "history":
		_show_history()
	elif _before_confirm == "load_error":
		_show_load_error(_load_error)
	elif _before_confirm == "tracks":
		_render_tracks()
	elif not _pending.is_empty():
		_render_result()
	else:
		_render_profiles()
	_sync_touch_context()

func _discard_runtime() -> void:
	_input_router.set_driving_enabled(false)
	_pause_origin = ""
	get_tree().paused = false
	# Invalidate before cancel: runtimes can emit callbacks synchronously there.
	_run_token += 1
	_active_driver = {}
	_active_track_id = ""
	_record_before = null
	var runtime := _runtime
	_runtime = null
	if is_instance_valid(runtime):
		if runtime.is_inside_tree():
			runtime.cancel()
		if runtime.get_parent() != null:
			runtime.get_parent().remove_child(runtime)
		# Release the heavy world now, before a restart can create the next one.
		runtime.free()
	_sync_touch_context()

func _execute_leave(action: String) -> void:
	_discard_runtime()
	_pending = {}
	_comparison = {}
	_save_status = "none"
	_save_error = ""
	if action == "quit":
		get_tree().quit()
		return
	if action == "tracks":
		_render_tracks()
		return
	_render_profiles()
	if action == "restart":
		start_race()

func handle_back() -> void:
	if _touch_mode and _menu.dismiss_touch_keyboard():
		return
	elif _screen == "confirm":
		confirm_leave(false)
	elif _menu.close_top_layer():
		return
	elif _screen in ["race","pause"]:
		set_paused(_screen == "race")
	elif _screen == "history":
		_back_or_profiles()
	elif _screen == "results":
		request_leave("profiles")
	elif _screen == "profiles":
		request_leave("tracks")
	elif _screen == "tracks" or (_screen == "load_error" and (_tv_mode or _touch_mode)):
		request_leave("quit")

func _route_back_event(event: InputEvent, source_viewport: Viewport) -> void:
	if not is_node_ready() or not InputMap.event_is_action(event,&"race_back"):
		return
	_pending_native_back = false
	_last_raw_back_frame = Engine.get_process_frames()
	if _input_router.accept_once(event,&"race_back"):
		handle_back()
	source_viewport.set_input_as_handled()

func _input(event: InputEvent) -> void:
	if _tv_mode or _touch_mode or _android_back_notifications:
		_route_back_event(event,get_viewport())

func _unhandled_key_input(event: InputEvent) -> void:
	_route_back_event(event,get_viewport())

func _queue_native_back() -> void:
	if _input_router.is_action_down(&"race_back") or _last_raw_back_frame == Engine.get_process_frames():
		return
	_pending_native_back = true
	if not _native_back_scheduled:
		_native_back_scheduled = true
		_flush_native_back.call_deferred()

func _flush_native_back() -> void:
	_native_back_scheduled = false
	if not _pending_native_back:
		return
	_pending_native_back = false
	if not _input_router.is_action_down(&"race_back") and _last_raw_back_frame != Engine.get_process_frames():
		handle_back()

func _suspend() -> void:
	_pending_native_back = false
	_input_router.clear_held()
	if is_instance_valid(_runtime):
		var car: Node = _runtime.get_vehicle()
		if car != null:
			car.set_controls(0,0)
	if _screen in ["race","pause"]:
		set_paused(true)

func _joy_connection_changed(_device: int, connected: bool) -> void:
	if not _tv_mode:
		return
	if connected:
		_input_router.clear_held()
	else:
		_suspend()

func _notification(what: int) -> void:
	if not is_node_ready():
		return
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_leave("quit")
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST and _android_back_notifications:
		_queue_native_back()
	elif what in [NOTIFICATION_APPLICATION_FOCUS_OUT,NOTIFICATION_APPLICATION_PAUSED] and (_tv_mode or _touch_mode or _android_back_notifications):
		_suspend()

func _exit_tree() -> void:
	if is_instance_valid(_touch_controls):
		_touch_controls.reset()
	if _touch_preview_configured:
		Input.emulate_touch_from_mouse = _previous_touch_emulation
		Input.emulate_mouse_from_touch = _previous_mouse_emulation
		get_tree().root.content_scale_aspect = _previous_scale_aspect
	if _store != null:
		_store.close()
	get_tree().paused = false
	get_tree().auto_accept_quit = _previous_auto_quit
	get_tree().quit_on_go_back = _previous_back_quit
	if is_instance_valid(_input_router):
		_input_router.set_driving_enabled(_previous_driving_enabled)

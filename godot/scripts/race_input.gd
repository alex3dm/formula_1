class_name RaceInput
extends Node

const Platform = preload("res://scripts/race_platform.gd")
const DRIVE := [&"vehicle_accelerate",&"vehicle_brake_reverse",&"vehicle_left",&"vehicle_right",&"vehicle_reset"]
const DESKTOP := {"vehicle_accelerate":KEY_W,"vehicle_brake_reverse":KEY_S,
	"vehicle_left":KEY_A,"vehicle_right":KEY_D,"vehicle_reset":KEY_R,
	"camera_top":KEY_1,"camera_chase":KEY_2,"camera_cockpit":KEY_3,"camera_cycle":KEY_TAB,
	"race_back":KEY_ESCAPE}

signal controls_cleared()

var _driving_enabled := true
var _touch_axes := Vector2.ZERO
var _tv_events: Array[Dictionary] = []
var _down: Dictionary = {}
var _claimed: Dictionary = {}
var _observed: Dictionary = {}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	install_actions(Platform.is_tv())
	Input.joy_connection_changed.connect(_joy_connection_changed)

func _add(action: StringName, event: InputEvent, tv: bool = false) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	if not InputMap.action_has_event(action,event):
		InputMap.action_add_event(action,event)
		if tv:
			_tv_events.append({"action":action,"event":event})

func _key(action: StringName, code: int, physical: bool, tv: bool = false) -> void:
	var event := InputEventKey.new()
	if physical:
		event.physical_keycode = code
	else:
		event.keycode = code
	_add(action,event,tv)

func _joy(action: StringName, code: int) -> void:
	var event := InputEventJoypadButton.new()
	event.device = -1
	event.button_index = code
	_add(action,event,true)

func install_actions(tv_mode: bool) -> void:
	clear_held()
	for binding in _tv_events:
		if InputMap.has_action(binding.action):
			InputMap.action_erase_event(binding.action,binding.event)
	_tv_events.clear()
	for action in DESKTOP:
		_key(action,DESKTOP[action],true)
	# Back is a logical OS key on mobile, not a keyboard-layout position.
	_key(&"race_back",KEY_ESCAPE,false)
	if not tv_mode:
		return
	var directions := {"vehicle_accelerate":[KEY_UP,JOY_BUTTON_DPAD_UP,"ui_up"],
		"vehicle_brake_reverse":[KEY_DOWN,JOY_BUTTON_DPAD_DOWN,"ui_down"],
		"vehicle_left":[KEY_LEFT,JOY_BUTTON_DPAD_LEFT,"ui_left"],
		"vehicle_right":[KEY_RIGHT,JOY_BUTTON_DPAD_RIGHT,"ui_right"]}
	for action in directions:
		var values: Array = directions[action]
		for target in [action,values[2]]:
			_key(target,values[0],false,true)
			_joy(target,values[1])
	for action in [&"ui_accept",&"camera_cycle"]:
		_key(action,KEY_ENTER,false,true)
		_key(action,KEY_KP_ENTER,false,true)
		_joy(action,JOY_BUTTON_A)
	for action in [&"ui_cancel",&"race_back"]:
		_key(action,KEY_ESCAPE,false,true)
		_joy(action,JOY_BUTTON_B)
		_joy(action,JOY_BUTTON_BACK)

func is_driving_enabled() -> bool:
	return _driving_enabled

func set_driving_enabled(enabled: bool) -> void:
	clear_held()
	_driving_enabled = enabled

func clear_held() -> void:
	for source in _down.values():
		source.blocked = true
	for action in DRIVE:
		if InputMap.has_action(action):
			Input.action_release(action)
	clear_touch_axes()
	controls_cleared.emit()

func set_touch_axes(axes: Vector2) -> void:
	_touch_axes = Vector2(clampf(axes.x,-1,1),clampf(axes.y,-1,1)) if _driving_enabled and axes.is_finite() else Vector2.ZERO

func clear_touch_axes() -> void:
	_touch_axes = Vector2.ZERO

func _source(event: InputEvent) -> String:
	if event is InputEventKey:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		return "k:%d:%d" % [event.device,code]
	if event is InputEventJoypadButton:
		return "j:%d:%d" % [event.device,event.button_index]
	if event is InputEventAction:
		return "a:%d:%s" % [event.device,event.action]
	return ""

func _actions(event: InputEvent) -> Array[StringName]:
	var actions: Array[StringName] = []
	for action in InputMap.get_actions():
		if InputMap.event_is_action(event,action):
			actions.append(action)
	return actions

func _observe(event: InputEvent) -> bool:
	var source := _source(event)
	if source.is_empty():
		return false
	var previous: Dictionary = _observed.get(source,{})
	if previous.get("id",0) == event.get_instance_id() and previous.get("pressed") == event.is_pressed() and previous.get("echo") == event.is_echo():
		return bool(previous.fresh)
	var observation := {"id":event.get_instance_id(),"pressed":event.is_pressed(),"echo":event.is_echo(),"fresh":false}
	_observed[source] = observation
	if not event.is_pressed():
		_down.erase(source)
		_claimed.erase(source)
		return false
	var actions := _actions(event)
	var held: Dictionary = _down.get(source,{})
	var fresh := not event.is_echo() and (held.is_empty() or (event is InputEventKey and bool(held.get("blocked",false))))
	if fresh:
		_down[source] = {"actions":actions,"blocked":false,"device":event.device}
		_claimed.erase(source)
	elif held.is_empty():
		# An orphan echo after suspend is not a new press.
		_down[source] = {"actions":actions,"blocked":true,"device":event.device}
	observation.fresh = fresh
	return fresh

func _input(event: InputEvent) -> void:
	var fresh := _observe(event)
	if event.is_pressed() and not fresh:
		var actions := _actions(event)
		for action in [&"ui_accept",&"ui_cancel",&"race_back"]:
			if action in actions:
				get_viewport().set_input_as_handled()
				break

func accept_once(event: InputEvent, action: StringName) -> bool:
	if not InputMap.has_action(action) or not InputMap.event_is_action(event,action):
		return false
	# Early app/subwindow input can be consumed before the autoload's _input.
	# Observe both edges here too; observations are idempotent per event.
	_observe(event)
	if not event.is_pressed() or event.is_echo():
		return false
	var source := _source(event)
	if source.is_empty():
		return false
	# Also supports a direct callback invocation (desktop compatibility callers).
	if not _down.has(source):
		_down[source] = {"actions":_actions(event),"blocked":false,"device":event.device}
	if _down[source].blocked:
		return false
	var claimed: Array = _claimed.get(source,[])
	if action in claimed:
		return false
	claimed.append(action)
	_claimed[source] = claimed
	return true

func is_action_down(action: StringName) -> bool:
	for source in _down.values():
		if action in source.actions:
			return true
	return false

func _strength(action: StringName) -> float:
	var tracked := false
	for source in _down.values():
		if action in source.actions:
			tracked = true
			if not source.blocked:
				return 1.0
	# Preserve Input.action_press and custom analog bindings without allowing
	# a still-held, blocked raw source to reassert itself through InputMap.
	return 0.0 if tracked else Input.get_action_strength(action)

func driving_axes() -> Vector2:
	if not _driving_enabled:
		return Vector2.ZERO
	return Vector2(clampf(_strength(&"vehicle_accelerate")-_strength(&"vehicle_brake_reverse")+_touch_axes.x,-1,1),
		clampf(_strength(&"vehicle_right")-_strength(&"vehicle_left")+_touch_axes.y,-1,1))

func _joy_connection_changed(device: int, _connected: bool) -> void:
	for source in _down.keys():
		if str(source).begins_with("j:") and int(_down[source].device) == device:
			for action in _down[source].actions:
				if action in DRIVE:
					Input.action_release(action)
			_down.erase(source)
			_claimed.erase(source)
	for source in _observed.keys():
		if str(source).begins_with("j:%d:" % device):
			_observed.erase(source)

extends RefCounted

static func key(code: int, pressed: bool, echo: bool = false, physical: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	if physical:
		event.physical_keycode = code
	else:
		event.keycode = code
	event.pressed = pressed
	event.echo = echo
	return event

static func joy(button: int, pressed: bool, device: int = 0) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = pressed
	event.device = device
	return event

static func send(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()

static func tap_key(tree: SceneTree, code: int) -> void:
	send(key(code,true))
	await tree.process_frame
	send(key(code,false))
	await tree.process_frame

static func tap_joy(tree: SceneTree, button: int) -> void:
	send(joy(button,true))
	await tree.process_frame
	send(joy(button,false))
	await tree.process_frame

static func save_bindings() -> Dictionary:
	var saved := {}
	for action in InputMap.get_actions():
		saved[action] = {"deadzone":InputMap.action_get_deadzone(action),"events":InputMap.action_get_events(action)}
	return saved

static func restore_bindings(saved: Dictionary) -> void:
	for action in InputMap.get_actions():
		Input.action_release(action)
		InputMap.erase_action(action)
	for action in saved:
		InputMap.add_action(action,saved[action].deadzone)
		for event in saved[action].events:
			InputMap.action_add_event(action,event)

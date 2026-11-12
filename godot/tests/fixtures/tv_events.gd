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

static func navigate(tree: SceneTree, target: Control) -> bool:
	var start := tree.root.gui_get_focus_owner()
	if start == null or target == null:
		return false
	var paths: Dictionary = {start:[]}
	var queue: Array[Control] = [start]
	var directions := {"left":KEY_LEFT,"right":KEY_RIGHT,"top":KEY_UP,"bottom":KEY_DOWN}
	while not queue.is_empty() and not paths.has(target):
		var control: Control = queue.pop_front()
		for direction in directions:
			var path: NodePath = control.get("focus_neighbor_"+direction)
			var neighbor := control.get_node_or_null(path) as Control if not path.is_empty() else null
			if neighbor == null or paths.has(neighbor) or not neighbor.is_visible_in_tree():
				continue
			var route: Array = paths[control].duplicate()
			route.append(directions[direction])
			paths[neighbor] = route
			queue.append(neighbor)
	if not paths.has(target):
		return false
	for code in paths[target]:
		await tap_key(tree,code)
	return tree.root.gui_get_focus_owner() == target

extends RefCounted

static var _positions: Dictionary = {}

static func touch(index: int, position: Vector2, pressed: bool, canceled: bool = false) -> InputEventScreenTouch:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = position
	event.pressed = pressed
	event.canceled = canceled
	return event

static func drag(index: int, position: Vector2) -> InputEventScreenDrag:
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = position
	return event

static func send(event: InputEvent) -> void:
	var dispatched: InputEvent = event.duplicate()
	if event is InputEventScreenTouch or event is InputEventScreenDrag or event is InputEventMouse:
		var tree := Engine.get_main_loop() as SceneTree
		var transform := tree.root.get_screen_transform()
		dispatched.position = transform*event.position
		if event is InputEventMouse:
			dispatched.global_position = dispatched.position
		if event is InputEventScreenTouch:
			if event.pressed and not event.canceled:
				_positions[event.index] = event.position
			else:
				_positions.erase(event.index)
		elif event is InputEventScreenDrag:
			dispatched.relative = transform.basis_xform(event.position-(_positions.get(event.index,event.position) as Vector2))
			_positions[event.index] = event.position
	Input.parse_input_event(dispatched)
	Input.flush_buffered_events()

static func tap(tree: SceneTree, position: Vector2, index: int = 0) -> void:
	send(touch(index,position,true))
	await tree.process_frame
	send(touch(index,position,false))
	await tree.process_frame

static func type_text(tree: SceneTree, text: String) -> void:
	for index in range(text.length()):
		var event := InputEventKey.new()
		event.unicode = text.unicode_at(index)
		event.pressed = true
		send(event)
		event = event.duplicate()
		event.pressed = false
		send(event)
	await tree.process_frame

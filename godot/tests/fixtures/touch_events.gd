extends RefCounted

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
	Input.parse_input_event(event)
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

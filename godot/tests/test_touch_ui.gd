extends RefCounted

const Events = preload("res://tests/fixtures/touch_events.gd")

func _layout() -> Script:
	return load("res://scripts/race_touch_layout.gd")

func test_screen_canvas_transform_and_invalid_metrics(_tree: SceneTree, t: RefCounted) -> void:
	var layout := _layout()
	var viewport_rect := Rect2(0,0,1280,720)
	var transform := Transform2D(Vector2(2,0),Vector2(0,2),Vector2(40,60))
	var safe: Rect2 = layout.screen_rect_to_canvas(Rect2(104,92,2432,1376),transform,viewport_rect)
	t.expect(safe.is_equal_approx(Rect2(32,16,1216,688)),"inverse screen transform")
	var metrics: Dictionary = layout.make_metrics(viewport_rect,Rect2(),0)
	t.expect(metrics.safe_rect == viewport_rect,"empty safe area fallback")
	metrics = layout.make_metrics(viewport_rect,Rect2(5000,5000,100,100),INF)
	t.expect(metrics.safe_rect == viewport_rect and metrics.content_rect == viewport_rect,"invalid external area/IME")
	t.expect(layout.screen_rect_to_canvas(Rect2(20,20,100,100),Transform2D(Vector2.ZERO,Vector2.ZERO,Vector2.ZERO),viewport_rect) == viewport_rect,"singular transform fallback")

func test_ime_resize_does_not_subtract_twice(_tree: SceneTree, t: RefCounted) -> void:
	var layout := _layout()
	var keyboard := Rect2(0,480,1280,240)
	t.expect(layout.keyboard_overlap_height(keyboard,Transform2D.IDENTITY,Rect2(0,0,1280,480)) == 0,"adjustResize already excludes keyboard")
	t.expect(layout.keyboard_overlap_height(keyboard,Transform2D.IDENTITY,Rect2(0,0,1280,720)) == 240,"actual keyboard overlap")
	var full: Dictionary = layout.make_metrics(Rect2(0,0,1280,720),Rect2(),0)
	var ime: Dictionary = layout.make_metrics(Rect2(0,0,1280,720),Rect2(),240)
	t.expect(ime.content_rect == Rect2(0,0,1280,480) and ime.scale == full.scale,"IME clips content, not target scale")

func test_controls_fit_three_aspects_and_cutouts(tree: SceneTree, t: RefCounted) -> void:
	var layout := _layout()
	var hud := (load("res://scenes/hud.tscn") as PackedScene).instantiate() as Control
	tree.root.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	for size in [Vector2(1280,720),Vector2(1600,720),Vector2(960,720)]:
		for inset in [0.0,24.0]:
			var safe := Rect2(Vector2(inset,inset),size-Vector2.ONE*inset*2)
			var metrics: Dictionary = layout.make_metrics(Rect2(Vector2.ZERO,size),safe,0)
			var zones: Dictionary = layout.zones(metrics.safe_rect)
			for role in zones:
				var rect: Rect2 = zones[role]
				t.expect(safe.grow(0.01).encloses(rect),"safe target "+str(role)+" "+str(size))
				t.expect(rect.size.x/metrics.scale >= 95.99 and rect.size.y/metrics.scale >= 95.99,"96-reference targets")
				for other in zones:
					if other != role:
						t.expect(not rect.intersects(zones[other]),"touch targets disjoint")
			hud.size = size
			layout.apply_hud(hud,metrics)
			for path in ["Title","SpeedLabel","RacePanel","RaceStats","Attribution","EstimateNotice","ControlsLabel"]:
				var item := hud.get_node(path) as Control
				t.expect(safe.grow(1).encloses(item.get_global_rect()),"safe HUD "+path)
				for rect: Rect2 in zones.values():
					t.expect(not item.get_global_rect().intersects(rect),"HUD outside touch zones "+path)
	hud.free()

func _controls(tree: SceneTree) -> Dictionary:
	var layout := _layout()
	var box: Array[Dictionary] = [layout.make_metrics(Rect2(0,0,1280,720),Rect2(),0)]
	var script: Script = load("res://scripts/race_touch_controls.gd")
	var control: Control = script.new()
	control.configure(func() -> Dictionary: return box[0])
	var axes: Array[Vector2] = []
	var commands: Array[StringName] = []
	control.connect("axes_changed",func(value: Vector2) -> void: axes.append(value))
	control.connect("command_requested",func(value: StringName) -> void: commands.append(value))
	tree.root.add_child(control)
	control.set_context(true,true)
	return {"control":control,"box":box,"axes":axes,"commands":commands}

func test_controls_emit_independent_axes_and_reset(tree: SceneTree, t: RefCounted) -> void:
	var fixture := _controls(tree)
	var control: Control = fixture.control
	var zones: Dictionary = control.get_zones()
	Events.send(Events.touch(0,zones[&"accelerate"].get_center(),true))
	var center: Vector2 = zones[&"steer"].get_center()
	Events.send(Events.touch(1,center+Vector2(45.92,0),true))
	t.expect(fixture.axes[-1].is_equal_approx(Vector2(1,0.5)),"UI emits gas + fractional steer")
	control.set_context(true,true)
	control.set_layout_metrics(fixture.box[0])
	await tree.process_frame
	t.expect(fixture.axes[-1].is_equal_approx(Vector2(1,0.5)),"unchanged geometry/context preserves hold")
	Events.send(Events.touch(0,zones[&"accelerate"].get_center(),false))
	t.expect(fixture.axes[-1].is_equal_approx(Vector2(0,0.5)),"one release leaves steering")
	control.reset()
	Events.send(Events.drag(1,center+Vector2(60,0)))
	t.expect(fixture.axes[-1] == Vector2.ZERO,"reset blocks stale drag")
	Events.send(Events.touch(1,center+Vector2(60,0),false))
	Events.send(Events.touch(1,center+Vector2(45.92,0),true))
	fixture.box[0] = _layout().make_metrics(Rect2(0,0,1280,720),Rect2(24,24,1232,672),0)
	for frame in range(2):
		await tree.process_frame
	t.expect(fixture.axes[-1] == Vector2.ZERO,"safe-area change resets capture")
	Events.send(Events.drag(1,center))
	t.expect(fixture.axes[-1] == Vector2.ZERO,"old index remains blocked")
	control.free()
	t.expect(fixture.axes[-1] == Vector2.ZERO,"removal emits neutral")
	# Reset/removal clears game ownership, not Godot's physical pointer.
	Events.send(Events.touch(1,center,false,true))

func _mouse(position: Vector2, pressed: bool, emulated: bool) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = position
	event.pressed = pressed
	event.device = InputEvent.DEVICE_ID_EMULATION if emulated else 0
	return event

func test_emulated_mouse_cannot_duplicate_or_click_through(tree: SceneTree, t: RefCounted) -> void:
	var button := Button.new()
	var pressed := [0]
	button.pressed.connect(func() -> void: pressed[0] += 1)
	tree.root.add_child(button)
	var fixture := _controls(tree)
	var control: Control = fixture.control
	var rect: Rect2 = control.get_zones()[&"camera"]
	button.position = rect.position
	button.size = rect.size
	control.connect("command_requested",func(_command: StringName) -> void: control.set_context(false,false))
	await tree.process_frame
	Events.send(Events.touch(0,rect.get_center(),true))
	Events.send(Events.touch(0,rect.get_center(),false))
	Events.send(_mouse(rect.get_center(),true,true))
	Events.send(_mouse(rect.get_center(),false,true))
	t.expect(fixture.commands == [&"camera_cycle"] and pressed[0] == 0,"one command, no release click-through")
	await tree.process_frame
	Events.send(_mouse(rect.get_center(),true,true))
	Events.send(_mouse(rect.get_center(),false,true))
	t.expect(pressed[0] == 0,"quarantine survives hidden layer for next frame")
	for frame in range(3):
		await tree.process_frame
	Events.send(_mouse(rect.get_center(),true,false))
	Events.send(_mouse(rect.get_center(),false,false))
	t.expect(pressed[0] == 1,"real mouse still works")
	control.free()
	button.free()

func run(tree: SceneTree, t: RefCounted) -> void:
	var present := ResourceLoader.exists("res://scripts/race_touch_layout.gd") and ResourceLoader.exists("res://scripts/race_touch_controls.gd")
	t.expect(present,"touch UI and geometry exist")
	if not present:
		return
	test_screen_canvas_transform_and_invalid_metrics(tree,t)
	test_ime_resize_does_not_subtract_twice(tree,t)
	test_controls_fit_three_aspects_and_cutouts(tree,t)
	await test_controls_emit_independent_axes_and_reset(tree,t)
	await test_emulated_mouse_cannot_duplicate_or_click_through(tree,t)

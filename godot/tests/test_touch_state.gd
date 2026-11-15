extends RefCounted

const Events = preload("res://tests/fixtures/touch_events.gd")
const ZONES := {&"steer":Rect2(0,100,240,160),&"accelerate":Rect2(800,120,120,160),
	&"brake":Rect2(650,120,120,160),&"camera":Rect2(800,0,96,96),&"pause":Rect2(920,0,96,96)}

func _state() -> RefCounted:
	var script: Script = load("res://scripts/race_touch_state.gd")
	var state: RefCounted = script.new()
	state.configure(ZONES,Vector2(120,180),100.0)
	state.set_driving_enabled(true)
	return state

func test_analog_deadzone_linear_clamp_and_vertical_independence(_tree: SceneTree, t: RefCounted) -> void:
	var state := _state()
	state.process_event(Events.touch(3,Vector2(120,180),true))
	for example in [[Vector2(132,220),0.0],[Vector2(176,220),0.5],[Vector2(64,0),-0.5],
		[Vector2(400,220),1.0],[Vector2(-400,-200),-1.0]]:
		state.process_event(Events.drag(3,example[0]))
		t.expect(is_equal_approx(state.axes().y,example[1]),"analog position "+str(example))
		t.expect(state.axes().x == 0,"vertical is not a pedal")
	state.process_event(Events.touch(3,Vector2(-400,220),false))
	t.expect(state.axes() == Vector2.ZERO,"stick release centers")

func test_multitouch_roles_and_release(_tree: SceneTree, t: RefCounted) -> void:
	var state := _state()
	state.process_event(Events.touch(0,Vector2(850,180),true))
	state.process_event(Events.touch(1,Vector2(176,180),true))
	t.expect(state.axes().is_equal_approx(Vector2(1,0.5)),"independent gas and steer")
	state.process_event(Events.touch(2,Vector2(700,180),true))
	t.expect(state.axes().is_equal_approx(Vector2(0,0.5)),"gas and brake neutralize")
	state.process_event(Events.touch(2,Vector2(700,180),false,true))
	t.expect(state.axes().is_equal_approx(Vector2(1,0.5)),"cancel releases only owner")
	state.process_event(Events.drag(0,Vector2(700,180)))
	t.expect(state.axes().x == 1 and state.owner(&"brake") == -1,"pedal drag does not transfer")
	state.process_event(Events.touch(4,Vector2(850,180),true))
	state.process_event(Events.touch(0,Vector2(850,180),false))
	t.expect(state.axes().is_equal_approx(Vector2(0,0.5)),"ignored finger cannot inherit gas")
	state.process_event(Events.drag(4,Vector2(850,180)))
	t.expect(state.axes().x == 0,"ignored held finger remains ignored")
	state.process_event(Events.touch(5,Vector2(500,500),true))
	state.process_event(Events.drag(5,Vector2(850,180)))
	t.expect(state.axes().x == 0,"outside down cannot become a pedal")

func test_command_release_inside_once(_tree: SceneTree, t: RefCounted) -> void:
	var state := _state()
	state.set_driving_enabled(false)
	t.expect(state.process_event(Events.touch(0,Vector2(850,180),true)).axes == Vector2.ZERO,"roll-in pedals disabled")
	t.expect(state.process_event(Events.touch(1,Vector2(840,40),true)).command == &"","camera waits for release")
	t.expect(state.process_event(Events.touch(1,Vector2(840,40),false)).command == &"camera_cycle","camera release command")
	t.expect(state.process_event(Events.touch(1,Vector2(840,40),false)).command == &"","no duplicate release")
	state.process_event(Events.touch(2,Vector2(950,40),true))
	state.process_event(Events.drag(2,Vector2(400,400)))
	state.process_event(Events.drag(2,Vector2(950,40)))
	t.expect(state.process_event(Events.touch(2,Vector2(950,40),false)).command == &"","leaving cancels command permanently")
	state.process_event(Events.touch(2,Vector2(950,40),true))
	t.expect(state.process_event(Events.touch(2,Vector2(950,40),false,true)).command == &"","canceled pause never activates")
	state.process_event(Events.touch(2,Vector2(950,40),true))
	t.expect(state.process_event(Events.touch(2,Vector2(950,40),false)).command == &"race_back","fresh pause still works")

func test_reset_then_reused_index_requires_new_down(_tree: SceneTree, t: RefCounted) -> void:
	var state := _state()
	state.process_event(Events.touch(3,Vector2(176,180),true))
	state.reset()
	state.process_event(Events.drag(3,Vector2(176,180)))
	t.expect(state.axes() == Vector2.ZERO,"old drag cannot revive")
	state.process_event(Events.touch(3,Vector2(176,180),false))
	state.process_event(Events.touch(3,Vector2(176,180),true))
	t.expect(is_equal_approx(state.axes().y,0.5),"reused index accepts new down")
	state.set_driving_enabled(false)
	state.set_driving_enabled(true)
	state.process_event(Events.drag(3,Vector2(176,180)))
	t.expect(state.axes() == Vector2.ZERO,"phase boundary requires fresh touch")
	state.process_event(Events.touch(3,Vector2(850,180),true))
	state.configure(ZONES,Vector2(120,180),100)
	state.process_event(Events.drag(3,Vector2(850,180)))
	t.expect(state.axes() == Vector2.ZERO,"geometry reset forgets owner")

func test_invalid_geometry_and_positions_are_neutral(_tree: SceneTree, t: RefCounted) -> void:
	var state := _state()
	state.process_event(Events.touch(0,Vector2(NAN,180),true))
	t.expect(state.axes() == Vector2.ZERO,"nonfinite down ignored")
	state.process_event(Events.touch(-1,Vector2(850,180),true))
	t.expect(state.axes() == Vector2.ZERO,"negative index cannot own")
	state.configure(ZONES,Vector2(120,180),0)
	state.process_event(Events.touch(0,Vector2(850,180),true))
	t.expect(state.axes() == Vector2.ZERO,"invalid geometry cannot drive")

func run(tree: SceneTree, t: RefCounted) -> void:
	t.expect(ResourceLoader.exists("res://scripts/race_touch_state.gd"),"multitouch state exists")
	if not ResourceLoader.exists("res://scripts/race_touch_state.gd"):
		return
	test_analog_deadzone_linear_clamp_and_vertical_independence(tree,t)
	test_multitouch_roles_and_release(tree,t)
	test_command_release_inside_once(tree,t)
	test_reset_then_reused_index_requires_new_down(tree,t)
	test_invalid_geometry_and_positions_are_neutral(tree,t)

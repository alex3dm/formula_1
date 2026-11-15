extends RefCounted

const Events = preload("res://tests/fixtures/tv_events.gd")

func test_platform_mode_priority(_tree: SceneTree, t: RefCounted) -> void:
	var platform: Script = load("res://scripts/race_platform.gd")
	t.expect(platform.has_method("resolve_mode"),"explicit touch platform resolver exists")
	if not platform.has_method("resolve_mode"):
		return
	for example in [
		[false,false,[],&"desktop"],
		[false,true,[],&"touch"],
		[false,false,["--touch-preview"],&"touch"],
		[true,false,[],&"tv"],
		[true,true,["--touch-preview"],&"tv"],
		[false,true,["--tv-preview"],&"tv"],
	]:
		t.expect(platform.call("resolve_mode",example[0],example[1],PackedStringArray(example[2])) == example[3],"input mode "+str(example))

func test_touch_axes_sum_clamp_and_independent_release(_tree: SceneTree, t: RefCounted, router: Node) -> void:
	router.set_driving_enabled(true)
	Input.action_press("vehicle_accelerate",0.9)
	router.set_touch_axes(Vector2(0.25,0.5))
	t.expect(router.driving_axes().is_equal_approx(Vector2(1,0.5)),"sum and clamp")
	router.clear_touch_axes()
	t.expect(router.driving_axes().is_equal_approx(Vector2(0.9,0)),"touch release leaves programmatic axis")
	Input.action_release("vehicle_accelerate")
	Events.send(Events.key(KEY_S,true,false,true))
	router.set_touch_axes(Vector2(0.8,-0.25))
	t.expect(router.driving_axes().is_equal_approx(Vector2(-0.2,-0.25)),"opposite raw input combines")
	Events.send(Events.key(KEY_S,false,false,true))
	t.expect(router.driving_axes().is_equal_approx(Vector2(0.8,-0.25)),"raw release leaves touch")
	router.clear_touch_axes()
	t.expect(router.driving_axes() == Vector2.ZERO,"all released")

func test_disabled_touch_and_non_finite_axes_are_neutral(_tree: SceneTree, t: RefCounted, router: Node) -> void:
	router.set_driving_enabled(false)
	router.set_touch_axes(Vector2.ONE)
	t.expect(router.driving_axes() == Vector2.ZERO,"disabled touch ignored")
	router.set_driving_enabled(true)
	t.expect(router.driving_axes() == Vector2.ZERO,"enable cannot revive old touch")
	Input.action_press("vehicle_accelerate",0.4)
	for invalid in [Vector2(NAN,0.5),Vector2(0.5,INF)]:
		router.set_touch_axes(invalid)
		t.expect(router.driving_axes().is_equal_approx(Vector2(0.4,0)),"invalid touch cannot poison raw input")
	Input.action_release("vehicle_accelerate")

func test_clear_boundary_notifies_without_reentrancy(_tree: SceneTree, t: RefCounted, router: Node) -> void:
	var calls := [0]
	var on_clear := func() -> void:
		calls[0] += 1
		router.clear_touch_axes()
	router.connect("controls_cleared",on_clear)
	router.set_touch_axes(Vector2.ONE)
	router.clear_held()
	t.expect(calls[0] == 1 and router.driving_axes() == Vector2.ZERO,"one reset, safe callback")
	router.clear_touch_axes()
	t.expect(calls[0] == 1,"touch release does not recursively notify")
	router.disconnect("controls_cleared",on_clear)

func run(tree: SceneTree, t: RefCounted) -> void:
	test_platform_mode_priority(tree,t)
	var router := tree.root.get_node("RaceInputRouter")
	t.expect(router.has_method("set_touch_axes") and router.has_signal("controls_cleared"),"independent touch source API")
	if not router.has_method("set_touch_axes") or not router.has_signal("controls_cleared"):
		return
	var saved := Events.save_bindings()
	var enabled: bool = router.is_driving_enabled()
	router.install_actions(false)
	test_touch_axes_sum_clamp_and_independent_release(tree,t,router)
	test_disabled_touch_and_non_finite_axes_are_neutral(tree,t,router)
	test_clear_boundary_notifies_without_reentrancy(tree,t,router)
	router.set_driving_enabled(enabled)
	Events.restore_bindings(saved)

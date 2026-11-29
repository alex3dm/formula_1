extends RefCounted

const Events = preload("res://tests/fixtures/touch_events.gd")
const Keys = preload("res://tests/fixtures/tv_events.gd")
const Store = preload("res://scripts/race_store.gd")
const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
const Records = preload("res://scripts/race_records.gd")

func _frames(tree: SceneTree) -> void:
	for frame in range(3):
		await tree.process_frame

func _fixture(tree: SceneTree) -> Dictionary:
	var io := MemoryIO.new()
	io.files["touch-menu.json"] = JSON.stringify(Fixtures.document_with_history())
	var store := Store.new("touch-menu.json",io)
	store.open()
	var layout: Script = load("res://scripts/race_touch_layout.gd")
	var box: Array[Dictionary] = [layout.make_metrics(Rect2(0,0,1280,720),Rect2(),0)]
	var menu := (load("res://scenes/race_menu.tscn") as PackedScene).instantiate() as Control
	menu.configure_tv(false)
	menu.configure_touch(true,func() -> Dictionary: return box[0])
	var requests := [0]
	menu.connect("profile_create_requested",func(text: String) -> void:
		requests[0] += 1
		var result: Dictionary = store.create_profile(text)
		menu.show_profiles(store.list_profiles(),str(store.snapshot().last_profile_id),"" if result.ok else result.error)
		menu.profile_create_finished(result))
	tree.root.add_child(menu)
	menu.show_profiles(store.list_profiles(),str(store.snapshot().last_profile_id))
	await _frames(tree)
	return {"menu":menu,"box":box,"store":store,"io":io,"requests":requests}

func _swipe(tree: SceneTree, rect: Rect2, down: bool = false) -> void:
	var step := minf(60,maxf(20,(rect.size.y-120)*0.15))
	var point := Vector2(rect.position.x+2,rect.get_center().y+(step if not down else -step))
	Events.send(Events.touch(0,point,true))
	await tree.process_frame
	Events.send(Events.drag(0,point+Vector2(0,step if down else -step)))
	await tree.process_frame
	point.y += 2*step if down else -2*step
	Events.send(Events.drag(0,point))
	await tree.process_frame
	Events.send(Events.touch(0,point,false))
	await _frames(tree)
	# Stop kinetic scrolling with a new stationary contact before measuring.
	var stop := Vector2(rect.position.x+2,rect.get_center().y)
	Events.send(Events.touch(0,stop,true))
	await tree.process_frame
	Events.send(Events.touch(0,stop,false))
	await _frames(tree)

func _reveal(tree: SceneTree, menu: Control, path: String) -> bool:
	var target: Control = menu.get_control(path)
	var page := str(path.split("/")[0])
	var scroll := menu.get_node(page+"/TouchScroll") as ScrollContainer
	for attempt in range(16):
		await _frames(tree)
		var visible := scroll.get_global_rect().grow(-1)
		if visible.grow(2).encloses(target.get_global_rect()):
			return true
		await _swipe(tree,visible,target.get_global_rect().position.y < visible.position.y)
	print("REVEAL FAILED ",path," visible=",target.is_visible_in_tree()," target=",target.get_global_rect(),
		" viewport=",scroll.get_global_rect()," offset=",scroll.scroll_vertical)
	return false

func test_all_mobile_pages_fit_scroll_and_keep_actions(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var menu: Control = fixture.menu
	var profiles: Array[Dictionary] = []
	for index in range(60):
		profiles.append({"id":"p"+str(index),"name":"А".repeat(24),"best_ms":null,"run_count":0})
	var document := Fixtures.document_with_history()
	var run := Fixtures.next_run()
	var layout: Script = load("res://scripts/race_touch_layout.gd")
	for size in [Vector2(1280,720),Vector2(1600,720),Vector2(960,720)]:
		fixture.box[0] = layout.make_metrics(Rect2(Vector2.ZERO,size),Rect2(Vector2(24,24),size-Vector2(48,48)),0)
		menu.refresh_touch_layout()
		menu.show_profiles(profiles,"p0","Ошибка ".repeat(100))
		await _frames(tree)
		for path in ["ProfilePage/CreateButton","ProfilePage/StartButton","ProfilePage/HistoryButton",
			"ProfilePage/ErrorDetailsButton","ProfilePage/TracksButton","ProfilePage/CreditsButton","ProfilePage/QuitButton"]:
			t.expect(await _reveal(tree,menu,path),"touch reaches "+path+" "+str(size))
			var button: Control = menu.get_control(path)
			t.expect(button.size.y/fixture.box[0].scale >= 95.99,"minimum touch action")
		menu.show_result(document.profiles[0],run,Records.summarize(document,run),false,"Отказ записи")
		t.expect(await _reveal(tree,menu,"ResultPage/RetrySaveButton"),"result retry reachable")
		t.expect(await _reveal(tree,menu,"ResultPage/TracksButton"),"result circuit picker reachable")
		menu.show_pause(true)
		t.expect(menu.get_control("PausePage/RescueButton").visible and not menu.get_control("PausePage/RescueButton").disabled,"mobile rescue available")
		t.expect(await _reveal(tree,menu,"PausePage/QuitButton"),"pause last action reachable")
		t.expect(await _reveal(tree,menu,"PausePage/TracksButton"),"pause circuit picker reachable")
		menu.show_load_error("Ошибка ".repeat(100))
		t.expect(await _reveal(tree,menu,"LoadErrorPage/RetryButton"),"load retry reachable")
		menu.show_credits()
		t.expect(await _reveal(tree,menu,"CreditsPage/BackButton"),"offline credits exit reachable")
		menu.show_confirmation("Потерять незавершённый заезд?")
		await _frames(tree)
		var dialog := menu.get_node("ConfirmDialog") as ConfirmationDialog
		t.expect(dialog.get_cancel_button().has_focus(),"safe confirmation default")
		for button in [dialog.get_cancel_button(),dialog.get_ok_button()]:
			t.expect(button.size.y/fixture.box[0].scale >= 95.99,"confirmation has full-size touch targets")
		dialog.hide()
	menu.free()
	fixture.store.close()

func test_scroll_does_not_select_or_start(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var menu: Control = fixture.menu
	var selected := [0]
	var started := [0]
	menu.connect("profile_selected",func(_id: String) -> void: selected[0] += 1)
	menu.connect("start_requested",func() -> void: started[0] += 1)
	var profiles: Array[Dictionary] = []
	for index in range(60):
		profiles.append({"id":"p"+str(index),"name":"Гонщик "+str(index),"best_ms":null,"run_count":0})
	menu.show_profiles(profiles,"p0")
	await _frames(tree)
	t.expect(await _reveal(tree,menu,"ProfilePage/DriverList"),"driver list can be revealed")
	var scroll: ScrollContainer = menu.get_control("ProfilePage/DriverList")
	var outer := menu.get_node("ProfilePage/TouchScroll") as ScrollContainer
	var began := [0,0]
	scroll.scroll_started.connect(func() -> void: began[0] += 1)
	outer.scroll_started.connect(func() -> void: began[1] += 1)
	var center := scroll.get_global_rect().get_center()
	Events.send(Events.touch(0,center,true))
	await tree.process_frame
	Events.send(Events.drag(0,center-Vector2(0,100)))
	await tree.process_frame
	Events.send(Events.drag(0,center-Vector2(0,200)))
	Events.send(Events.touch(0,center-Vector2(0,200),false))
	await _frames(tree)
	t.expect(scroll.scroll_vertical > 0,"real touch gesture scrolls long list; inner/outer starts="+str(began)+" range="+str(scroll.get_v_scroll_bar().max_value)+" page="+str(scroll.get_v_scroll_bar().page)+" outer="+str(outer.scroll_vertical))
	t.expect(selected[0] == 0 and started[0] == 0,"scroll release is not selection/start")
	var runs: Array[Dictionary] = []
	for index in range(80):
		runs.append(Fixtures.run_record("r"+str(index),"ivan",index+1,[100000,110000,120000]))
	menu.show_history(Fixtures.document_with_history().profiles[0],runs)
	await _frames(tree)
	t.expect(await _reveal(tree,menu,"HistoryPage/BackButton"),"long history back reachable")
	menu.free()
	fixture.store.close()

func test_zero_height_ime_back_preserves_draft(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var menu: Control = fixture.menu
	t.expect(await _reveal(tree,menu,"ProfilePage/NameInput"),"name field reachable")
	var field: LineEdit = menu.get_control("ProfilePage/NameInput")
	field.grab_focus()
	await Events.type_text(tree,"Ёж7")
	t.expect(field.text == "Ёж7" and field.virtual_keyboard_enabled,"Unicode through real LineEdit")
	t.expect(menu.dismiss_touch_keyboard(),"zero-height focused IME consumes Back")
	t.expect(field.text == "Ёж7" and not field.has_focus(),"Back keeps draft and releases focus")
	t.expect(not menu.dismiss_touch_keyboard(),"second Back may navigate")
	field.grab_focus()
	fixture.box[0] = (load("res://scripts/race_touch_layout.gd") as Script).make_metrics(Rect2(0,0,1280,720),Rect2(),240)
	menu.refresh_touch_layout()
	await _frames(tree)
	var outer := menu.get_node("ProfilePage/TouchScroll") as ScrollContainer
	t.expect(outer.get_global_rect().encloses(field.get_global_rect()),"IME leaves focused field visible")
	t.expect(await _reveal(tree,menu,"ProfilePage/CreateButton"),"confirmation remains reachable with IME")
	menu.free()
	fixture.store.close()

func test_positive_height_ime_dismissal_is_consumed_once(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var menu: Control = fixture.menu
	fixture.box[0] = (load("res://scripts/race_touch_layout.gd") as Script).make_metrics(Rect2(0,0,1280,720),Rect2(),240)
	menu.refresh_touch_layout()
	var field: LineEdit = menu.get_control("ProfilePage/NameInput")
	field.text = "Ёж7"
	field.grab_focus()
	t.expect(menu.dismiss_touch_keyboard(),"positive-height IME consumes first Back")
	t.expect(not menu.dismiss_touch_keyboard(),"asynchronous old IME height cannot consume another Back")
	t.expect(field.text == "Ёж7","positive-height dismissal keeps draft")
	field.grab_focus()
	t.expect(menu.dismiss_touch_keyboard(),"new field focus can dismiss a newly opened IME")
	menu.free()
	fixture.store.close()

func test_history_card_interior_swipe_scrolls_inner_history(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var menu: Control = fixture.menu
	var runs: Array[Dictionary] = []
	for index in range(80):
		runs.append(Fixtures.run_record("r"+str(index),"ivan",index+1,[100000,110000,120000]))
	menu.show_history(Fixtures.document_with_history().profiles[0],runs)
	t.expect(await _reveal(tree,menu,"HistoryPage/Scroll"),"inner history viewport can be revealed")
	var scroll: ScrollContainer = menu.get_control("HistoryPage/Scroll")
	var card := menu.get_control("HistoryPage/Scroll/Rows").get_child(1) as Control
	var point := card.get_global_rect().get_center()
	t.expect(scroll.get_global_rect().has_point(point),"history gesture starts inside an actual visible card")
	var before := scroll.scroll_vertical
	Events.send(Events.touch(0,point,true))
	await tree.process_frame
	Events.send(Events.drag(0,point-Vector2(0,60)))
	await tree.process_frame
	Events.send(Events.drag(0,point-Vector2(0,120)))
	await tree.process_frame
	Events.send(Events.touch(0,point-Vector2(0,120),false))
	await _frames(tree)
	t.expect(scroll.scroll_vertical > before,"normal card-interior swipe changes INNER history offset")
	menu.free()
	fixture.store.close()

func test_done_and_tap_are_one_commit_and_retry_is_fresh(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var menu: Control = fixture.menu
	t.expect(await _reveal(tree,menu,"ProfilePage/CreateButton"),"create reachable")
	var field: LineEdit = menu.get_control("ProfilePage/NameInput")
	field.text = "Ёж7"
	field.grab_focus()
	await _frames(tree)
	var before: int = fixture.store.snapshot().profiles.size()
	fixture.io.fail_next_rename_to("touch-menu.json")
	Keys.send(Keys.key(KEY_ENTER,true))
	var create: Control = menu.get_control("ProfilePage/CreateButton")
	Events.send(Events.touch(0,create.get_global_rect().get_center(),true))
	Events.send(Events.touch(0,create.get_global_rect().get_center(),false))
	Keys.send(Keys.key(KEY_ENTER,false))
	t.expect(fixture.requests[0] == 1,"Done and tap in one frame submit once")
	t.expect(fixture.store.snapshot().profiles.size() == before and field.text == "Ёж7","failed commit keeps original draft")
	await _frames(tree)
	t.expect(await _reveal(tree,menu,"ProfilePage/CreateButton"),"retry reachable")
	await Events.tap(tree,create.get_global_rect().get_center())
	t.expect(fixture.requests[0] == 2 and fixture.store.snapshot().profiles.size() == before+1,"fresh retry creates one profile")
	menu.free()
	fixture.store.close()

func test_unicode_validation_and_failed_create_draft(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var menu: Control = fixture.menu
	var field: LineEdit = menu.get_control("ProfilePage/NameInput")
	var before: int = fixture.store.snapshot().profiles.size()
	for invalid in ["А".repeat(25),"ИВАН"]:
		field.text = invalid
		t.expect(await _reveal(tree,menu,"ProfilePage/CreateButton"),"invalid name submit reachable")
		await Events.tap(tree,menu.get_control("ProfilePage/CreateButton").get_global_rect().get_center())
		t.expect(fixture.store.snapshot().profiles.size() == before and field.text == invalid,"validation preserves rejected draft")
		t.expect(not menu.get_control("ProfilePage/ErrorLabel").text.is_empty(),"validation error visible")
	field.text = "А".repeat(24)
	t.expect(await _reveal(tree,menu,"ProfilePage/CreateButton"),"24-character submit reachable")
	await Events.tap(tree,menu.get_control("ProfilePage/CreateButton").get_global_rect().get_center())
	t.expect(fixture.store.snapshot().profiles.size() == before+1,"24 Unicode characters accepted by existing Store")
	menu.free()
	fixture.store.close()

func test_confirmation_reflows_inside_real_stretched_viewport(tree: SceneTree, t: RefCounted) -> void:
	var saved_size := tree.root.size
	var saved_aspect := tree.root.content_scale_aspect
	tree.root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	tree.root.size = Vector2i(960,720)
	var menu := (load("res://scenes/race_menu.tscn") as PackedScene).instantiate() as Control
	menu.configure_tv(false)
	menu.configure_touch(true)
	tree.root.add_child(menu)
	var answers: Array[bool] = []
	menu.connect("leave_confirmed",func(accepted: bool) -> void: answers.append(accepted))
	await _frames(tree)
	menu.show_confirmation("Результат ещё не сохранён. Продолжить и потерять только этот заезд?")
	var dialog := menu.get_node("ConfirmDialog") as ConfirmationDialog
	for window_size in [Vector2i(960,720),Vector2i(1280,720),Vector2i(1600,720)]:
		tree.root.size = window_size
		await _frames(tree)
		var metrics: Dictionary = menu.get("_touch_metrics")
		var safe: Rect2 = metrics.safe_rect
		var decorated := Rect2(dialog.get_position_with_decorations(),dialog.get_size_with_decorations())
		t.expect(safe.encloses(decorated),"full confirmation stays inside stretched safe area "+str(window_size))
		for button in [dialog.get_cancel_button(),dialog.get_ok_button()]:
			var target := Rect2(Vector2(dialog.position)+button.get_global_rect().position,button.size)
			t.expect(safe.encloses(target) and button.size.y/float(metrics.scale) >= 95.99,"safe full-size confirmation action "+str(window_size))
	await Events.tap(tree,Vector2(dialog.position)+dialog.get_cancel_button().get_global_rect().get_center())
	t.expect(answers == [false],"real touch on safe Stay cancels exactly once")
	menu.free()
	tree.root.content_scale_aspect = saved_aspect
	tree.root.size = saved_size
	await _frames(tree)

func run(tree: SceneTree, t: RefCounted) -> void:
	var probe := (load("res://scenes/race_menu.tscn") as PackedScene).instantiate()
	var available := probe.has_method("configure_touch")
	t.expect(available,"menu exposes mobile presentation")
	probe.free()
	if not available:
		return
	var saved := Input.emulate_mouse_from_touch
	var saved_touch := Input.emulate_touch_from_mouse
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	await test_all_mobile_pages_fit_scroll_and_keep_actions(tree,t)
	await test_scroll_does_not_select_or_start(tree,t)
	await test_zero_height_ime_back_preserves_draft(tree,t)
	await test_positive_height_ime_dismissal_is_consumed_once(tree,t)
	await test_history_card_interior_swipe_scrolls_inner_history(tree,t)
	await test_done_and_tap_are_one_commit_and_retry_is_fresh(tree,t)
	await test_unicode_validation_and_failed_create_draft(tree,t)
	await test_confirmation_reflows_inside_real_stretched_viewport(tree,t)
	Input.emulate_mouse_from_touch = saved
	Input.emulate_touch_from_mouse = saved_touch

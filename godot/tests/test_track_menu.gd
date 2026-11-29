extends RefCounted

const Tracks = preload("res://scripts/race_tracks.gd")
const Records = preload("res://scripts/race_records.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
const Keys = preload("res://tests/fixtures/tv_events.gd")
const Touch = preload("res://tests/fixtures/touch_events.gd")
const TouchMenuTests = preload("res://tests/test_touch_menu.gd")
const TouchLayout = preload("res://scripts/race_touch_layout.gd")

func _frames(tree: SceneTree) -> void:
	for frame in range(3):
		await tree.process_frame

func _fixture(tree: SceneTree, mode: String, size: Vector2) -> Dictionary:
	RaceInputRouter.install_actions(mode == "tv")
	RaceInputRouter.set_driving_enabled(false)
	var metrics: Array[Dictionary] = [TouchLayout.make_metrics(Rect2(Vector2.ZERO,size),
		Rect2(Vector2(36,24),size-Vector2(72,48)),0)]
	var menu := (load("res://scenes/race_menu.tscn") as PackedScene).instantiate() as Control
	menu.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	menu.size = size
	menu.configure_tv(mode == "tv")
	menu.configure_touch(mode == "touch",func() -> Dictionary: return metrics[0])
	tree.root.add_child(menu)
	menu.call("show_tracks",Tracks.all(),"sochi-2021")
	await _frames(tree)
	return {"menu":menu,"metrics":metrics}

func _press(tree: SceneTree, menu: Control, path: String, mode: String, t: RefCounted) -> void:
	var target: Control = menu.get_control(path)
	if mode == "tv":
		t.expect(await Keys.navigate(tree,target),"remote reaches "+path)
		await Keys.tap_key(tree,KEY_ENTER)
	elif mode == "touch":
		t.expect(await TouchMenuTests.new()._reveal(tree,menu,path),"touch scroll reaches "+path)
		await Touch.tap(tree,target.get_global_rect().get_center())
	else:
		for pressed in [true,false]:
			var event := InputEventMouseButton.new()
			event.position = target.get_global_rect().get_center()
			event.global_position = event.position
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			tree.root.push_input(event,true)
			await tree.process_frame
	await _frames(tree)

func _track_button(menu: Control, id: String) -> Button:
	for child in menu.get_control("TrackPage/TrackList/Rows").get_children():
		if child.get_meta("track_id","") == id:
			return child as Button
	return null

func test_track_page_signals_context_and_selection(tree: SceneTree, t: RefCounted) -> void:
	for mode in ["desktop","tv","touch"]:
		var fixture := await _fixture(tree,mode,Vector2(1280,720))
		var menu: Control = fixture.menu
		var chosen: Array[String] = []
		var continued := [0]
		var pickers := [0]
		menu.connect("track_selected",func(id: String) -> void: chosen.append(id))
		menu.connect("track_continue_requested",func() -> void: continued[0] += 1)
		menu.connect("track_picker_requested",func() -> void: pickers[0] += 1)
		t.expect(menu.get_node("TrackPage").visible and not menu.get_node("ProfilePage").visible,"separate circuit page: "+mode)
		t.expect(menu.get_control("TrackPage/TrackList/Rows").get_child_count() == 2,"two live circuit rows")
		var sochi := _track_button(menu,"sochi-2021")
		var monza := _track_button(menu,"monza-2026")
		t.expect(sochi != null and monza != null,"rows carry stable circuit metadata")
		if sochi == null or monza == null:
			menu.free()
			continue
		t.expect(monza.text.contains("Италия") and monza.text.contains("2026") and monza.text.contains("5,793") and monza.text.contains("11"),
			"Monza country/version/metres/turns are visible")
		t.expect(sochi.text.contains("✓") and not monza.text.contains("✓"),"default selection is not colour-only")
		await _press(tree,menu,"TrackPage/TrackList/Rows/"+str(monza.name),mode,t)
		t.expect(chosen == ["monza-2026"] and continued[0] == 0,"choosing a circuit does not advance")
		t.expect(monza.text.contains("✓") and not sochi.text.contains("✓"),"selection mark follows actual input")
		await _press(tree,menu,"TrackPage/NextButton",mode,t)
		t.expect(continued[0] == 1,"Next is a distinct action")
		menu.call("set_track_context",Tracks.get_track("monza-2026"))
		var document := Fixtures.document_with_history()
		menu.show_profiles(Records.list_profiles(document,"monza-2026",1),"ivan")
		await _frames(tree)
		t.expect(menu.get_control("ProfilePage/TrackLabel").text.contains("Монца"),"profiles identify circuit")
		await _press(tree,menu,"ProfilePage/TracksButton",mode,t)
		var run := Fixtures.next_run()
		run.track_id = "monza-2026"
		menu.show_result(document.profiles[0],run,Records.summarize(document,run),true)
		await _frames(tree)
		t.expect(menu.get_control("ResultPage/TrackLabel").text.contains("Монца"),"result identifies circuit")
		await _press(tree,menu,"ResultPage/TracksButton",mode,t)
		menu.show_history(document.profiles[0],Records.history(document,"ivan","monza-2026",1))
		await _frames(tree)
		t.expect(menu.get_control("HistoryPage/TrackLabel").text.contains("Монца"),"history identifies circuit")
		menu.show_pause(true)
		await _frames(tree)
		await _press(tree,menu,"PausePage/TracksButton",mode,t)
		t.expect(pickers[0] == 3,"profile/result/pause expose circuit selection")
		menu.free()
		await tree.process_frame

func test_track_page_is_reachable_in_all_layouts(tree: SceneTree, t: RefCounted) -> void:
	for mode in ["desktop","tv","touch"]:
		for size in [Vector2(1280,720),Vector2(1920,1080)]:
			var fixture := await _fixture(tree,mode,size)
			var menu: Control = fixture.menu
			var error := "Не удалось загрузить выбранную трассу. ".repeat(40)
			menu.call("show_tracks",Tracks.all(),"monza-2026",error)
			await _frames(tree)
			var page: Control = menu.get_node("TrackPage")
			for name in ["NextButton","ErrorDetailsButton","CreditsButton","QuitButton"]:
				var path: String = "TrackPage/"+str(name)
				var control: Control = menu.get_control(path)
				if mode == "touch":
					t.expect(await TouchMenuTests.new()._reveal(tree,menu,path),"new action scrolls into safe area: "+path)
					t.expect((fixture.metrics[0].safe_rect as Rect2).encloses(control.get_global_rect()),"cutout cannot cover new action")
					t.expect(control.size.y/fixture.metrics[0].scale >= 95.99,"full-size touch target")
				else:
					t.expect(page.get_global_rect().encloses(control.get_global_rect()),"new action stays in panel: "+mode+"/"+name)
					t.expect(not control.get_global_rect().intersects(menu.get_node("Credits").get_global_rect()),"footer does not cover action")
				if mode == "tv":
					t.expect(await Keys.navigate(tree,control),"all new TV actions are focus reachable")
			t.expect(not menu.get_control("TrackPage/NextButton").get_global_rect().intersects(
				menu.get_control("TrackPage/ErrorLabel").get_global_rect()),"long error cannot cover Next")
			await _press(tree,menu,"TrackPage/ErrorDetailsButton",mode,t)
			var full := ""
			for child in menu.get_control("CreditsPage/Scroll/Rows").get_children():
				full += child.text
			t.expect(full == error,"complete error is readable, not truncated data")
			t.expect(menu.close_top_layer(),"error reader returns to circuit page")
			await _frames(tree)
			t.expect(menu.get_node("TrackPage").visible,"reader remembers circuit-page origin")
			await _press(tree,menu,"TrackPage/CreditsButton",mode,t)
			full = ""
			for child in menu.get_control("CreditsPage/Scroll/Rows").get_children():
				full += child.text
			t.expect(full.contains("Монца") and full.contains("OpenStreetMap"),"new page exposes offline circuit attribution")
			menu.close_top_layer()
			menu.free()
			await tree.process_frame

func run(tree: SceneTree, t: RefCounted) -> void:
	var probe := (load("res://scenes/race_menu.tscn") as PackedScene).instantiate()
	var supported := probe.has_method("show_tracks") and probe.has_method("set_track_context")
	t.expect(supported,"standalone circuit view API exists")
	t.expect(probe.has_signal("track_selected") and probe.has_signal("track_continue_requested") and
		probe.has_signal("track_picker_requested"),"separate circuit-selection/navigation signals exist")
	probe.free()
	if not supported:
		return
	var bindings := Keys.save_bindings()
	var enabled := RaceInputRouter.is_driving_enabled()
	var mouse := Input.emulate_mouse_from_touch
	var touch := Input.emulate_touch_from_mouse
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	await test_track_page_signals_context_and_selection(tree,t)
	await test_track_page_is_reachable_in_all_layouts(tree,t)
	RaceInputRouter.set_driving_enabled(enabled)
	Input.emulate_mouse_from_touch = mouse
	Input.emulate_touch_from_mouse = touch
	Keys.restore_bindings(bindings)

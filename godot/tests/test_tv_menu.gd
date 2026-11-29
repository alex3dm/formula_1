extends RefCounted

const Events = preload("res://tests/fixtures/tv_events.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
const Records = preload("res://scripts/race_records.gd")

func _frames(tree: SceneTree) -> void:
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame

func _visible_focus(tree: SceneTree, scroll: ScrollContainer, t: RefCounted) -> void:
	var focus := tree.root.gui_get_focus_owner()
	t.expect(is_instance_valid(focus) and focus.is_visible_in_tree(),"focus is a live visible control")
	if is_instance_valid(focus) and scroll.is_ancestor_of(focus):
		t.expect(scroll.get_global_rect().grow(2).encloses(focus.get_global_rect()),"entire focused row follows scrolling")

func _profiles() -> Array[Dictionary]:
	var profiles: Array[Dictionary] = []
	for index in range(60):
		profiles.append({"id":"p"+str(index),"name":"А".repeat(24) if index == 59 else "Гонщик "+str(index),"best_ms":null,"run_count":0})
	return profiles

func test_tv_focus_defaults_and_graph(tree: SceneTree, t: RefCounted, menu: Control) -> void:
	var empty: Array[Dictionary] = []
	menu.show_profiles(empty,"")
	await _frames(tree)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/CreateButton"),"empty TV menu focuses create")
	menu.show_profiles(_profiles(),"p0")
	await _frames(tree)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/StartButton"),"selected initial TV menu focuses start")
	var start := menu.get_node("ProfilePage/StartButton") as Button
	var foreground := start.get_theme_color("font_focus_color").srgb_to_linear().get_luminance()
	var background := (start.get_theme_stylebox("normal") as StyleBoxFlat).bg_color.srgb_to_linear().get_luminance()
	t.expect((maxf(foreground,background)+0.05)/(minf(foreground,background)+0.05) >= 4.5,"focused primary action retains readable label contrast")
	await Events.tap_key(tree,KEY_UP)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/CreateButton"),"up reaches create")
	for expected in ["StartButton","HistoryButton","TracksButton","CreditsButton","QuitButton"]:
		await Events.tap_key(tree,KEY_DOWN)
		t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/"+expected),"action column reaches "+expected)
	menu.show_load_error("Ошибка ".repeat(35))
	await _frames(tree)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("LoadErrorPage/RetryButton"),"load error retry remains focusable")
	await Events.tap_key(tree,KEY_DOWN)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("LoadErrorPage/QuitButton"),"load error has a remote exit")
	menu.show_pause(false)
	await _frames(tree)
	t.expect(menu.get_node("PausePage/RescueButton").disabled,"roll-in pause cannot focus rescue")
	await Events.tap_key(tree,KEY_DOWN)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("PausePage/RestartButton"),"disabled rescue is skipped")
	menu.show_pause(true)
	await _frames(tree)
	await Events.tap_key(tree,KEY_DOWN)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("PausePage/RescueButton"),"running pause exposes recovery")

func test_long_lists_follow_visible_focus(tree: SceneTree, t: RefCounted, menu: Control) -> void:
	var profiles := _profiles()
	menu.show_profiles(profiles,"p0")
	await _frames(tree)
	menu.get_node("ProfilePage/StartButton").grab_focus()
	await Events.tap_key(tree,KEY_LEFT)
	var scroll: ScrollContainer = menu.get_node("ProfilePage/DriverList")
	for index in range(60):
		await _frames(tree)
		_visible_focus(tree,scroll,t)
		var focus := tree.root.gui_get_focus_owner()
		t.expect(focus != null and focus.get_meta("driver_id","") == "p"+str(index),"profile navigation reaches row "+str(index))
		if index < 59:
			await Events.tap_key(tree,KEY_DOWN)
	var selected: Array[String] = []
	menu.profile_selected.connect(func(id: String) -> void:
		selected.append(id)
		menu.show_profiles(profiles,id))
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	t.expect(selected == ["p59"],"OK selects stable ID after long navigation")
	var selected_focus := tree.root.gui_get_focus_owner()
	t.expect(selected_focus != null and selected_focus.get_meta("driver_id","") == "p59","rebuild restores new row by stable ID")
	_visible_focus(tree,scroll,t)
	await Events.tap_key(tree,KEY_RIGHT)
	await Events.tap_key(tree,KEY_DOWN)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/HistoryButton"),"last row can reach history action")
	var runs: Array[Dictionary] = []
	for index in range(80):
		runs.append(Fixtures.run_record("run"+str(index),"p59",80-index,[100000+index,110000+index,120000+index]))
	menu.history_requested.connect(func() -> void: menu.show_history(profiles[59],runs))
	menu.profile_picker_requested.connect(func() -> void: menu.show_profiles(profiles,"p59"))
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	scroll = menu.get_node("HistoryPage/Scroll")
	for index in range(80):
		await _frames(tree)
		_visible_focus(tree,scroll,t)
		var focus := tree.root.gui_get_focus_owner()
		t.expect(focus != null and focus.get_meta("run_id","") == "run"+str(index),"history navigation reaches row "+str(index))
		await Events.tap_key(tree,KEY_DOWN)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("HistoryPage/BackButton"),"history exits below its last row")
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/HistoryButton"),"return restores opening action")

func test_rebuild_and_hidden_retry_focus(tree: SceneTree, t: RefCounted, menu: Control) -> void:
	var document := Fixtures.document_with_history()
	var result := Fixtures.next_run()
	var comparison := Records.summarize(document,result)
	menu.show_result(document.profiles[0],result,comparison,false,"Отказ записи ".repeat(16))
	await _frames(tree)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ResultPage/RetrySaveButton"),"save failure focuses retry")
	menu.show_result(document.profiles[0],result,comparison,true)
	await _frames(tree)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ResultPage/RepeatButton"),"hidden retry moves focus to repeat")
	for viewport_size in [Vector2(1280,720),Vector2(1920,1080)]:
		menu.size = viewport_size
		menu.show_profiles(_profiles(),"p59","Ошибка сохранения ".repeat(18))
		await _frames(tree)
		var page: Control = menu.get_node("ProfilePage")
		for node_name in ["CreateButton","StartButton","HistoryButton","TracksButton","CreditsButton","QuitButton"]:
			var button: Control = page.get_node(node_name)
			t.expect(page.get_global_rect().encloses(button.get_global_rect()),"TV action remains inside safe panel at "+str(viewport_size))
			t.expect(not button.get_global_rect().intersects(menu.get_node("Credits").get_global_rect()),"footer cannot cover TV action")
		var start: Control = page.get_node("StartButton")
		t.expect(not start.get_global_rect().intersects(page.get_node("ErrorLabel").get_global_rect()),"long error cannot cover start: "+str(page.get_node("ErrorLabel").get_global_rect()))
		var details := page.get_node_or_null("ErrorDetailsButton")
		t.expect(details != null,"bounded error has a full-details action")
		if details == null:
			continue
		start.grab_focus()
		await Events.tap_key(tree,KEY_UP)
		await Events.tap_key(tree,KEY_UP)
		t.expect(tree.root.gui_get_focus_owner() == details,"full error is remote reachable")
		await Events.tap_key(tree,KEY_ENTER)
		await _frames(tree)
		var full_error := ""
		for section in menu.get_node("CreditsPage/Scroll/Rows").get_children():
			full_error += section.text
		t.expect(full_error == "Ошибка сохранения ".repeat(18),"bounded error retains complete readable details")
		menu.close_top_layer()
		await _frames(tree)

func test_safe_confirmation_and_offline_credits(tree: SceneTree, t: RefCounted, menu: Control) -> void:
	menu.show_confirmation("Прервать?")
	await _frames(tree)
	var dialog: ConfirmationDialog = menu.get_node("ConfirmDialog")
	t.expect(dialog.get_cancel_button().has_focus(),"safe stay is confirmation default")
	t.expect(tree.root.gui_get_focus_owner() == null,"confirmation removes misleading background focus")
	for button in [dialog.get_cancel_button(),dialog.get_ok_button()]:
		t.expect(button.size.y >= 60 and button.get_theme_font_size("font_size") >= 26,"TV confirmation actions are couch-readable: "+str(button.size)+" font="+str(button.get_theme_font_size("font_size"))+" min="+str(button.custom_minimum_size))
	dialog.hide()
	menu.show_profiles(_profiles(),"p59")
	await _frames(tree)
	menu.get_node("ProfilePage/CreditsButton").grab_focus()
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	t.expect(menu.get_node("CreditsPage").visible,"remote opens offline credits")
	var rows: Node = menu.get_node("CreditsPage/Scroll/Rows")
	var text := ""
	for row in rows.get_children():
		if row is Button:
			text += row.text
	t.expect(text.contains("dark_igorek") and text.contains("OpenStreetMap") and text.contains("MIT"),"offline credits include asset and engine notices")
	t.expect(rows.get_child_count() > 5,"long credits have remotely readable sections")
	await Events.tap_key(tree,KEY_DOWN)
	_visible_focus(tree,menu.get_node("CreditsPage/Scroll"),t)
	t.expect(menu.close_top_layer(),"Back closes top credits layer")
	await _frames(tree)
	t.expect(tree.root.gui_get_focus_owner() == menu.get_node("ProfilePage/CreditsButton"),"credits return restores opener")

func run(tree: SceneTree, t: RefCounted) -> void:
	var menu := (load("res://scenes/race_menu.tscn") as PackedScene).instantiate()
	t.expect(menu.has_method("configure_tv"),"menu provides TV presentation without duplicating app logic")
	if not menu.has_method("configure_tv"):
		menu.free()
		return
	var saved := Events.save_bindings()
	var enabled := RaceInputRouter.is_driving_enabled()
	RaceInputRouter.install_actions(true)
	RaceInputRouter.set_driving_enabled(false)
	menu.configure_tv(true)
	tree.root.add_child(menu)
	await _frames(tree)
	await test_tv_focus_defaults_and_graph(tree,t,menu)
	await test_long_lists_follow_visible_focus(tree,t,menu)
	await test_rebuild_and_hidden_retry_focus(tree,t,menu)
	await test_safe_confirmation_and_offline_credits(tree,t,menu)
	menu.queue_free()
	await tree.process_frame
	RaceInputRouter.set_driving_enabled(enabled)
	RaceInputRouter.install_actions(false)
	Events.restore_bindings(saved)

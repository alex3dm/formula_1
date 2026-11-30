extends RefCounted

const Events = preload("res://tests/fixtures/tv_events.gd")
const Store = preload("res://scripts/race_store.gd")
const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")

func _frames(tree: SceneTree) -> void:
	for frame in range(3):
		await tree.process_frame

func _fixture(tree: SceneTree, names: Array[String] = []) -> Dictionary:
	var io := MemoryIO.new()
	var store := Store.new("keyboard.json",io)
	store.open()
	for name in names:
		store.create_profile(name)
	var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	app.configure(store)
	if app.has_method("configure_platform"):
		app.configure_platform(true,false)
	else:
		app.get_node("Menu").configure_tv(true)
	tree.root.add_child(app)
	await _frames(tree)
	app.continue_to_profiles()
	await _frames(tree)
	return {"app":app,"menu":app.get_node("Menu"),"store":store,"io":io}

func _find_button(parent: Node, text: String) -> Button:
	if parent is Button and parent.text == text:
		return parent
	for child in parent.get_children():
		var result := _find_button(child,text)
		if result != null:
			return result
	return null

func _press(tree: SceneTree, keyboard: Control, text: String, t: RefCounted) -> void:
	var button := _find_button(keyboard,text)
	var reached: bool = await Events.navigate(tree,button)
	t.expect(reached,"remote reaches keyboard key "+text)
	if reached:
		await Events.tap_key(tree,KEY_ENTER)
		t.expect(not keyboard.visible or keyboard.is_ancestor_of(tree.root.gui_get_focus_owner()),"keyboard focus stays in its active layer")

func _open(tree: SceneTree, fixture: Dictionary, t: RefCounted) -> Control:
	t.expect(await Events.navigate(tree,fixture.menu.get_node("ProfilePage/CreateButton")),"remote reaches create")
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	var keyboard := fixture.menu.get_node_or_null("NameKeyboard") as Control
	t.expect(keyboard != null and keyboard.visible,"create opens in-game remote keyboard")
	return keyboard

func _type_name(tree: SceneTree, keyboard: Control, t: RefCounted) -> void:
	await _press(tree,keyboard,"Ё",t)
	await _press(tree,keyboard,"а / А",t)
	await _press(tree,keyboard,"ж",t)
	await _press(tree,keyboard,"7",t)

func test_remote_cyrillic_latin_digits_and_edit(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var keyboard := await _open(tree,fixture,t)
	await _type_name(tree,keyboard,t)
	await _press(tree,keyboard,"RU / EN",t)
	await _press(tree,keyboard,"a",t)
	await _press(tree,keyboard,"Пробел",t)
	await _press(tree,keyboard,"5",t)
	await _press(tree,keyboard,"Удалить",t)
	await _press(tree,keyboard,"6",t)
	t.expect(keyboard.get_text() == "Ёж7a 6","RU/EN/digits/space/delete edit the same draft")
	t.expect(fixture.store.snapshot().profiles.is_empty(),"typing never creates an optimistic profile")
	await _press(tree,keyboard,"Готово",t)
	await _frames(tree)
	var profiles: Array = fixture.store.snapshot().profiles
	t.expect(profiles.size() == 1 and profiles[0].name == "Ёж7a 6","remote-only creation commits actual Unicode name")
	t.expect(not keyboard.visible and tree.root.gui_get_focus_owner() == fixture.menu.get_node("ProfilePage/StartButton"),"success closes keyboard and focuses start")
	t.expect(RaceInputRouter.driving_axes() == Vector2.ZERO,"keyboard arrows cannot drive")
	fixture.app.free()
	await _frames(tree)

func test_unicode_name_limits_use_store(tree: SceneTree, t: RefCounted) -> void:
	var names: Array[String] = ["Иван","Старый🚗"]
	var fixture := await _fixture(tree,names)
	var keyboard := await _open(tree,fixture,t)
	keyboard.open("А".repeat(24))
	await _press(tree,keyboard,"А",t)
	t.expect(keyboard.get_text() == "А".repeat(24),"25th button character is not appended")
	keyboard.open("🚗"+"А".repeat(23))
	await _press(tree,keyboard,"А",t)
	t.expect(keyboard.get_text().length() == 24 and keyboard.get_text().begins_with("🚗"),"Unicode limit counts codepoints without rewriting old names")
	for invalid in ["А".repeat(25),"ИВАН"," \u0001 ","   "]:
		var failed: Dictionary = fixture.app.create_profile(invalid)
		t.expect(not failed.ok and fixture.store.snapshot().profiles.size() == 2,"existing name validator rejects invalid raw name")
	t.expect(fixture.store.snapshot().profiles[1].name == "Старый🚗","existing non-keyboard alphabet stays intact")
	keyboard.open("А".repeat(24))
	await _press(tree,keyboard,"Готово",t)
	t.expect(fixture.store.snapshot().profiles.size() == 3,"exactly 24 characters can commit")
	fixture.app.free()
	await _frames(tree)

func test_failed_create_preserves_text_and_retry(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var keyboard := await _open(tree,fixture,t)
	await _type_name(tree,keyboard,t)
	fixture.io.fail_next_rename_to("keyboard.json")
	await _press(tree,keyboard,"Готово",t)
	await _frames(tree)
	t.expect(fixture.store.snapshot().profiles.is_empty(),"failed commit has no new profile")
	t.expect(keyboard.visible and keyboard.get_text() == "Ёж7","failed commit retains draft")
	t.expect(tree.root.gui_get_focus_owner().text == "Готово","error leaves a visible retry action")
	await Events.tap_key(tree,KEY_ENTER)
	await _frames(tree)
	var profiles: Array = fixture.store.snapshot().profiles
	t.expect(profiles.size() == 1 and profiles[0].name == "Ёж7" and not keyboard.visible,"retry creates one committed profile")
	fixture.app.free()
	await _frames(tree)

func test_cancel_and_repeat_do_not_create(tree: SceneTree, t: RefCounted) -> void:
	var fixture := await _fixture(tree)
	var keyboard := await _open(tree,fixture,t)
	await _press(tree,keyboard,"Готово",t)
	t.expect(keyboard.visible and fixture.store.snapshot().profiles.is_empty(),"empty name is rejected without dismissing draft")
	await _press(tree,keyboard,"Й",t)
	Events.send(Events.key(KEY_ENTER,true))
	for repeat in range(6):
		Events.send(Events.key(KEY_ENTER,true,true))
	Events.send(Events.key(KEY_ENTER,false))
	t.expect(keyboard.get_text() == "ЙЙ","one additional press, not six echoes")
	await Events.tap_key(tree,KEY_ESCAPE)
	await _frames(tree)
	t.expect(not keyboard.visible and fixture.store.snapshot().profiles.is_empty(),"Back cancels without creating profile")
	t.expect(tree.root.gui_get_focus_owner() == fixture.menu.get_node("ProfilePage/CreateButton"),"cancel restores create focus")
	fixture.app.free()
	await _frames(tree)

func run(tree: SceneTree, t: RefCounted) -> void:
	var saved := Events.save_bindings()
	var enabled := RaceInputRouter.is_driving_enabled()
	RaceInputRouter.install_actions(true)
	RaceInputRouter.set_driving_enabled(false)
	var fixture := await _fixture(tree)
	t.expect(fixture.menu.get_node_or_null("NameKeyboard") != null,"TV menu owns a remote-accessible in-game keyboard")
	var available: bool = fixture.menu.get_node_or_null("NameKeyboard") != null
	fixture.app.free()
	await _frames(tree)
	if available:
		await test_remote_cyrillic_latin_digits_and_edit(tree,t)
		await test_unicode_name_limits_use_store(tree,t)
		await test_failed_create_preserves_text_and_retry(tree,t)
		await test_cancel_and_repeat_do_not_create(tree,t)
	RaceInputRouter.install_actions(false)
	RaceInputRouter.set_driving_enabled(enabled)
	Events.restore_bindings(saved)

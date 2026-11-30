extends RefCounted

const Records = preload("res://scripts/race_records.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")

func run(tree: SceneTree, t: RefCounted) -> void:
	var packed := load("res://scenes/race_menu.tscn") as PackedScene
	t.expect(packed != null, "driver menu scene exists")
	if packed == null:
		return
	var menu := packed.instantiate()
	tree.root.add_child(menu)
	await tree.process_frame
	var empty: Array[Dictionary] = []
	menu.show_profiles(empty,"")
	t.expect(menu.get_control("ProfilePage/TrackLabel").text.contains("Сочи"), "legacy standalone profiles retain default circuit context")
	t.expect(menu.get_node("ProfilePage/StartButton").disabled, "cannot start without profile")
	t.expect(menu.get_node("ProfilePage/SelectedInfo").text.contains("—"), "empty profile has no fictitious record")
	var document := Fixtures.document_with_history()
	var profiles := Records.list_profiles(document,"sochi-2021",1)
	menu.show_profiles(profiles,"ivan")
	var selected: Array[String] = []
	menu.profile_selected.connect(func(id: String) -> void: selected.append(id))
	menu.get_node("ProfilePage/DriverList/Rows").get_child(1).pressed.emit()
	t.expect(selected == ["marina"], "selection sends stable owner ID")
	menu.get_node("ProfilePage/NameInput").text = "Не терять ввод"
	menu.show_profiles(profiles,"ivan","fixture disk error")
	t.expect(menu.get_node("ProfilePage/NameInput").text == "Не терять ввод", "failed create retains input")
	var run_record := Fixtures.next_run()
	var comparison := Records.summarize(document,run_record)
	menu.show_result(document.profiles[0],run_record,comparison,false,"fixture write failure")
	t.expect(not menu.get_node("ResultPage/SavedLabel").visible and menu.get_node("ResultPage/RetrySaveButton").visible, "save failure never claims success")
	t.expect(menu.get_node("ResultPage/BestTimeLabel").text == "02:11.764", "best lap readable")
	t.expect(menu.get_node("ResultPage/BestLapLabel").text.contains("3"), "winning lap shown")
	t.expect(menu.get_node("ResultPage/ComparisonPrevious").text.contains("−1.844") and menu.get_node("ResultPage/ComparisonRecord").text.contains("−0.476"), "both comparisons rendered")
	t.expect(menu.get_node("ResultPage/DriverTitle").text.contains("Иван"), "result owner shown")
	# Verification replay is also JSON input: preserve integer identity before
	# rendering ties, instead of displaying a nonexistent winning lap zero.
	var replay_script := load("res://tools/smoke_time_attack.gd") as Script
	var has_replay := replay_script != null and replay_script.get_script_method_list().any(func(method: Dictionary) -> bool: return method.name == "canonical_report")
	t.expect(has_replay,"graphical replay validates JSON number types")
	if has_replay:
		var tie_source := Fixtures.run_record("replay","ivan",3,[132240,132240,132240])
		var saved_doc: Dictionary = Records.add_run(document,tie_source).document
		var raw_report: Variant = JSON.parse_string(JSON.stringify({"save":saved_doc,"game":{"completed":true},"snapshots":[{"phase":"running","lap_number":2,"elapsed_lap_ms":27,"lap_times_ms":[132240]}]}))
		var checked: Dictionary = replay_script.canonical_report(raw_report)
		t.expect(checked.ok and checked.report.snapshots[0].lap_number is int,"replay snapshot has canonical lap number")
		var mixed_report: Dictionary = raw_report.duplicate(true)
		mixed_report.game.track_id = "monza-2026"
		t.expect(not replay_script.canonical_report(mixed_report).ok,"physical replay cannot combine Monza game state with Sochi result")
		t.expect(not replay_script.canonical_report(raw_report,"monza-2026").ok,"Sochi physical report cannot label selected Monza smoke")
		t.expect(replay_script.canonical_report(raw_report,"sochi-2021").ok,"legacy Sochi physical replay remains compatible")
		if checked.ok:
			var replay_doc: Dictionary = checked.report.save
			var replay_run: Dictionary = replay_doc.runs[-1]
			menu.show_result(replay_doc.profiles[0],replay_run,Records.summarize(replay_doc,replay_run),true)
			t.expect(menu.get_node("ResultPage/BestLapLabel").text == "Лучший круг: 1 из 3","JSON replay of equal laps chooses real first lap")
			t.expect(menu.get_node("ResultPage/DriverTitle").text.ends_with("№3"),"replay run number not decimal")
	var first_doc: Dictionary = Records.add_profile(document,"Новый","new","2026-11-11T12:00:00Z").document
	var first := Fixtures.run_record("first","new",1,[1000,1200,1100])
	menu.show_result(first_doc.profiles[-1],first,Records.summarize(first_doc,first),true)
	t.expect(menu.get_node("ResultPage/RecordLabel").text == "Первый личный рекорд", "first record explained")
	t.expect(not menu.get_node("ResultPage/ComparisonPrevious").text.contains("0.000"), "no fake first-run delta")
	var tie := Fixtures.run_record("tie","ivan",3,[132240,132240,132240])
	menu.show_result(document.profiles[0],tie,Records.summarize(document,tie),true)
	t.expect(not menu.get_node("ResultPage/RecordLabel").text.contains("Новый"), "tie is not new record")
	t.expect(menu.get_node("ResultPage/ComparisonRecord").text.contains("без изменений"), "equality described in words")
	var slow := Fixtures.run_record("slow","ivan",3,[150000,151000,152000])
	menu.show_result(document.profiles[0],slow,Records.summarize(document,slow),true)
	t.expect(menu.get_node("ResultPage/ComparisonRecord").text.contains("медленнее"), "positive delta not colour-only")
	menu.show_history(document.profiles[1],Records.history(document,"marina","sochi-2021",1))
	t.expect(menu.get_node("HistoryPage/DriverTitle").text.contains("Марина"), "personal history owner")
	t.expect(menu.get_node("HistoryPage/Scroll/Rows").get_child_count() == 2, "one header and one personal record")
	var many: Array[Dictionary] = []
	for index in range(50):
		many.append({"id":str(index),"name":"Гонщик "+str(index),"best_ms":null,"run_count":0})
	many[0].name = "[b]Иван[/b]"
	many[1].name = "А".repeat(24)
	menu.show_profiles(many,"1")
	await tree.process_frame
	await tree.process_frame
	t.expect(menu.get_node("ProfilePage/DriverList/Rows").get_child(0).text.contains("[b]Иван[/b]"), "name remains plain text")
	t.expect(menu.get_node("ProfilePage/SelectedInfo").text.contains("А".repeat(24)), "full long name displayed")
	var scroll: ScrollContainer = menu.get_node("ProfilePage/DriverList")
	t.expect(scroll.get_v_scroll_bar().max_value > scroll.size.y, "long list scrolls")
	for viewport_size in [Vector2(1280,720),Vector2(1920,1080)]:
		menu.size = viewport_size
		await tree.process_frame
		var input: Control = menu.get_node("ProfilePage/NameInput")
		var start: Control = menu.get_node("ProfilePage/StartButton")
		t.expect(not input.get_global_rect().intersects(start.get_global_rect()), "responsive fields do not overlap")
	menu.queue_free()
	await tree.process_frame

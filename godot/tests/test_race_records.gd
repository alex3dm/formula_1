extends RefCounted

const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")
var records: Script

func test_profile_counts_follow_track_and_ruleset(t: RefCounted) -> void:
	var doc := Fixtures.document_with_history()
	var monza := Fixtures.run_record("monza-3","ivan",3,[90000,91000,92000])
	monza.track_id = "monza-2026"
	var future_rules := Fixtures.run_record("monza-rules-4","ivan",4,[1000,1100,1200])
	future_rules.track_id = "monza-2026"
	future_rules.ruleset_version = 2
	doc.runs.append_array([monza,future_rules])
	t.expect(records.validate_document(doc).ok, "mixed circuit/ruleset fixture remains globally sequenced")
	var sochi: Array[Dictionary] = records.list_profiles(doc,"sochi-2021",1)
	var italian: Array[Dictionary] = records.list_profiles(doc,"monza-2026",1)
	t.expect(sochi[0].run_count == 2 and sochi[0].best_ms == 132240, "Sochi count and best exclude other circuit/rules")
	t.expect(italian[0].run_count == 1 and italian[0].best_ms == 90000, "Monza count and best exclude Sochi/future rules")
	t.expect(italian[1].id == "marina" and italian[1].run_count == 0 and italian[1].best_ms == null,
		"shared driver with no Monza runs has no fictional record")
	t.expect(records.list_profiles(doc,"monza-2026",2)[0].run_count == 1, "run count uses ruleset as well as circuit")
	var next := Fixtures.run_record("monza-next","ivan",5,[88000,89000,90000])
	next.track_id = "monza-2026"
	var comparison: Dictionary = records.summarize(doc,next)
	t.expect(comparison.previous_best_ms == 90000 and comparison.record_before_ms == 90000 and comparison.delta_record_ms == -2000,
		"previous/record comparison is independent of faster other-circuit/ruleset runs")

func test_unknown_track_history_survives_roundtrip(t: RefCounted) -> void:
	var original := Fixtures.document_with_unknown_track()
	var accepted: Dictionary = records.validate_document(JSON.parse_string(JSON.stringify(original)))
	t.expect(accepted.ok and accepted.document.schema_version == 1 and accepted.document.runs == original.runs,
		"unknown historical circuit does not require migration or deletion")
	t.expect(records.history(accepted.document,"ivan","sochi-2021",1).size() == 2,
		"unknown history cannot enter known-circuit records")
	t.expect(records.history(accepted.document,"ivan","future-circuit-2030",1)[0].profile_run_number == 3,
		"unknown record retains global number and identity")

func run(_tree: SceneTree, t: RefCounted) -> void:
	records = load("res://scripts/race_records.gd") as Script
	t.expect(records != null and records.can_instantiate(), "race records implementation exists")
	if records == null or not records.can_instantiate():
		return
	for raw in ["", "   ", "А".repeat(25), "Иван\nПетров", "Иван\tПетров"]:
		t.expect(not records.normalize_name(raw).ok, "invalid driver name rejected")
	t.expect(records.normalize_name("А".repeat(24)).ok, "24 Unicode characters accepted")
	t.expect(records.normalize_name("  Иван   Петров  ").name == "Иван Петров", "spaces normalized")
	for code in [0x00a0,0x1680,0x2000,0x2001,0x2002,0x2003,0x2004,0x2005,0x2006,0x2007,0x2008,0x2009,0x200a,0x2028,0x2029,0x202f,0x205f,0x3000]:
		var space := String.chr(code)
		t.expect(not records.normalize_name(space.repeat(3)).ok,"Unicode whitespace alone cannot create an invisible profile")
		var normalized: Dictionary = records.normalize_name(space+"Иван"+space.repeat(2)+"Петров"+space)
		t.expect(normalized.ok and normalized.name == "Иван Петров","Unicode separator is trimmed and collapsed: "+str(code))
	t.expect(records.normalize_name("\u3000".repeat(25)+"А".repeat(24)+"\u00a0").ok,"length is validated after Unicode whitespace normalization")
	var doc := Fixtures.document_with_history()
	t.expect(not records.add_profile(doc, " иВАН ", "other", "2026-11-11T12:00:00Z").ok, "case duplicate rejected")
	t.expect(not records.add_profile(doc,"\u3000иВАН\u00a0","unicode-duplicate","2026-11-11T12:00:00Z").ok,"Unicode-padded case duplicate cannot split driver history")
	var created: Dictionary = records.add_profile(doc, "Новый", "new", "2026-11-11T12:00:00Z")
	t.expect(created.ok and created.document.last_profile_id == "new", "creation selects new stable ID")
	t.expect(doc.profiles.size() == 2, "copy-on-write leaves original unchanged")
	var next := Fixtures.next_run()
	var summary: Dictionary = records.summarize(doc, next)
	t.expect(summary.best_ms == 131764 and summary.best_lap_number == 3, "minimum lap is result")
	t.expect(summary.delta_previous_ms == -1844 and summary.delta_record_ms == -476, "independent comparison baselines")
	t.expect(summary.is_record, "strictly faster is record")
	var tie := Fixtures.run_record("tie", "ivan", 3, [132240,132240,132240])
	var tied: Dictionary = records.summarize(doc, tie)
	t.expect(tied.best_lap_number == 1 and not tied.is_record, "equal laps choose earliest; equality not record")
	var first := Fixtures.run_record("first", "new", 1, [1000,1200,1100])
	var first_summary: Dictionary = records.summarize(created.document, first)
	t.expect(first_summary.is_record and first_summary.previous_best_ms == null and first_summary.delta_record_ms == null, "first run has no fictitious baseline")
	var saved: Dictionary = records.add_run(doc, next)
	t.expect(saved.ok, "complete run accepted")
	var retry: Dictionary = records.add_run(saved.document, next)
	t.expect(retry.ok and retry.document.runs.size() == 4, "retry same ID idempotent")
	t.expect(records.history(saved.document, "marina", "sochi-2021", 1).size() == 1, "other driver isolated")
	var slow := Fixtures.run_record("slow", "ivan", 4, [150000,151000,152000])
	t.expect(records.add_run(saved.document, slow).ok, "slower complete run also stored")
	var collision := next.duplicate(true)
	collision.driver_id = "marina"
	t.expect(not records.add_run(saved.document, collision).ok, "same ID cannot change owner")
	for laps in [[1,2], [0,1,2], [-1,2,3], [1.5,2,3], ["1",2,3], [NAN,2,3]]:
		var bad := next.duplicate(true)
		bad.lap_times_ms = laps
		t.expect(not records.add_run(doc, bad).ok, "invalid times rejected")
	var unknown := next.duplicate(true)
	unknown.driver_id = "missing"
	t.expect(not records.add_run(doc, unknown).ok, "owner must exist")
	var round_trip: Dictionary = records.validate_document(JSON.parse_string(JSON.stringify(doc)))
	t.expect(round_trip.ok and round_trip.document.runs[0].lap_times_ms[1] == 132240, "integer JSON floats canonicalized")
	for field in ["schema", "profile_id", "owner", "sequence", "fraction"]:
		var bad := doc.duplicate(true)
		match field:
			"schema": bad.schema_version = 2
			"profile_id": bad.profiles[1].id = "ivan"
			"owner": bad.runs[0].driver_id = "missing"
			"sequence": bad.runs[1].profile_run_number = 1
			"fraction": bad.runs[0].lap_times_ms[1] = 132240.5
		t.expect(not records.validate_document(bad).ok, "invalid document rejected: " + field)
	var future_rules := doc.duplicate(true)
	future_rules.runs[0].ruleset_version = 2
	t.expect(records.list_profiles(future_rules, "sochi-2021", 1)[0].best_ms == 133608, "rulesets do not mix records")
	var reordered := doc.duplicate(true)
	reordered.runs[0].finished_at_utc = "2027-01-01T00:00:00Z"
	t.expect(records.history(reordered, "ivan", "sochi-2021", 1)[0].id == "i2", "run sequence beats system clock")
	var rows: Array = records.list_profiles(doc, "sochi-2021", 1)
	rows[0].name = "changed copy"
	t.expect(doc.profiles[0].name == "Иван", "returned rows cannot mutate stored profile")
	test_profile_counts_follow_track_and_ruleset(t)
	test_unknown_track_history_survives_roundtrip(t)

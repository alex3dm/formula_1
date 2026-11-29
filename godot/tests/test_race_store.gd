extends RefCounted

const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")

func _supports_track_parameters(store: RefCounted, t: RefCounted) -> bool:
	var wanted := {"list_profiles":1,"history":2,"make_run":3}
	for method in store.get_method_list():
		if wanted.has(method.name) and method.args.size() == wanted[method.name]:
			wanted.erase(method.name)
	var supported := wanted.is_empty()
	t.expect(supported, "store accepts explicit circuit context without a second writer")
	return supported

func test_alternating_tracks_keep_independent_records_and_global_numbers(store_script: Script, t: RefCounted) -> void:
	var io := MemoryIO.new()
	var path := "memory/multitrack.json"
	var store: RefCounted = store_script.new(path,io)
	t.expect(store.open().ok, "one shared store opens for both circuits")
	var owner: String = store.create_profile("Иван").profile.id
	var sochi_times: Array[int] = [5000,5100,5200]
	var monza_times: Array[int] = [9000,9100,9200]
	var faster_sochi: Array[int] = [4000,4100,4200]
	var first: Dictionary = store.make_run(owner,sochi_times,"sochi-2021")
	t.expect(first.ok and first.run.track_id == "sochi-2021" and store.save_run(first.run).ok, "legacy circuit run is acknowledged")
	var unused: Array[Dictionary] = store.list_profiles("monza-2026")
	t.expect(unused[0].id == owner and unused[0].run_count == 0 and unused[0].best_ms == null,
		"same driver starts Monza with no record")
	var second: Dictionary = store.make_run(owner,monza_times,"monza-2026")
	var previous_bytes: String = io.files[path]
	io.fail_next_write(path+".tmp")
	t.expect(not store.save_run(second.run).ok and io.files[path] == previous_bytes,
		"Monza write failure preserves acknowledged bytes")
	t.expect(store.history(owner,"monza-2026").is_empty() and second.run.track_id == "monza-2026",
		"failed attempt retains immutable circuit for retry")
	t.expect(store.save_run(second.run).ok and store.save_run(second.run).ok, "Monza retry is idempotent")
	var third: Dictionary = store.make_run(owner,faster_sochi,"sochi-2021")
	t.expect(third.ok and store.save_run(third.run).ok, "switching back stores a Sochi run")
	var numbers: Array[int] = []
	for record in store.snapshot().runs:
		numbers.append(int(record.profile_run_number))
	t.expect(numbers == [1,2,3], "global per-driver sequence does not restart per circuit")
	var sochi: Array[Dictionary] = store.history(owner,"sochi-2021")
	var monza: Array[Dictionary] = store.history(owner,"monza-2026")
	t.expect(sochi.size() == 2 and sochi[0].profile_run_number == 3 and sochi[1].profile_run_number == 1,
		"one-circuit history may have global-number gaps")
	t.expect(monza.size() == 1 and monza[0].profile_run_number == 2, "independent Monza history")
	t.expect(store.list_profiles()[0].best_ms == 4000 and store.list_profiles()[0].run_count == 2,
		"legacy default queries remain Sochi")
	t.expect(store.list_profiles("monza-2026")[0].best_ms == 9000 and store.list_profiles("monza-2026")[0].run_count == 1,
		"Monza profiles show only Monza records/count")
	var next_times: Array[int] = [8800,8900,9000]
	var next: Dictionary = store.make_run(owner,next_times,"monza-2026")
	var comparison: Dictionary = store.comparison(next.run)
	t.expect(next.run.profile_run_number == 4 and comparison.previous_best_ms == 9000 and comparison.delta_previous_ms == -200,
		"next Monza comparison does not use faster Sochi baseline")
	var collision: Dictionary = second.run.duplicate(true)
	collision.track_id = "sochi-2021"
	t.expect(not store.save_run(collision).ok, "same run ID cannot be rewritten under another circuit")
	var acknowledged: Dictionary = store.snapshot()
	t.expect(not store.make_run(owner,sochi_times,"not-in-catalog").ok and store.snapshot() == acknowledged,
		"only new run creation is limited to trusted circuit IDs")
	t.expect(not store.create_profile(" иВАН ").ok, "driver-name uniqueness is global, not per circuit")
	store.close()
	var reopened: RefCounted = store_script.new(path,io)
	t.expect(reopened.open().ok and reopened.snapshot().schema_version == 1 and reopened.snapshot().runs == acknowledged.runs,
		"both histories survive reopen with schema one")
	reopened.close()

func test_unknown_track_history_survives_roundtrip(store_script: Script, t: RefCounted) -> void:
	var io := MemoryIO.new()
	var path := "memory/unknown-track.json"
	var source := Fixtures.document_with_unknown_track()
	io.files[path] = JSON.stringify(source)
	io.files[path+".bak"] = JSON.stringify(source)
	var store: RefCounted = store_script.new(path,io)
	t.expect(store.open().ok and store.snapshot().runs == source.runs, "unknown historical track opens without catalog migration")
	var acknowledged_runs: Array = store.snapshot().runs
	t.expect(store.history("ivan","monza-2026").is_empty() and store.list_profiles("monza-2026")[0].run_count == 0,
		"unknown faster history is excluded from selected circuit")
	t.expect(store.history("ivan","future-circuit-2030")[0].id == "future-ivan-3", "unknown record remains queryable")
	var times: Array[int] = [100000,100100,100200]
	var next: Dictionary = store.make_run("ivan",times,"monza-2026")
	t.expect(next.ok and next.run.profile_run_number == 4, "unknown history still advances global numbering")
	store.close()
	io.files[path] = "broken primary after restart"
	var recovered: RefCounted = store_script.new(path,io)
	var restored: Dictionary = recovered.open()
	t.expect(restored.ok and restored.recovered and recovered.snapshot().runs == acknowledged_runs,
		"backup recovery preserves unknown historical records")
	t.expect(recovered.save_run(next.run).ok and recovered.save_run(next.run).ok, "retry after recovery keeps original run/circuit")
	var expected: Array = acknowledged_runs.duplicate(true)
	expected.append(next.run)
	t.expect(recovered.snapshot().runs == expected, "new known-circuit save retains every prior unknown record")
	recovered.close()
	var reopened: RefCounted = store_script.new(path,io)
	t.expect(reopened.open().ok and reopened.snapshot().schema_version == 1 and reopened.snapshot().runs == expected,
		"read/write/recovery roundtrip never drops or renumbers unknown records")
	reopened.close()

func run(_tree: SceneTree, t: RefCounted) -> void:
	var store_script := load("res://scripts/race_store.gd") as Script
	t.expect(store_script != null and store_script.can_instantiate(), "persistent store implementation exists")
	if store_script == null or not store_script.can_instantiate():
		return
	var lap_times: Array[int] = [134832,132516,131764]
	for failure in ["promote", "write", "backup"]:
		var io := MemoryIO.new()
		var store: RefCounted = store_script.new("memory/save.json", io)
		t.expect(store.open().ok, "empty store opens")
		var owner: String = store.create_profile("Иван").profile.id
		var run_record: Dictionary = store.make_run(owner, lap_times).run
		var before: String = io.files["memory/save.json"]
		match failure:
			"promote": io.fail_next_rename_to("memory/save.json")
			"write": io.fail_next_write("memory/save.json.tmp")
			"backup": io.fail_next_rename_to("memory/save.json.bak")
		t.expect(not store.save_run(run_record).ok, "failure surfaced: " + failure)
		t.expect(io.files["memory/save.json"] == before and store.history(owner).is_empty(), "failure preserves disk and memory")
		t.expect(store.save_run(run_record).ok and store.save_run(run_record).ok, "retry succeeds idempotently")
		t.expect(store.history(owner).size() == 1, "retry creates exactly one record")
		store.close()
		var reopened: RefCounted = store_script.new("memory/save.json", io)
		t.expect(reopened.open().ok and reopened.history(owner)[0].lap_times_ms == [134832,132516,131764], "reopen restores all lap times")
		t.expect(reopened.list_profiles()[0].id == owner and reopened.list_profiles()[0].name == "Иван", "reopen restores identity")
		reopened.close()
		t.expect(store.open().ok,"original writer can reopen after reader closes")
		var collision := run_record.duplicate(true)
		collision.lap_times_ms[0] += 1
		t.expect(not store.save_run(collision).ok, "same ID different result rejected")
		io.fail_next_write("memory/save.json.tmp")
		t.expect(not store.create_profile("Марина").ok and store.list_profiles().size() == 1, "failed create leaves profiles intact")
	var io := MemoryIO.new()
	var source := JSON.stringify(Fixtures.document_with_history())
	io.files["memory/save.json.bak"] = source
	io.files["memory/save.json"] = "broken original bytes"
	var recovered: RefCounted = store_script.new("memory/save.json", io)
	var recovery: Dictionary = recovered.open()
	t.expect(recovery.ok and recovery.recovered and recovered.list_profiles().size() == 2, "valid backup restores corrupt primary")
	var preserved := false
	for key in io.files:
		if str(key).contains(".corrupt-") and io.files[key] == "broken original bytes":
			preserved = true
	t.expect(preserved, "corrupt bytes archived before replacement")
	var future := Fixtures.document_with_history()
	recovered.close()
	future.schema_version = 2
	io.files["memory/save.json"] = JSON.stringify(future)
	var future_bytes: String = io.files["memory/save.json"]
	var blocked: RefCounted = store_script.new("memory/save.json", io)
	t.expect(not blocked.open().ok and not blocked.create_profile("Новый").ok, "future schema blocks writes despite old backup")
	t.expect(io.files["memory/save.json"] == future_bytes and io.files["memory/save.json.bak"] == source, "future primary and backup untouched")
	var missing := MemoryIO.new()
	missing.files["memory/save.json.bak"] = source
	var from_backup: RefCounted = store_script.new("memory/save.json", missing)
	t.expect(from_backup.open().ok and from_backup.history("ivan").size() == 2, "missing primary recovered from backup")
	var broken := MemoryIO.new()
	broken.files["memory/save.json"] = "not json"
	var bad: RefCounted = store_script.new("memory/save.json", broken)
	t.expect(not bad.open().ok and not bad.create_profile("Новый").ok, "corrupt without backup never resets to empty")
	broken.files["memory/save.json"] = source
	broken.denied_reads["memory/save.json"] = true
	t.expect(not bad.open().ok, "unreadable file is not a new player")
	var directory := "user://race-test-" + str(OS.get_process_id()) + "-" + str(Time.get_ticks_usec())
	var path := directory + "/save.json"
	var real: RefCounted = store_script.new(path)
	t.expect(real.open().ok, "isolated real store opens")
	var created: Dictionary = real.create_profile("Настоящий файл")
	t.expect(created.ok, "real file profile writes")
	if created.ok:
		var real_laps: Array[int] = [3000,2000,2500]
		var next: Dictionary = real.make_run(created.profile.id, real_laps)
		t.expect(real.save_run(next.run).ok, "real file result writes")
		real.close()
		var again: RefCounted = store_script.new(path)
		t.expect(again.open().ok and again.history(created.profile.id).size() == 1, "real file restart restores history")
	for suffix in ["", ".tmp", ".bak", ".bak.tmp"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(directory))
	var exclusive_io := MemoryIO.new()
	var writer: RefCounted = store_script.new("memory/exclusive.json",exclusive_io)
	t.expect(writer.open().ok and writer.create_profile("Первый").ok,"exclusive owner can persist a profile")
	var contender: RefCounted = store_script.new("memory/exclusive.json",exclusive_io)
	t.expect(not contender.open().ok,"second live writer is rejected before a race can start")
	t.expect(not contender.create_profile("Чужой").ok,"rejected writer cannot change acknowledged data")
	writer = null
	t.expect(contender.open().ok and contender.list_profiles().size() == 1,"retry acquires released writer and restores only acknowledged profiles")
	var corrupt_dir := "user://race-corrupt-"+str(OS.get_process_id())+"-"+str(Time.get_ticks_usec())
	var corrupt_path := corrupt_dir+"/save.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(corrupt_dir))
	var original := PackedByteArray([123,34,110,97,109,101,34,58,34,255,254,34,125])
	var corrupt_file := FileAccess.open(corrupt_path,FileAccess.WRITE)
	corrupt_file.store_buffer(original)
	corrupt_file.close()
	var backup_file := FileAccess.open(corrupt_path+".bak",FileAccess.WRITE)
	backup_file.store_string(source)
	backup_file.close()
	var binary_store: RefCounted = store_script.new(corrupt_path)
	var binary_recovery: Dictionary = binary_store.open()
	t.expect(binary_recovery.ok and binary_recovery.recovered,"valid backup can restore primary containing invalid UTF-8 bytes")
	var binary_preserved := false
	for name in DirAccess.get_files_at(corrupt_dir):
		if name.begins_with("save.json.corrupt-"):
			binary_preserved = FileAccess.get_file_as_bytes(corrupt_dir+"/"+name) == original
	t.expect(binary_preserved,"corrupt archive preserves exact original bytes, not replacement characters")
	binary_store.close()
	var plausible := source.replace("Иван","BROKEN").to_utf8_buffer()
	var invalid_index := plausible.find(0x42)
	plausible[invalid_index] = 0xff
	corrupt_file = FileAccess.open(corrupt_path,FileAccess.WRITE)
	corrupt_file.store_buffer(plausible)
	corrupt_file.close()
	binary_store = store_script.new(corrupt_path)
	binary_recovery = binary_store.open()
	t.expect(binary_recovery.ok and binary_recovery.recovered,"invalid UTF-8 inside otherwise valid profile JSON is corruption, not a renamed driver")
	var plausible_preserved := false
	for name in DirAccess.get_files_at(corrupt_dir):
		if name.begins_with("save.json.corrupt-"):
			plausible_preserved = plausible_preserved or FileAccess.get_file_as_bytes(corrupt_dir+"/"+name) == plausible
	t.expect(plausible_preserved,"well-shaped corrupt JSON is also archived byte-for-byte")
	binary_store.close()
	for name in DirAccess.get_files_at(corrupt_dir):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(corrupt_dir+"/"+name))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(corrupt_dir))
	var context_probe: RefCounted = store_script.new("memory/context-probe.json",MemoryIO.new())
	if _supports_track_parameters(context_probe,t):
		test_alternating_tracks_keep_independent_records_and_global_numbers(store_script,t)
		test_unknown_track_history_survives_roundtrip(store_script,t)

extends RefCounted

const MemoryIO = preload("res://tests/fixtures/race_memory_io.gd")
const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")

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

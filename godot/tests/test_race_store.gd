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
		var reopened: RefCounted = store_script.new("memory/save.json", io)
		t.expect(reopened.open().ok and reopened.history(owner)[0].lap_times_ms == [134832,132516,131764], "reopen restores all lap times")
		t.expect(reopened.list_profiles()[0].id == owner and reopened.list_profiles()[0].name == "Иван", "reopen restores identity")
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
		var again: RefCounted = store_script.new(path)
		t.expect(again.open().ok and again.history(created.profile.id).size() == 1, "real file restart restores history")
	for suffix in ["", ".tmp", ".bak", ".bak.tmp"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(directory))

class_name RaceStore
extends RefCounted

const Records = preload("res://scripts/race_records.gd")
const FileIO = preload("res://scripts/race_file_io.gd")
const Tracks = preload("res://scripts/race_tracks.gd")
const TRACK_ID := "sochi-2021"
const RULESET_VERSION := 1

var _path: String
var _io: RefCounted
var _document: Dictionary = Records.empty_document()
var _writable := false
var _writer_lease: RefCounted

func _init(path: String = "user://time_attack.json", io: RefCounted = null) -> void:
	_path = path
	_io = FileIO.new() if io == null else io

func _id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()

func _utc() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"

func _read_valid(path: String) -> Dictionary:
	var read: Dictionary = _io.read_text(path)
	if not read.ok:
		return read
	if not read.get("valid_utf8",true):
		return {"ok":false,"error":"invalid_utf8","text":read.text}
	var parser := JSON.new()
	if parser.parse(read.text) != OK:
		return {"ok": false, "error": "invalid_json", "text": read.text}
	var valid := Records.validate_document(parser.data)
	valid.text = read.text
	return valid

func open() -> Dictionary:
	_writable = false
	if _writer_lease == null:
		var acquired: Dictionary = _io.acquire_writer(_path)
		if not acquired.ok:
			return acquired
		_writer_lease = acquired.lease
	var has_primary: bool = _io.exists(_path)
	var primary := {"ok": false, "error": "missing_primary"}
	if has_primary:
		primary = _read_valid(_path)
		if primary.ok:
			_document = primary.document
			_writable = true
			return {"ok": true, "recovered": false}
		if primary.error == "unsupported_schema" or not primary.has("text"):
			return primary
	if _io.exists(_path + ".bak"):
		var backup := _read_valid(_path + ".bak")
		if not backup.ok:
			return backup
		if has_primary:
			var archive_path := _path + ".corrupt-" + _id()
			var archived: Dictionary = _io.copy_file(_path,archive_path)
			if not archived.ok:
				return archived
		var staged: Dictionary = _io.write_text(_path + ".tmp", backup.text)
		if not staged.ok:
			return staged
		var checked := _read_valid(_path + ".tmp")
		if not checked.ok:
			return checked
		var restored: Dictionary = _io.rename_file(_path + ".tmp", _path)
		if not restored.ok:
			return restored
		_document = backup.document
		_writable = true
		return {"ok": true, "recovered": true}
	if has_primary:
		return primary
	_document = Records.empty_document()
	_writable = true
	return {"ok": true, "recovered": false}

func close() -> void:
	_writable = false
	_writer_lease = null

func snapshot() -> Dictionary:
	return _document.duplicate(true)

func list_profiles(track_id: String = TRACK_ID) -> Array[Dictionary]:
	return Records.list_profiles(_document, track_id, RULESET_VERSION)

func history(driver_id: String, track_id: String = TRACK_ID) -> Array[Dictionary]:
	return Records.history(_document, driver_id, track_id, RULESET_VERSION)

func _commit(candidate: Dictionary) -> Dictionary:
	if not _writable:
		return {"ok": false, "error": "Сохранение недоступно. Повторите загрузку."}
	var validated := Records.validate_document(candidate)
	if not validated.ok:
		return validated
	var written: Dictionary = _io.write_text(_path + ".tmp", JSON.stringify(validated.document))
	if not written.ok:
		return written
	var checked := _read_valid(_path + ".tmp")
	if not checked.ok or checked.document != validated.document:
		return {"ok": false, "error": "save_verification_failed"}
	if _io.exists(_path):
		var old := _read_valid(_path)
		if not old.ok:
			return old
		if old.document != _document:
			return {"ok": false, "error": "Сохранение изменено другим запуском игры. Повторите загрузку."}
		var backup: Dictionary = _io.write_text(_path + ".bak.tmp", old.text)
		if not backup.ok:
			return backup
		var checked_backup := _read_valid(_path + ".bak.tmp")
		if not checked_backup.ok or checked_backup.document != _document:
			return {"ok": false, "error": "backup_verification_failed"}
		var moved_backup: Dictionary = _io.rename_file(_path + ".bak.tmp", _path + ".bak")
		if not moved_backup.ok:
			return moved_backup
	var promoted: Dictionary = _io.rename_file(_path + ".tmp", _path)
	if not promoted.ok:
		return promoted
	_document = validated.document
	return {"ok": true}

func create_profile(raw_name: String) -> Dictionary:
	var added := Records.add_profile(_document, raw_name, _id(), _utc())
	if not added.ok:
		return added
	var committed := _commit(added.document)
	if not committed.ok:
		return committed
	return {"ok": true, "profile": added.profile}

func select_profile(driver_id: String) -> Dictionary:
	var candidate := snapshot()
	candidate.last_profile_id = driver_id
	return _commit(candidate)

func make_run(driver_id: String, lap_times_ms: Array[int], track_id: String = TRACK_ID) -> Dictionary:
	if Tracks.get_track(track_id).is_empty():
		return {"ok":false,"error":"unknown_track"}
	var number := 1
	for run in _document.runs:
		if run.driver_id == driver_id:
			number = maxi(number, int(run.profile_run_number) + 1)
	var run := {"id": _id(), "driver_id": driver_id, "finished_at_utc": _utc(),
		"profile_run_number": number, "track_id": track_id, "ruleset_version": RULESET_VERSION,
		"lap_times_ms": lap_times_ms.duplicate()}
	var checked := Records.add_run(_document, run)
	return {"ok": true, "run": checked.run} if checked.ok else checked

func comparison(run: Dictionary) -> Dictionary:
	return Records.summarize(_document, run)

func save_run(run: Dictionary) -> Dictionary:
	var added := Records.add_run(_document, run)
	if not added.ok:
		return added
	var committed := _commit(added.document)
	return {"ok": true, "run": added.run} if committed.ok else committed

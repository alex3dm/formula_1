class_name RaceRecords
extends RefCounted

const MAX_JSON_INTEGER := 9007199254740991

static func empty_document() -> Dictionary:
	return {"schema_version": 1, "profiles": [], "runs": [], "last_profile_id": ""}

static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}

static func _whole(value: Variant, minimum: int = 1) -> bool:
	if not (value is int or value is float):
		return false
	return is_finite(float(value)) and float(value) >= minimum and float(value) <= MAX_JSON_INTEGER and floor(float(value)) == float(value)

static func _text(value: Variant) -> bool:
	return value is String and not value.is_empty()

static func _utc(value: Variant) -> bool:
	return value is String and RegEx.create_from_string("^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z$").search(value) != null

static func normalize_name(raw: String) -> Dictionary:
	for index in range(raw.length()):
		var code := raw.unicode_at(index)
		if code < 32 or (code >= 127 and code <= 159):
			return _error("Имя не должно содержать управляющие символы.")
	var name := RegEx.create_from_string("[\\s\\p{Z}]+").sub(raw, " ", true).strip_edges()
	if name.length() < 1 or name.length() > 24:
		return _error("Введите имя от 1 до 24 символов.")
	return {"ok": true, "name": name, "key": name.to_lower()}

static func validate_document(value: Variant) -> Dictionary:
	if not value is Dictionary or not value.has("schema_version"):
		return _error("invalid_document")
	if not _whole(value.schema_version) or value.schema_version != 1:
		return _error("unsupported_schema")
	if not value.get("profiles") is Array or not value.get("runs") is Array or not value.get("last_profile_id") is String:
		return _error("invalid_document")
	var doc: Dictionary = value.duplicate(true)
	doc.schema_version = 1
	var owners := {}
	var names := {}
	for profile in doc.profiles:
		if not profile is Dictionary or not _text(profile.get("id")) or not profile.get("name") is String or not _utc(profile.get("created_at_utc")):
			return _error("invalid_profile")
		var normalized := normalize_name(profile.name)
		if not normalized.ok or normalized.name != profile.name or owners.has(profile.id) or names.has(normalized.key):
			return _error("invalid_profile")
		owners[profile.id] = 0
		names[normalized.key] = true
	if doc.last_profile_id != "" and not owners.has(doc.last_profile_id):
		return _error("invalid_selected_profile")
	var run_ids := {}
	for run in doc.runs:
		if not run is Dictionary or not _text(run.get("id")) or not _text(run.get("driver_id")) or not owners.has(run.driver_id):
			return _error("invalid_run_owner")
		if run_ids.has(run.id) or not _utc(run.get("finished_at_utc")) or not _text(run.get("track_id")) or not _whole(run.get("ruleset_version")) or not _whole(run.get("profile_run_number")):
			return _error("invalid_run")
		if int(run.profile_run_number) != int(owners[run.driver_id]) + 1:
			return _error("invalid_run_sequence")
		if not run.get("lap_times_ms") is Array or run.lap_times_ms.size() != 3:
			return _error("invalid_lap_times")
		var times: Array[int] = []
		for ms in run.lap_times_ms:
			if not _whole(ms):
				return _error("invalid_lap_times")
			times.append(int(ms))
		run.lap_times_ms = times
		run.profile_run_number = int(run.profile_run_number)
		run.ruleset_version = int(run.ruleset_version)
		owners[run.driver_id] = run.profile_run_number
		run_ids[run.id] = true
	return {"ok": true, "document": doc}

static func add_profile(document: Dictionary, raw_name: String, profile_id: String, created_at_utc: String) -> Dictionary:
	var valid := validate_document(document)
	if not valid.ok:
		return valid
	var normalized := normalize_name(raw_name)
	if not normalized.ok:
		return normalized
	for existing in valid.document.profiles:
		if existing.name.to_lower() == normalized.key:
			return _error("Такой гонщик уже есть. Выберите его из списка.")
	var profile := {"id": profile_id, "name": normalized.name, "created_at_utc": created_at_utc}
	valid.document.profiles.append(profile)
	valid.document.last_profile_id = profile_id
	var checked := validate_document(valid.document)
	if not checked.ok:
		return checked
	return {"ok": true, "document": checked.document, "profile": profile.duplicate(true)}

static func add_run(document: Dictionary, run: Dictionary) -> Dictionary:
	var valid := validate_document(document)
	if not valid.ok:
		return valid
	for existing in valid.document.runs:
		if existing.id == run.get("id"):
			if existing == run:
				return {"ok": true, "document": valid.document, "run": existing.duplicate(true)}
			return _error("run_id_conflict")
	valid.document.runs.append(run.duplicate(true))
	var checked := validate_document(valid.document)
	if not checked.ok:
		return checked
	return {"ok": true, "document": checked.document, "run": checked.document.runs[-1].duplicate(true)}

static func history(document: Dictionary, driver_id: String, track_id: String, ruleset_version: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for run in document.runs:
		if run.driver_id == driver_id and run.track_id == track_id and int(run.ruleset_version) == ruleset_version:
			result.append(run.duplicate(true))
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.profile_run_number > b.profile_run_number)
	return result

static func list_profiles(document: Dictionary, track_id: String, ruleset_version: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for profile in document.profiles:
		var row: Dictionary = profile.duplicate(true)
		row.run_count = 0
		row.best_ms = null
		for run in document.runs:
			if run.driver_id == profile.id:
				row.run_count += 1
		for run in history(document, profile.id, track_id, ruleset_version):
			var ms: int = run.lap_times_ms.min()
			if row.best_ms == null or ms < row.best_ms:
				row.best_ms = ms
		result.append(row)
	return result

static func summarize(document: Dictionary, run: Dictionary) -> Dictionary:
	var best: int = run.lap_times_ms.min()
	var previous: Variant = null
	var record: Variant = null
	for past in history(document, run.driver_id, run.track_id, int(run.ruleset_version)):
		# Reopening an existing result must never compare it to itself or newer runs.
		if int(past.profile_run_number) >= int(run.profile_run_number):
			continue
		var ms: int = past.lap_times_ms.min()
		if previous == null:
			previous = ms
		if record == null or ms < record:
			record = ms
	return {"best_ms": best, "best_lap_number": run.lap_times_ms.find(best) + 1,
		"previous_best_ms": previous, "record_before_ms": record,
		"delta_previous_ms": null if previous == null else best - int(previous),
		"delta_record_ms": null if record == null else best - int(record),
		"is_record": record == null or best < record}

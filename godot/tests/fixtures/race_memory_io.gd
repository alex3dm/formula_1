extends RefCounted

var files: Dictionary = {}
var denied_reads: Dictionary = {}
var _write_failure := ""
var _rename_failure := ""
var _writers: Dictionary = {}

func acquire_writer(path: String) -> Dictionary:
	if _writers.has(path) and _writers[path].get_ref() != null:
		return {"ok":false,"error":"writer_already_active"}
	var lease := RefCounted.new()
	_writers[path] = weakref(lease)
	return {"ok":true,"lease":lease}

func exists(path: String) -> bool:
	return files.has(path)

func read_text(path: String) -> Dictionary:
	if denied_reads.has(path) or not files.has(path):
		return {"ok": false, "error": "read_error"}
	return {"ok": true, "text": files[path]}

func write_text(path: String, text: String) -> Dictionary:
	if path == _write_failure:
		_write_failure = ""
		files[path] = "partial"
		return {"ok": false, "error": "write_error"}
	files[path] = text
	return {"ok": true}

func rename_file(from: String, to: String) -> Dictionary:
	if to == _rename_failure:
		_rename_failure = ""
		return {"ok": false, "error": "rename_error"}
	if not files.has(from):
		return {"ok": false, "error": "missing_source"}
	files[to] = files[from]
	files.erase(from)
	return {"ok": true}

func remove_file(path: String) -> Dictionary:
	files.erase(path)
	return {"ok": true}

func copy_file(from: String, to: String) -> Dictionary:
	var source := read_text(from)
	return write_text(to,source.text) if source.ok else source

func fail_next_write(path: String) -> void:
	_write_failure = path

func fail_next_rename_to(path: String) -> void:
	_rename_failure = path

class_name RaceFileIO
extends RefCounted

func exists(path: String) -> bool:
	return FileAccess.file_exists(path)

func read_text(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "error": "read_error: " + error_string(FileAccess.get_open_error())}
	var text := file.get_as_text()
	var status := file.get_error()
	file.close()
	if status != OK and status != ERR_FILE_EOF:
		return {"ok": false, "error": "read_error: " + error_string(status)}
	return {"ok": true, "text": text}

func write_text(path: String, text: String) -> Dictionary:
	var absolute := ProjectSettings.globalize_path(path)
	var directory_status := DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	if directory_status != OK:
		return {"ok": false, "error": "write_error: " + error_string(directory_status)}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": "write_error: " + error_string(FileAccess.get_open_error())}
	file.store_string(text)
	file.flush()
	var status := file.get_error()
	file.close()
	return {"ok": true} if status == OK else {"ok": false, "error": "write_error: " + error_string(status)}

func rename_file(from: String, to: String) -> Dictionary:
	var status := DirAccess.rename_absolute(ProjectSettings.globalize_path(from), ProjectSettings.globalize_path(to))
	return {"ok": true} if status == OK else {"ok": false, "error": "rename_error: " + error_string(status)}

func remove_file(path: String) -> Dictionary:
	var status := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return {"ok": true} if status == OK else {"ok": false, "error": error_string(status)}

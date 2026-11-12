class_name RaceFileIO
extends RefCounted

func acquire_writer(path: String) -> Dictionary:
	# A kernel-held loopback lease is released even if the owning process exits.
	# No connections are accepted and no save data is sent over this socket.
	var key := ProjectSettings.globalize_path(path).simplify_path().sha256_text()
	var port := 10000 + key.left(8).hex_to_int() % 40000
	var lease := TCPServer.new()
	var status := lease.listen(port,"127.0.0.1")
	if status != OK:
		return {"ok":false,"error":"Нет исключительного доступа к сохранению. Закройте другой запуск игры и повторите загрузку. Локальная блокировка: "+error_string(status)}
	return {"ok":true,"lease":lease}

func exists(path: String) -> bool:
	return FileAccess.file_exists(path)

func read_text(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "error": "read_error: " + error_string(FileAccess.get_open_error())}
	var bytes := file.get_buffer(file.get_length())
	var status := file.get_error()
	file.close()
	if status != OK and status != ERR_FILE_EOF:
		return {"ok": false, "error": "read_error: " + error_string(status)}
	var text := bytes.get_string_from_utf8()
	return {"ok": true, "text": text.trim_prefix("\ufeff"), "valid_utf8":text.to_utf8_buffer() == bytes}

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

func copy_file(from: String, to: String) -> Dictionary:
	var status := DirAccess.copy_absolute(ProjectSettings.globalize_path(from),ProjectSettings.globalize_path(to))
	if status != OK:
		return {"ok":false,"error":"copy_error: "+error_string(status)}
	var original_hash := FileAccess.get_sha256(from)
	if original_hash.is_empty() or FileAccess.get_sha256(to) != original_hash:
		return {"ok":false,"error":"archive_verification_failed"}
	return {"ok":true}

func remove_file(path: String) -> Dictionary:
	var status := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return {"ok": true} if status == OK else {"ok": false, "error": error_string(status)}

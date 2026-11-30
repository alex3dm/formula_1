extends SceneTree
# External audit driver. Never preloads anything from the source checkout.

var _errors: Array[String] = []
var _report_path := ""
var _save_path := ""
var _app: Node
var _store: RefCounted
var _report := {"payload_loaded":false,"android_runtime":"not_run","environment":"payload load on desktop",
	"sparse_index_loaded":false,"physics_frames":0,"mesh_count":0,"material_count":0,"texture_count":0,
	"track_ids":[],"track_runtime":{}}

func _arg(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	return args[index+1] if index >= 0 and index+1 < args.size() else ""

func _check(condition: bool, message: String) -> bool:
	if not condition:
		_errors.append(message)
	return condition

func _initialize() -> void:
	_save_path = _arg("--save-path")
	_report_path = _arg("--report")
	if not _save_path.is_absolute_path() or not _report_path.is_absolute_path() or _save_path == _report_path:
		print("ANDROID PAYLOAD: FAILED — explicit isolated absolute save/report paths required")
		quit(1)
		return
	if FileAccess.file_exists(_save_path) or FileAccess.file_exists(_report_path):
		print("ANDROID PAYLOAD: FAILED — save/report already exists; refusing overwrite")
		quit(1)
		return
	_run.call_deferred()

func _run() -> void:
	_report.payload_root = ProjectSettings.globalize_path("res://").trim_suffix("/")
	_check(not FileAccess.file_exists("res://project.godot"),"source project must not replace exported project.binary")
	_check(FileAccess.file_exists("res://project.binary"),"exported project.binary missing")
	_check(OS.has_feature("android_tv"),"exported android_tv feature missing (no preview injection allowed)")
	_check(not OS.get_cmdline_user_args().has("--tv-preview"),"TV preview cannot stand in for exported feature")
	if FileAccess.file_exists("res://assets.sparsepck"):
		_report.sparse_index_loaded = ProjectSettings.load_resource_pack("res://assets.sparsepck",false)
		_check(_report.sparse_index_loaded,"actual APK sparse index could not be loaded by Godot")
	_report.android_tv = OS.has_feature("android_tv")
	_report.application_name = ProjectSettings.get_setting_with_override("application/config/name")
	_report.effective_renderer = ProjectSettings.get_setting_with_override("rendering/renderer/rendering_method")
	_report.viewport = [ProjectSettings.get_setting("display/window/size/viewport_width"),ProjectSettings.get_setting("display/window/size/viewport_height")]
	_report.fullscreen = ProjectSettings.get_setting_with_override("display/window/size/mode") == Window.MODE_FULLSCREEN
	var entry := str(ProjectSettings.get_setting("application/run/main_scene",""))
	if entry.begins_with("uid://"):
		var identity := ResourceUID.text_to_id(entry)
		if ResourceUID.has_id(identity):
			entry = ResourceUID.get_id_path(identity)
	_report.main_scene = entry
	_check(entry == "res://scenes/race_app.tscn","exported configured entry point must be the complete race application")
	_check(_report.application_name == "Race: Time Attack","wrong TV application name")
	_check(_report.effective_renderer == "gl_compatibility" and ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile") == "gl_compatibility","exported TV/native renderer mismatch")
	_check(_report.viewport == [1920,1080] and _report.fullscreen,"exported 1080p/fullscreen settings missing")
	var catalog_path := "res://scripts/race_tracks.gd"
	if not _check(ResourceLoader.exists(catalog_path),"trusted circuit catalog missing from actual payload"):
		await _finish()
		return
	var catalog := load(catalog_path) as Script
	if not _check(catalog != null and catalog.can_instantiate() and catalog.has_method("get_track"),"exported circuit catalog is invalid"):
		await _finish()
		return
	var tracks: Array[Dictionary] = [
		{"id":"sochi-2021","manifest":"res://assets/track/track_manifest.json","scene":"res://assets/track/sochi_2021.glb"},
		{"id":"monza-2026","manifest":"res://assets/track/monza_2026/track_manifest.json","scene":"res://assets/track/monza_2026/monza_2026.glb"}]
	for track in tracks:
		var catalog_entry: Dictionary = catalog.get_track(track.id)
		_check(catalog_entry.get("manifest_path") == track.manifest and catalog_entry.get("scene_path") == track.scene,"exported catalog paths mismatch: "+str(track.id))
		if not _check(FileAccess.file_exists(track.manifest),"track JSON missing from actual payload: "+str(track.id)):
			await _finish()
			return
		var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(track.manifest))
		_check(manifest is Dictionary and manifest.get("circuit_id") == track.id and manifest.get("schema_version") == 1,"actual track JSON invalid: "+str(track.id))
	var legal := FileAccess.get_file_as_string("res://assets/legal/third_party_notices.txt")
	_check(legal.contains("OpenStreetMap") and legal.contains("dark_igorek") and legal.contains("CC BY"),"offline attribution missing from payload")
	if not _errors.is_empty():
		await _finish()
		return
	for path in ["res://assets/track/sochi_2021.glb","res://assets/track/monza_2026/monza_2026.glb","res://assets/cars/mclaren_mp45.glb"]:
		if not _check(ResourceLoader.exists(path),"resource/remap missing: "+path):
			await _finish()
			return
		var packed := load(path) as PackedScene
		if not _check(packed != null,"resource/remap target missing: "+path):
			await _finish()
			return
		var model := packed.instantiate()
		_inspect_meshes(model)
		model.free()
	_report.track_ids = ["sochi-2021","monza-2026"]
	_check(_report.mesh_count > 0 and _report.material_count > 0 and _report.texture_count > 0,"models/materials/textures did not load")
	var store_script := load("res://scripts/race_store.gd") as Script
	var app_scene := load(entry) as PackedScene
	if not _check(store_script != null and app_scene != null,"exported store/app failed to load") or not _errors.is_empty():
		await _finish()
		return
	_store = store_script.new(_save_path)
	_app = app_scene.instantiate()
	if not _check(_app.has_method("configure") and _app.has_method("select_track"),"exported app script/dependencies invalid"):
		await _finish()
		return
	_app.configure(_store)  # Isolated path before the application enters the tree.
	root.add_child(_app)
	for frame in range(3):
		await process_frame
	if not _check(_app.get_state().screen == "tracks","exported app must begin on circuit selection") or not _check(_app.continue_to_profiles().get("ok",false),"exported default circuit must proceed to shared profiles"):
		await _finish()
		return
	var created: Dictionary = _app.create_profile("Payload Probe")
	if not _check(created.get("ok",false),"actual exported store could not commit isolated profile"):
		await _finish()
		return
	_app.request_leave("tracks")
	for track in tracks:
		if not _check(_app.select_track(track.id).get("ok",false) and _app.continue_to_profiles().get("ok",false),"actual exported circuit navigation failed: "+str(track.id)):
			await _finish()
			return
		var started: Dictionary = _app.start_race()
		if not _check(started.get("ok",false),"actual exported app could not start physical race: "+str(track.id)):
			await _finish()
			return
		var runtime: Node = _app.get_runtime()
		if not _check(runtime != null,"actual runtime missing"):
			await _finish()
			return
		var car: CharacterBody3D = runtime.get_vehicle()
		var before := car.global_position
		for frame in range(8):
			await physics_frame
			_report.physics_frames += 1
		var state: Dictionary = runtime.snapshot()
		_report.phase = state.phase
		_report.driver_id = state.driver_id
		_report.track_runtime[track.id] = {"track_id":state.track_id,"phase":state.phase,"physics_frames":8}
		_check(state.track_id == track.id and _app.get_state().active_track_id == track.id,"exported runtime loaded wrong circuit")
		_check(state.phase == "roll_in" and car.global_position.distance_to(before) > 0,"exported physical rolling start did not move: "+str(track.id))
		_check(not _store.snapshot().profiles.is_empty() and _store.snapshot().profiles[0].id == state.driver_id,"exported race owner differs from committed profile")
		_app.request_leave("tracks")
		_app.confirm_leave(true)
		_check(_app.get_state().screen == "tracks" and _app.get_runtime() == null,"exported circuit switch did not release prior world")
	_report.payload_loaded = _errors.is_empty()
	await _finish()

func _inspect_meshes(node: Node) -> void:
	if node is MeshInstance3D and node.mesh != null:
		_report.mesh_count += 1
		for index in range(node.mesh.get_surface_count()):
			var material: Material = node.get_active_material(index)
			if not _check(material != null,"mesh surface has no loaded material"):
				continue
			_report.material_count += 1
			for property in material.get_property_list():
				if str(property.name).ends_with("_texture"):
					var texture: Variant = material.get(property.name)
					if texture is Texture2D:
						_check(texture.get_width() > 0 and texture.get_height() > 0,"exported texture is empty")
						_report.texture_count += 1
	for child in node.get_children():
		_inspect_meshes(child)

func _finish() -> void:
	if is_instance_valid(_app):
		_app.free()
	_app = null
	if _store != null:
		_store.close()
	_store = null
	for frame in range(3):
		await process_frame
	_report.errors = _errors
	var output := FileAccess.open(_report_path,FileAccess.WRITE)
	if output == null:
		print("ANDROID PAYLOAD: FAILED — cannot write report")
		quit(1)
		return
	output.store_string(JSON.stringify(_report,"  "))
	output.close()
	if _errors.is_empty() and _report.payload_loaded:
		print("ANDROID PAYLOAD: PASSED")
		quit(0)
	else:
		print("ANDROID PAYLOAD: FAILED — ","; ".join(_errors))
		quit(1)

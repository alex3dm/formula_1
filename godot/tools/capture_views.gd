extends SceneTree

## Real-render QA utility. Repositioning between named zones is screenshot
## setup only, never proof of a completed physical lap.
const Tracks = preload("res://scripts/race_tracks.gd")

func _initialize() -> void:
	call_deferred("_capture")

func _vector(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])

func _nearest(samples: Array, distance: float) -> Dictionary:
	var result: Dictionary = samples[0]
	for sample in samples:
		if absf(float(sample["s_m"]) - distance) < absf(float(result["s_m"]) - distance):
			result = sample
	return result

func _capture() -> void:
	var args := OS.get_cmdline_user_args()
	var track_index := args.find("--track")
	var track_id: String = args[track_index+1] if track_index >= 0 and track_index+1 < args.size() else Tracks.DEFAULT_ID
	var track := Tracks.get_track(track_id)
	if track.is_empty():
		push_error("Unknown track: "+track_id)
		quit(1)
		return
	var index := args.find("--output-dir")
	if index < 0:
		index = args.find("--output")  # Legacy Sochi capture command remains valid.
	if index < 0 or index + 1 >= args.size() or not args[index + 1].is_absolute_path():
		push_error("Use --output-dir <absolute_directory>")
		quit(1)
		return
	if DisplayServer.get_name() == "headless":
		push_error("Screenshot verification requires the real renderer, not --headless")
		quit(1)
		return
	var output: String = args[index + 1]
	var marker := output.path_join("capture_manifest.json")
	if FileAccess.file_exists(marker):
		var previous: Variant = JSON.parse_string(FileAccess.get_file_as_string(marker))
		if not previous is Dictionary or previous.get("generator_owner") != track.generator_owner or previous.get("track_id","sochi-2021") != track_id:
			push_error("Refusing a foreign screenshot output")
			quit(1)
			return
	elif DirAccess.dir_exists_absolute(output):
		for filename in DirAccess.get_files_at(output):
			if filename.ends_with(".png"):
				push_error("Existing images without an ownership marker will not be overwritten")
				quit(1)
				return
	if DirAccess.make_dir_recursive_absolute(output) != OK:
		push_error("Cannot create screenshot directory")
		quit(1)
		return
	var report := {"generator_owner": track.generator_owner, "track_id":track_id,
		"glb_sha256":FileAccess.get_sha256(track.scene_path),
		"manifest_sha256":FileAccess.get_sha256(track.manifest_path),
		"car_sha256":FileAccess.get_sha256("res://assets/cars/mclaren_mp45.glb"),
		"renderer":RenderingServer.get_current_rendering_method(),"device":RenderingServer.get_video_adapter_name(),
		"setup": "zone repositioning for views only, not lap QA", "captures": []}
	var file := FileAccess.open(marker, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	var packed := load("res://scenes/main.tscn") as PackedScene
	var main := packed.instantiate() as Node3D
	var configured: Dictionary = main.get_node("TrackRoot").configure_track(track_id)
	if not configured.ok:
		push_error("Capture track configuration failed: "+str(configured.error))
		main.free()
		quit(1)
		return
	root.add_child(main)
	var car := main.get_node("TestVehicle") as CharacterBody3D
	car.set("read_player_input", false)
	var rig := main.get_node("CameraRig")
	var manifest: Dictionary = main.get_node("TrackRoot").call("get_manifest")
	if manifest.get("circuit_id") != track_id:
		push_error("Capture did not load selected circuit")
		main.free()
		quit(1)
		return
	for i in range(60):
		await process_frame
	var zones := {
		"start": {"position": manifest["spawn_position"], "forward": manifest["spawn_forward"]},
		"turn3": _nearest(manifest["route_samples"], 1630.0),
		"pit": _nearest(manifest["pit_samples"], 540.0),
		"final": _nearest(manifest["route_samples"], 5660.0)
	}
	if track_id == "monza-2026":
		zones = {"start":{"position":manifest.spawn_position,"forward":manifest.spawn_forward},
			"pit":_nearest(manifest.pit_samples,400),"underpass-approach":_nearest(manifest.route_samples,3420),
			"underpass":_nearest(manifest.route_samples,3455)}
		for turn in manifest.turns:
			zones["turn%02d" % int(turn.id)] = _nearest(manifest.route_samples,maxf(0,float(turn.s_m)-18))
	var names := ["top", "chase", "cockpit"]
	for zone in zones:
		var point: Dictionary = zones[zone]
		var pose := Transform3D(Basis.looking_at(_vector(point["forward"]), Vector3.UP), _vector(point["position"]) + Vector3.UP * 0.2)
		car.call("reset_to", pose)
		for i in range(25):
			await physics_frame
		car.call("set_controls", 0.35, 0.0)
		for i in range(30):
			await physics_frame
		for mode in range(3):
			rig.call("set_mode", mode)
			for i in range(3):
				await physics_frame
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			if image == null or image.get_size() != Vector2i(1920, 1080):
				push_error("Capture is not the required internal 1920x1080")
				quit(1)
				return
			var name: String = str(zone) + "-" + names[mode] + ".png"
			if image.save_png(output.path_join(name)) != OK:
				push_error("Failed to save rendered screenshot")
				quit(1)
				return
			report["captures"].append({"file": name, "mode": rig.call("get_mode_label"),
				"speed_kph": car.call("get_speed_kph"), "width": image.get_width(), "height": image.get_height()})
			print("CAPTURE: ", name, " speed=", car.call("get_speed_kph"))
	file = FileAccess.open(marker, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	main.queue_free()
	await process_frame
	print("CAPTURES: PASSED (",report.captures.size()," actual rendered images, ",track_id,")")
	quit(0)

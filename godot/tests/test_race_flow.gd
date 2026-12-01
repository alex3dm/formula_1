extends RefCounted

const Store = preload("res://scripts/race_store.gd")
const Driver = preload("res://tests/qa_lap.gd")
const Events = preload("res://tests/fixtures/tv_events.gd")

class MotionAudit extends Node:
	var car: CharacterBody3D
	var runtime: Node
	var driver: RefCounted
	var previous := Vector3.ZERO
	var distance_m := 0.0
	var maximum_step_m := 0.0
	var elapsed_s := 0.0
	var discontinuous := false
	var timed_out := false
	var snapshots: Array[Dictionary] = []
	func _ready() -> void:
		process_physics_priority = 100
		previous = car.global_position
	func _physics_process(delta: float) -> void:
		var position := car.global_position
		var step := position.distance_to(previous)
		distance_m += step
		maximum_step_m = maxf(maximum_step_m,step)
		discontinuous = discontinuous or not position.is_finite() or step > 72.0*delta+0.25
		previous = position
		elapsed_s += delta
		var state: Dictionary = runtime.snapshot()
		if snapshots.is_empty() or snapshots[-1].lap_number != state.lap_number or snapshots[-1].phase != state.phase:
			snapshots.append(state.duplicate(true))
		if state.completed:
			driver.stop_requested = true
		if elapsed_s >= 1800.0:
			timed_out = true
			driver.stop_requested = true

func run(tree: SceneTree, t: RefCounted) -> void:
	await test_three_real_laps_keep_track_and_owner(tree,t)

func test_three_real_laps_keep_track_and_owner(tree: SceneTree, t: RefCounted) -> void:
	await _run_flow(tree,t,false)
	await _run_flow(tree,t,true)
	await _run_flow(tree,t,false,"monza-2026")

func _run_flow(tree: SceneTree, t: RefCounted, tv_mode: bool, track_id: String = "sochi-2021") -> void:
	var directory := "user://race-flow-"+str(OS.get_process_id())+"-"+str(Time.get_ticks_usec())
	var path := directory+"/save.json"
	var store := Store.new(path)
	t.expect(store.open().ok,"isolated flow store opens")
	var created := store.create_profile("Физический тест")
	var another := store.create_profile("Другой гонщик")
	t.expect(created.ok and another.ok,"two real saved test profiles")
	if not created.ok or not another.ok:
		return
	var app := (load("res://scenes/race_app.tscn") as PackedScene).instantiate()
	app.configure(store)
	if tv_mode:
		t.expect(app.has_method("configure_platform"),"TV physical flow has an injectable platform")
		if not app.has_method("configure_platform"):
			app.free()
			store.close()
			return
		app.configure_platform(true,true)
	tree.root.add_child(app)
	await tree.process_frame
	t.expect(app.select_track(track_id).ok,"physical flow selects its actual circuit")
	t.expect(app.continue_to_profiles().ok,"physical flow passes default circuit selection before choosing driver")
	t.expect(app.select_profile(created.profile.id).ok and app.start_race().ok,"real application starts chosen driver")
	var runtime: Node = app.get_runtime()
	runtime.set("player_input_enabled",false)
	for tick in range(300):
		await tree.physics_frame
		if runtime.snapshot().phase == "running":
			break
	t.expect(runtime.snapshot().phase == "running","physical rolling start completed")
	var car := runtime.get_vehicle() as TestVehicle
	if tv_mode:
		var before: Dictionary = runtime.snapshot()
		app.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		for tick in range(90):
			await tree.process_frame
		app.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		t.expect(app.get_state().screen == "pause" and runtime.snapshot().elapsed_lap_ms == before.elapsed_lap_ms,"TV full flow excludes background time and requires resume")
		t.expect(await Events.navigate(tree,app.get_node("Menu/PausePage/RescueButton")),"TV full flow reaches pause recovery by remote")
		await Events.tap_key(tree,KEY_ENTER)
		t.expect(runtime.snapshot().phase == "running" and car.get_rescue_count() == 1,"TV physical flow starts after one authorized recovery")
		t.expect(runtime.snapshot().driver_id == before.driver_id and runtime.snapshot().lap_times_ms == before.lap_times_ms,"TV recovery keeps owner and existing laps")
	var resets_before: int = car.call("get_reset_count")
	var rescues_before: int = car.call("get_rescue_count")
	var finish_count := [0]
	runtime.finished.connect(func(_result: Dictionary) -> void: finish_count[0] += 1)
	var driver := Driver.new()
	var audit := MotionAudit.new()
	audit.car = car
	audit.runtime = runtime
	audit.driver = driver
	tree.root.add_child(audit)
	var manifest: Dictionary = runtime.get_node("World/TrackRoot").call("get_manifest")
	var reports: Array[Dictionary] = []
	for attempt in range(4):
		if runtime.snapshot().completed or audit.timed_out:
			break
		driver.stop_requested = false
		var report: Dictionary = await driver.run_lap(tree,car,manifest,480.0)
		t.expect(report.get("track_id") == track_id,"physical driver report identifies its actual circuit")
		var brief := {"qa_completed":report.completed,"cancelled":report.get("cancelled",false),"elapsed_s":report.elapsed_seconds,"failures":report.failures}
		reports.append(brief)
		print("RACE FLOW DRIVER: ",JSON.stringify(brief)," GAME: ",JSON.stringify(runtime.snapshot()))
		t.expect(report.failures.is_empty(),"strict driver observed no physical fault: "+str(report.failures))
		if not report.failures.is_empty() or (not report.completed and not report.get("cancelled",false)):
			break
	var final: Dictionary = runtime.snapshot()
	t.expect(final.completed and final.lap_times_ms.size() == 3,"real motion completes exactly three game laps")
	for ms in final.lap_times_ms:
		t.expect(ms > 0,"positive measured lap duration")
	var expected_m := 3.0*float(manifest.measured_length_m)
	t.expect(final.get("track_id") == track_id and app.get_state().active_track_id == track_id,"three real laps retain original track")
	t.expect(absf(audit.distance_m-expected_m) < expected_m*0.03,"independent body distance covers three full laps")
	t.expect(not audit.discontinuous and not audit.timed_out,"no teleports or timeout during timed driving")
	t.expect(car.call("get_reset_count") == resets_before and car.call("get_rescue_count") == rescues_before,"no reset or rescue during continuous flow")
	t.expect(finish_count[0] == 1,"finish signal emitted once")
	var stop_position := car.global_position
	for tick in range(60):
		await tree.physics_frame
	t.expect(car.global_position.is_equal_approx(stop_position) and finish_count[0] == 1,"finish freezes real car and has no fourth lap")
	t.expect(app.get_state().screen == "results" and app.get_state().save_status == "saved","real finish saved and displayed by app")
	store.close()
	var reopened := Store.new(path)
	t.expect(reopened.open().ok,"save reopens after full flow")
	var history := reopened.history(created.profile.id,track_id)
	var other_track := "sochi-2021" if track_id == "monza-2026" else "monza-2026"
	t.expect(history.size() == 1 and reopened.history(another.profile.id,track_id).is_empty() and reopened.history(created.profile.id,other_track).is_empty(),"one complete result with original owner/circuit only")
	if history.size() == 1:
		t.expect(history[0].lap_times_ms == final.lap_times_ms,"restart restores each actual measured time")
	var artifact_dir := ProjectSettings.globalize_path("res://").get_base_dir().path_join(".verification")
	if tv_mode:
		artifact_dir = artifact_dir.path_join("android-tv")
	elif track_id == "monza-2026":
		artifact_dir = artifact_dir.path_join("monza-2026")
	DirAccess.make_dir_recursive_absolute(artifact_dir)
	var artifact := FileAccess.open(artifact_dir.path_join("tv-race-flow.json" if tv_mode else "race-flow.json"),FileAccess.WRITE)
	if artifact != null:
		artifact.store_string(JSON.stringify({"save":store.snapshot(),"game":final,"snapshots":audit.snapshots,"distance_m":audit.distance_m,"maximum_step_m":audit.maximum_step_m,"driver_reports":reports,"tv_pause_recovery":tv_mode,"rescue_count":car.get_rescue_count()},"  "))
		artifact.close()
	print("RACE FLOW: ",JSON.stringify({"track_id":track_id,"completed":final.completed,"lap_times_ms":final.lap_times_ms,"distance_m":audit.distance_m,"maximum_step_m":audit.maximum_step_m,"finish_count":finish_count[0],"tv_pause_recovery":tv_mode}))
	audit.queue_free()
	app.queue_free()
	await tree.process_frame
	for suffix in ["",".tmp",".bak",".bak.tmp"]:
		if FileAccess.file_exists(path+suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path+suffix))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(directory))

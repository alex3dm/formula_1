extends RefCounted

var session_script: Script

func _started() -> RefCounted:
	var session: RefCounted = session_script.new()
	session.begin("ivan",400.0,390.0)
	session.tick(1.0,10.0,0.5)
	return session

func _lap(session: RefCounted) -> void:
	for s in [110.0,210.0,310.0]:
		session.tick(1.0,s)
	session.tick(1.0,10.0,0.9)

func _sampled(dt: float) -> Array:
	var session := _started()
	var next_cross := 3.9
	for index in range(ceili(12.0/dt)):
		var before := index*dt
		var after := (index+1)*dt
		var fraction := -1.0
		if after >= next_cross-0.0000001:
			fraction = clampf((next_cross-before)/dt,0.0,1.0)
			next_cross += 4.0
		session.tick(dt,fposmod(10.0+100.0*after,400.0),fraction)
		if session.snapshot().completed:
			break
	return session.result().lap_times_ms

func run(_tree: SceneTree, t: RefCounted) -> void:
	session_script = load("res://scripts/race_session.gd") as Script
	t.expect(session_script != null and session_script.can_instantiate(), "race session implementation exists")
	if session_script == null or not session_script.can_instantiate():
		return
	var session := _started()
	t.expect(session.snapshot().lap_number == 1 and session.snapshot().lap_times_ms.is_empty(), "first crossing starts not finishes")
	t.expect(session.snapshot().elapsed_lap_ms == 500, "subtick lead-in excluded")
	t.expect(not session.begin("marina",400.0,390.0).ok and session.snapshot().driver_id == "ivan", "running owner immutable")
	for lap in range(3):
		_lap(session)
	t.expect(session.result().lap_times_ms == [4400,4000,4000], "three exact interpolated laps")
	session.tick(99.0,210.0)
	t.expect(session.result().lap_times_ms == [4400,4000,4000], "no fourth lap or post-finish clock")
	var stationary := _started()
	stationary.tick(2.0,10.0)
	t.expect(stationary.snapshot().elapsed_lap_ms == 2500, "stationary car spends time")
	stationary.set_paused(true)
	stationary.tick(30.0,110.0)
	stationary.set_paused(false)
	t.expect(stationary.snapshot().elapsed_lap_ms == 2500, "pause excludes time and motion")
	var before: Dictionary = stationary.snapshot()
	for bad in [NAN,INF,-1.0]:
		stationary.tick(bad,10.0)
		stationary.tick(1.0,bad)
	t.expect(stationary.snapshot() == before, "invalid values cannot corrupt state")
	var bounced := _started()
	for s in [398.0,2.0,398.0,2.0]:
		bounced.tick(1.0,s,0.5 if s == 2.0 else -1.0)
	t.expect(bounced.snapshot().lap_times_ms.is_empty(), "line bouncing earns no lap")
	var backtracked := _started()
	for s in [110.0,210.0,310.0,210.0,110.0,10.0,398.0]:
		backtracked.tick(1.0,s)
	backtracked.tick(1.0,2.0,0.5)
	t.expect(backtracked.snapshot().lap_times_ms.is_empty() and not backtracked.snapshot().finish_armed,"armed reverse return and forward recrossing do not complete a lap")
	for s in [102.0,202.0,302.0]:
		backtracked.tick(1.0,s)
	backtracked.tick(1.0,2.0,0.98)
	t.expect(backtracked.snapshot().lap_times_ms.size() == 1,"forward revolution still finishes after rejected reverse recrossing")
	var retained := _started()
	for s in [110.0,210.0,310.0]:
		retained.tick(1.0,s)
	retained.tick(1.0,110.0,-1.0,true)
	t.expect(retained.snapshot().finish_armed,"explicit recovery retains progress rather than treating relocation as backtracking")
	for s in [210.0,310.0,398.0]:
		retained.tick(1.0,s)
	retained.tick(1.0,2.0,0.5)
	t.expect(retained.snapshot().lap_times_ms.size() == 1,"recovered lap finishes on the next natural line crossing")
	var rescue := _started()
	for s in [110.0,210.0,310.0,395.0]:
		rescue.tick(1.0,s)
	t.expect(rescue.snapshot().finish_armed, "full progress arms finish")
	rescue.tick(1.0,395.0,0.5,true)
	t.expect(rescue.snapshot().lap_times_ms.is_empty() and rescue.snapshot().finish_armed, "rescue crossing ignored and progress retained")
	t.expect(rescue.snapshot().elapsed_lap_ms == 5500, "rescue does not stop clock")
	rescue.tick(1.0,5.0,0.5)
	t.expect(rescue.snapshot().lap_times_ms == [6000] and rescue.snapshot().lap_number == 2, "natural crossing after rescue finishes once")
	var cut := _started()
	cut.tick(1.0,190.0)
	cut.tick(1.0,310.0)
	cut.tick(1.0,10.0,0.9)
	t.expect(cut.snapshot().lap_times_ms == [3400], "continuous corner shortcut still counts")
	cut.cancel()
	t.expect(cut.result().is_empty(), "incomplete attempt never becomes saved result")
	var rolling: RefCounted = session_script.new()
	rolling.begin("ivan",400.0,390.0)
	rolling.set_paused(true)
	rolling.tick(10.0,10.0,0.5)
	rolling.set_paused(false)
	t.expect(rolling.snapshot().phase == "roll_in", "pause restores lead-in phase")
	t.expect(_sampled(1.0/60.0) == [4400,4000,4000] and _sampled(1.0/120.0) == [4400,4000,4000], "clock independent of observation frequency")

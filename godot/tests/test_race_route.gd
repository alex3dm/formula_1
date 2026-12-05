extends RefCounted

const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")

func test_corner_limit_leads_and_releases(script: Script, t: RefCounted) -> void:
	var route: RefCounted = script.new()
	t.expect(route.configure(Fixtures.rect_manifest()).ok, "speed profile accepts the rectangular track")
	var early: float = route.corner_speed_limit_mps(24.0,"main")
	var approach: float = route.corner_speed_limit_mps(40.0,"main")
	var apex: float = route.corner_speed_limit_mps(50.0,"main")
	t.expect(is_finite(early) and early > approach and approach > apex, "a tight bend lowers the limit before the apex")
	t.expect(apex > 0.0 and apex < 8.0, "tight apex has a usable low speed")
	t.expect(route.corner_speed_limit_mps(65.0,"main") > apex, "the limit recovers after the corner")

	var large := Fixtures.rect_manifest()
	for row: Dictionary in large.route_samples:
		row.s_m = float(row.s_m)*10.0
		row.position = [row.position[0]*10.0,row.position[1]*10.0,row.position[2]*10.0]
	large.measured_length_m = 4000.0
	large.pit_samples = []
	t.expect(route.configure(large).ok, "speed profile accepts the scaled track")
	t.expect(route.corner_speed_limit_mps(0.0,"main") > 72.0, "a distant turn does not limit full speed on the straight")

func test_corner_limit_wraps_with_control_offset(script: Script, t: RefCounted) -> void:
	var original: RefCounted = script.new()
	t.expect(original.configure(Fixtures.rect_manifest()).ok, "original speed profile configured")
	var shifted := Fixtures.rect_manifest()
	var rows: Array = shifted.route_samples
	var rotated_rows: Array[Dictionary] = []
	for i in range(rows.size()):
		var row: Dictionary = rows[(i+20)%rows.size()]
		row.s_m = fposmod(float(row.s_m)-40.0,400.0)
		rotated_rows.append(row)
	shifted.route_samples = rotated_rows
	shifted.line_annotations.control_line_s_m = 4.0
	var rotated: RefCounted = script.new()
	t.expect(rotated.configure(shifted).ok, "speed profile accepts the shifted route and timing line")
	var expected: float = original.corner_speed_limit_mps(38.0,"main")
	var actual: float = rotated.corner_speed_limit_mps(394.0,"main")
	t.expect(is_finite(actual) and is_equal_approx(actual,expected), "the upcoming corner keeps its braking limit across the sample seam")
	t.expect(is_equal_approx(rotated.corner_speed_limit_mps(-6.0,"main"),actual), "negative progress wraps to the same speed limit")
	t.expect(rotated.corner_speed_limit_mps(394.0,"pit") == INF, "pit has no corresponding main-ring speed limit")
	t.expect(rotated.corner_speed_limit_mps(NAN,"main") == INF, "invalid position leaves speed unrestricted")
	t.expect(not rotated.configure({}).ok and rotated.corner_speed_limit_mps(394.0,"main") == INF, "failed reconfiguration cannot reuse the previous profile")

func test_gentle_curva_grande_does_not_limit_speed(script: Script, t: RefCounted) -> void:
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/track/monza_2026/track_manifest.json"))
	var route: RefCounted = script.new()
	t.expect(route.configure(manifest).ok, "Monza speed profile configured")
	t.expect(route.corner_speed_limit_mps(1367.0,"main") > 72.0, "Curva Grande does not cap the car's maximum speed")

func run(_tree: SceneTree, t: RefCounted) -> void:
	var script := load("res://scripts/race_route.gd") as Script
	t.expect(script != null and script.can_instantiate(), "route implementation exists")
	if script == null or not script.can_instantiate():
		return
	var route: RefCounted = script.new()
	t.expect(route.configure(Fixtures.rect_manifest()).ok, "rectangular route accepted")
	t.expect(is_equal_approx(route.crossing_fraction(Vector3(0,0,2),Vector3(0,0,-2)),0.5), "forward line fraction")
	t.expect(route.crossing_fraction(Vector3(0,0,-2),Vector3(0,0,2)) < 0, "reverse is not a finish")
	t.expect(route.crossing_fraction(Vector3(100,0,2),Vector3(100,0,-2)) < 0, "opposite branch excluded")
	t.expect(route.crossing_fraction(Vector3(-12,0,2),Vector3(-12,0,-2)) >= 0, "pit timing supported")
	for s in [398.0,2.0]:
		var rescue: Dictionary = route.recovery_point(Vector3(0,0,-2),s,true)
		t.expect(is_equal_approx(rescue.s_m,395.0), "armed rescue returns before timing line")
	t.expect(route.point_at(-100.0).pose.origin.is_equal_approx(route.point_at(300.0).pose.origin), "wrapped sampling")
	var cut: Dictionary = route.project(Vector3(8,0,-20),20.0)
	t.expect(is_equal_approx(cut.s_m,20.0) and cut.outside_m > 0, "corner cut stays a valid projection")
	var branch: Dictionary = route.project(Vector3(100,0,0),10.0)
	t.expect(absf(wrapf(branch.s_m-10.0,-200.0,200.0)) <= 150.001, "local hint prevents distant branch jump")
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/track/track_manifest.json"))
	var actual: RefCounted = script.new()
	t.expect(actual.configure(manifest).ok, "actual track accepted")
	var before: Vector3 = actual.point_at(-2.0).pose.origin
	var after: Vector3 = actual.point_at(2.0).pose.origin
	t.expect(actual.crossing_fraction(before,after) >= 0, "actual control line times lap")
	t.expect(actual.crossing_fraction(actual.point_at(198.0).pose.origin,actual.point_at(202.0).pose.origin) < 0, "separate race start is not timing line")
	var remote_from := Vector3(-10.65735245,0.2,-236.86798096)
	var remote_to := Vector3(-11.07798099,0.2,-237.13829041)
	var remote_start: Dictionary = actual.project(remote_from,5504.689)
	var remote_end: Dictionary = actual.project(remote_to,remote_start.s_m)
	t.expect(remote_start.outside_m <= 0 and remote_end.outside_m <= 0,"remote crossing reproduction stays on the actual road")
	var remote_fraction: float = actual.crossing_fraction(remote_from,remote_to)
	t.expect(remote_fraction < 0,"sideways motion 346m before control line is not a crossing")
	var session := preload("res://scripts/race_session.gd").new()
	session.begin("ivan",actual.get_length_m(),actual.get_length_m()-1.0)
	session.tick(0.1,1.0,0.5)
	for s in range(101,5502,100):
		session.tick(1.0,float(s))
	session.tick(1.0,remote_start.s_m)
	session.tick(1.0,remote_end.s_m,remote_fraction)
	t.expect(session.snapshot().lap_times_ms.is_empty(),"armed session cannot finish on the remote branch")
	var pit_crossed := false
	var last_position := Vector3.ZERO
	var hint := 5419.0
	for index in range(manifest.pit_samples.size()):
		var raw: Array = manifest.pit_samples[index].position
		var position := Vector3(raw[0],raw[1],raw[2])
		var projected: Dictionary = actual.project(position,hint,"pit")
		if index > 0:
			var advance := wrapf(float(projected.s_m)-hint,-actual.get_length_m()/2.0,actual.get_length_m()/2.0)
			t.expect(advance >= -0.01 and advance < 10.0, "pit progress continuous")
			pit_crossed = pit_crossed or actual.crossing_fraction(last_position,position) >= 0
		hint = projected.s_m
		last_position = position
	t.expect(pit_crossed, "actual pit path intersects timing gate")
	t.expect(not script.new().configure({}).ok, "invalid track rejected")
	var has_corner_limits := route.has_method("corner_speed_limit_mps")
	t.expect(has_corner_limits, "route provides a preview speed limit for the approaching corner")
	if has_corner_limits:
		test_corner_limit_leads_and_releases(script,t)
		test_corner_limit_wraps_with_control_offset(script,t)
		test_gentle_curva_grande_does_not_limit_speed(script,t)

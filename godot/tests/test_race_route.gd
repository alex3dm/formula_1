extends RefCounted

const Fixtures = preload("res://tests/fixtures/race_fixtures.gd")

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

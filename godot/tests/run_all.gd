extends SceneTree

const Helpers = preload("res://tests/test_helpers.gd")
const SUITES := {
	"import":"res://tests/test_import.gd", "vehicle":"res://tests/test_vehicle.gd",
	"cameras":"res://tests/test_cameras.gd", "integration":"res://tests/test_integration.gd",
	"race_records":"res://tests/test_race_records.gd", "race_store":"res://tests/test_race_store.gd",
	"race_route":"res://tests/test_race_route.gd", "race_session":"res://tests/test_race_session.gd",
	"race_drive":"res://tests/test_race_drive.gd", "race_menu":"res://tests/test_race_menu.gd",
	"race_app":"res://tests/test_race_app.gd", "race_flow":"res://tests/test_race_flow.gd",
	"tv_input":"res://tests/test_tv_input.gd", "tv_menu":"res://tests/test_tv_menu.gd",
	"tv_keyboard":"res://tests/test_tv_keyboard.gd",
	"tv_app":"res://tests/test_tv_app.gd",
	"tv_rendering":"res://tests/test_tv_rendering.gd",
	"touch_input":"res://tests/test_touch_input.gd",
	"touch_state":"res://tests/test_touch_state.gd",
	"touch_ui":"res://tests/test_touch_ui.gd",
	"touch_menu":"res://tests/test_touch_menu.gd",
	"touch_app":"res://tests/test_touch_app.gd",
	"track_loading":"res://tests/test_track_loading.gd",
	"track_menu":"res://tests/test_track_menu.gd",
	"track_app":"res://tests/test_track_app.gd",
	"multitrack_routes":"res://tests/test_multitrack_routes.gd",
}

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t := Helpers.new()
	var args := OS.get_cmdline_user_args()
	var selected := "all"
	var index := args.find("--suite")
	if index >= 0 and index + 1 < args.size():
		selected = args[index + 1]
	var names: Array = SUITES.keys() if selected == "all" else [selected]
	for suite_name in names:
		print("SUITE ", suite_name, ": RUNNING")
		t.expect(SUITES.has(suite_name), "known test suite: " + str(suite_name))
		if not SUITES.has(suite_name):
			continue
		var script := load(SUITES[suite_name]) as Script
		var runnable := script != null and script.can_instantiate()
		t.expect(runnable, "suite script loaded: " + str(suite_name))
		if not runnable:
			continue
		var suite: RefCounted = script.new()
		var before_checks: int = t.check_count
		var before_failures: int = t.failure_count
		await suite.call("run", self, t)
		var count: int = t.check_count - before_checks
		t.expect(count > 0, "suite " + str(suite_name) + " has zero checks")
		print("SUITE %s: %s (%d checks)" % [suite_name,
			"PASSED" if count > 0 and t.failure_count == before_failures else "FAILED", count])
	if t.check_count == 0:
		print("GODOT TESTS: FAILED (zero checks)")
		quit(1)
	elif t.failure_count > 0:
		print("GODOT TESTS: FAILED (%d failures / %d checks)" % [t.failure_count, t.check_count])
		quit(1)
	else:
		print("GODOT TESTS: PASSED (%d checks)" % t.check_count)
		quit(0)

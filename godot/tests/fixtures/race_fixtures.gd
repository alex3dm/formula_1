extends RefCounted

static func run_record(id: String, owner: String, number: int, laps: Array, utc: String = "2026-11-11T12:00:00Z") -> Dictionary:
	return {"id": id, "driver_id": owner, "profile_run_number": number,
		"finished_at_utc": utc, "track_id": "sochi-2021", "ruleset_version": 1,
		"lap_times_ms": laps.duplicate()}

static func document_with_history() -> Dictionary:
	return {"schema_version": 1, "last_profile_id": "ivan", "profiles": [
		{"id": "ivan", "name": "Иван", "created_at_utc": "2026-11-10T10:00:00Z"},
		{"id": "marina", "name": "Марина", "created_at_utc": "2026-11-10T11:00:00Z"}],
		"runs": [run_record("i1", "ivan", 1, [134330,132240,133002]),
			run_record("i2", "ivan", 2, [135107,133608,134420]),
			run_record("m1", "marina", 1, [138090,136503,139221])]}

static func next_run() -> Dictionary:
	return run_record("run-next", "ivan", 3, [134832,132516,131764])

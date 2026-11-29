class_name RaceTracks
extends RefCounted

# Paths are authored build inputs, never supplied by a save file or a menu row.
const DEFAULT_ID := "sochi-2021"
const _TRACKS := [
	{"id":"sochi-2021","name":"Сочи","country":"Россия","year":2021,
		"official_length_m":5848,"turn_count":18,"generator_owner":"sochi_2021",
		"scene_path":"res://assets/track/sochi_2021.glb",
		"manifest_path":"res://assets/track/track_manifest.json"},
	{"id":"monza-2026","name":"Монца","country":"Италия","year":2026,
		"official_length_m":5793,"turn_count":11,"generator_owner":"monza_2026",
		"scene_path":"res://assets/track/monza_2026/monza_2026.glb",
		"manifest_path":"res://assets/track/monza_2026/track_manifest.json"},
]

static func all() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry in _TRACKS:
		result.append(entry.duplicate(true))
	return result

static func get_track(track_id: String) -> Dictionary:
	for entry in _TRACKS:
		if entry.id == track_id:
			return entry.duplicate(true)
	return {}

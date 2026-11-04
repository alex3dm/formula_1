class_name TrackLoader
extends Node3D

const ASSET_PATH := "res://assets/track/sochi_2021.glb"
const MANIFEST_PATH := "res://assets/track/track_manifest.json"

var _track: Node3D
var _manifest: Dictionary = {}

func _ready() -> void:
	instantiate_track()

func get_manifest() -> Dictionary:
	if not _manifest.is_empty():
		return _manifest
	if not FileAccess.file_exists(MANIFEST_PATH):
		push_error("Track manifest is missing: " + MANIFEST_PATH)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST_PATH))
	if not parsed is Dictionary:
		push_error("Track manifest is not a JSON object")
		return {}
	var data: Dictionary = parsed
	if data.get("schema_version") != 1 or data.get("units") != "m" or data.get("circuit_id") != "sochi-2021":
		push_error("Unsupported metric Sochi track manifest")
		return {}
	_manifest = data
	return _manifest

func instantiate_track() -> Node3D:
	if is_instance_valid(_track):
		return _track
	if get_manifest().is_empty():
		return null
	var packed := load(ASSET_PATH) as PackedScene
	if packed == null:
		push_error("Unable to load imported GLB: " + ASSET_PATH)
		return null
	_track = packed.instantiate() as Node3D
	if _track == null:
		push_error("Imported GLB does not have a Node3D root")
		return null
	_track.name = "ImportedTrack"
	# Standard Blender GLB already maps (E,N,U) to (E,U,-N).
	add_child(_track)
	return _track

class_name RaceSession
extends RefCounted

var _phase := "idle"
var _before_pause := "idle"
var _owner := ""
var _length := 0.0
var _last_s := 0.0
var _progress := 0.0
var _milestones := 0
var _elapsed := 0.0
var _laps: Array[int] = []

func begin(driver_id: String, length_m: float, initial_s_m: float) -> Dictionary:
	if _phase in ["roll_in","running","paused"]:
		return {"ok":false,"error":"session_already_active"}
	if driver_id.is_empty() or not is_finite(length_m) or length_m <= 0 or not is_finite(initial_s_m) or initial_s_m < 0 or initial_s_m >= length_m:
		return {"ok":false,"error":"invalid_session_parameters"}
	_owner = driver_id
	_length = length_m
	_last_s = initial_s_m
	_phase = "roll_in"
	_elapsed = 0
	_progress = 0
	_milestones = 0
	_laps = []
	return {"ok":true}

func _advance_milestones() -> void:
	# Recompute from signed progress: ordinary reverse motion earns nothing.
	# Explicit recovery is handled before progress changes in tick().
	_milestones = 0
	while _milestones < 3 and _progress+0.000001 >= (_milestones+1)*_length*0.25:
		_milestones += 1

func tick(delta: float, s_m: float, crossing_fraction: float = -1.0, discontinuity: bool = false) -> void:
	if _phase not in ["roll_in","running"] or not is_finite(delta) or delta <= 0 or not is_finite(s_m) or s_m < 0 or s_m >= _length or not is_finite(crossing_fraction):
		return
	var advance := wrapf(s_m-_last_s,-_length*0.5,_length*0.5)
	_last_s = s_m
	if discontinuity:
		if _phase == "running":
			_elapsed += delta
		return
	var crossed := crossing_fraction >= 0.0 and crossing_fraction <= 1.0 and advance > 0.0
	if _phase == "roll_in":
		if crossed:
			_phase = "running"
			_elapsed = delta*(1.0-crossing_fraction)
			_progress = advance*(1.0-crossing_fraction)
			_advance_milestones()
		return
	_progress += advance
	_advance_milestones()
	if crossed and _milestones == 3:
		_laps.append(maxi(1,roundi((_elapsed+delta*crossing_fraction)*1000.0)))
		if _laps.size() == 3:
			_phase = "finished"
			_elapsed = 0
			return
		_elapsed = delta*(1.0-crossing_fraction)
		_progress = advance*(1.0-crossing_fraction)
		_milestones = 0
		_advance_milestones()
	else:
		_elapsed += delta

func set_paused(paused: bool) -> void:
	if paused and _phase in ["roll_in","running"]:
		_before_pause = _phase
		_phase = "paused"
	elif not paused and _phase == "paused":
		_phase = _before_pause

func cancel() -> void:
	if _phase in ["roll_in","running","paused"]:
		_phase = "cancelled"

func snapshot() -> Dictionary:
	var effective_phase := _before_pause if _phase == "paused" else _phase
	return {"phase":_phase,"driver_id":_owner,
		"lap_number":0 if effective_phase in ["idle","roll_in"] else mini(3,_laps.size()+1),
		"elapsed_lap_ms":roundi(_elapsed*1000.0),"lap_times_ms":_laps.duplicate(),
		"finish_armed":_milestones == 3,"completed":_phase == "finished"}

func result() -> Dictionary:
	return {"driver_id":_owner,"lap_times_ms":_laps.duplicate()} if _phase == "finished" else {}

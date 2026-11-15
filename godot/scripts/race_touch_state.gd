class_name RaceTouchState
extends RefCounted

const DEADZONE := 0.12
const ROLES := [&"steer",&"accelerate",&"brake",&"camera",&"pause"]
const DRIVE := [&"steer",&"accelerate",&"brake"]

var _zones: Dictionary = {}
var _center := Vector2.ZERO
var _half_travel := 1.0
var _valid := false
var _driving_enabled := false
var _touches: Dictionary = {}
var _owners: Dictionary = {}
var _steering := 0.0

func configure(zones: Dictionary, stick_center: Vector2, stick_half_travel: float) -> void:
	reset()
	_zones = zones.duplicate()
	_center = stick_center
	_half_travel = stick_half_travel
	_valid = _center.is_finite() and is_finite(_half_travel) and _half_travel > 0
	for role in ROLES:
		var rect: Variant = _zones.get(role)
		if not rect is Rect2 or not rect.has_area() or not rect.position.is_finite() or not rect.size.is_finite():
			_valid = false

func set_driving_enabled(enabled: bool) -> void:
	if enabled != _driving_enabled:
		reset()
	_driving_enabled = enabled

func reset() -> void:
	_touches.clear()
	_owners.clear()
	_steering = 0.0

func axes() -> Vector2:
	if not _valid or not _driving_enabled:
		return Vector2.ZERO
	var gas := 1.0 if _owners.has(&"accelerate") else 0.0
	var brake := 1.0 if _owners.has(&"brake") else 0.0
	return Vector2(gas-brake,_steering)

func owner(role: StringName) -> int:
	return int(_owners.get(role,-1))

func _result(handled: bool, command: StringName = &"") -> Dictionary:
	return {"handled":handled,"axes":axes(),"command":command}

func _forget(index: int) -> void:
	var role: StringName = _touches[index].role
	if owner(role) == index:
		_owners.erase(role)
	if role == &"steer":
		_steering = 0.0
	_touches.erase(index)

func _move(index: int, position: Vector2) -> void:
	var record: Dictionary = _touches[index]
	var role: StringName = record.role
	if role == &"steer":
		var amount := clampf((position.x-_center.x)/_half_travel,-1,1)
		_steering = 0.0 if absf(amount) <= DEADZONE else signf(amount)*(absf(amount)-DEADZONE)/(1.0-DEADZONE)
	elif role in [&"camera",&"pause"] and not (_zones[role] as Rect2).has_point(position):
		record.cancelled = true

func process_event(event: InputEvent) -> Dictionary:
	if not _valid or not (event is InputEventScreenTouch or event is InputEventScreenDrag):
		return _result(false)
	var index: int = event.index
	if index < 0:
		return _result(false)
	if event is InputEventScreenTouch and (not event.pressed or event.canceled):
		if not _touches.has(index):
			return _result(false)
		var record: Dictionary = _touches[index]
		var command: StringName = &""
		if not event.canceled and event.position.is_finite() and not record.cancelled:
			if record.role in [&"camera",&"pause"] and (_zones[record.role] as Rect2).has_point(event.position):
				command = &"camera_cycle" if record.role == &"camera" else &"race_back"
		_forget(index)
		return _result(true,command)
	if not event.position.is_finite():
		var owned := _touches.has(index)
		if owned:
			_forget(index)
		return _result(owned)
	if event is InputEventScreenDrag:
		if not _touches.has(index):
			return _result(false)
		_move(index,event.position)
		return _result(true)
	if _touches.has(index):
		return _result(true)
	for role in ROLES:
		if not (_zones[role] as Rect2).has_point(event.position):
			continue
		# Ignored fingers are still consumed until release, never handed off.
		if _owners.has(role) or (role in DRIVE and not _driving_enabled):
			_touches[index] = {"role":&"","cancelled":true}
		else:
			_touches[index] = {"role":role,"cancelled":false}
			_owners[role] = index
			_move(index,event.position)
		return _result(true)
	return _result(false)

class_name RaceTouchControls
extends Control

const State = preload("res://scripts/race_touch_state.gd")
const Layout = preload("res://scripts/race_touch_layout.gd")
const MINT := Color(0.47,0.94,0.76)
const INK := Color(0.94,0.98,0.98)

signal axes_changed(axes: Vector2)
signal command_requested(command: StringName)

var _state := State.new()
var _metrics: Dictionary = {}
var _zones: Dictionary = {}
var _metrics_provider: Callable
var _active := false
var _drive_enabled := false
var _last_axes := Vector2.ZERO
var _mouse_quarantine_until := -1

func configure(metrics_provider: Callable = Callable()) -> void:
	assert(not is_inside_tree(),"Configure controls before entering the tree")
	_metrics_provider = metrics_provider

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			reset())
	_refresh_metrics()
	visible = _active

func _refresh_metrics() -> void:
	var metrics: Dictionary = _metrics_provider.call() if _metrics_provider.is_valid() else Layout.canvas_metrics(self)
	set_layout_metrics(metrics)

func set_layout_metrics(metrics: Dictionary) -> void:
	if metrics == _metrics:
		return
	reset()
	_metrics = metrics.duplicate(true)
	_zones = Layout.zones(metrics.safe_rect)
	var stick: Rect2 = _zones[&"steer"]
	_state.configure(_zones,stick.get_center(),(stick.size.x-96*float(metrics.scale))*0.5)
	_state.set_driving_enabled(_drive_enabled)
	queue_redraw()

func set_context(active: bool, drive_enabled: bool) -> void:
	var drive := active and drive_enabled
	if active == _active and drive == _drive_enabled:
		visible = active
		return
	_active = active
	_drive_enabled = drive
	reset()
	_state.set_driving_enabled(drive)
	visible = active
	if active and is_inside_tree():
		_refresh_metrics()
	queue_redraw()

func reset() -> void:
	_state.reset()
	_last_axes = Vector2.ZERO
	axes_changed.emit(Vector2.ZERO)
	queue_redraw()

func get_zones() -> Dictionary:
	return _zones.duplicate()

func _process(_delta: float) -> void:
	if _active:
		_refresh_metrics()

func _consume_emulated_mouse(event: InputEvent) -> bool:
	if not event is InputEventMouse or event.device != InputEvent.DEVICE_ID_EMULATION:
		return false
	if Engine.get_process_frames() <= _mouse_quarantine_until:
		return true
	if _active and is_visible_in_tree():
		var point: Vector2 = get_global_transform_with_canvas().affine_inverse()*event.position
		for role in _zones:
			if (_zones[role] as Rect2).has_point(point) or _state.owner(role) >= 0:
				return true
	return false

func _input(event: InputEvent) -> void:
	if _consume_emulated_mouse(event):
		get_viewport().set_input_as_handled()
		return
	if not _active or not is_visible_in_tree() or not (event is InputEventScreenTouch or event is InputEventScreenDrag):
		return
	var local: InputEvent = event.duplicate()
	local.position = get_global_transform_with_canvas().affine_inverse()*event.position
	var result := _state.process_event(local)
	if not result.handled:
		return
	_mouse_quarantine_until = Engine.get_process_frames()+1
	get_viewport().set_input_as_handled()
	if result.axes != _last_axes:
		_last_axes = result.axes
		axes_changed.emit(_last_axes)
	queue_redraw()
	if result.command != &"":
		command_requested.emit(result.command)

func _box(rect: Rect2, held: bool, enabled: bool, radius: float = 18.0) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09,0.23,0.25,0.88) if held else Color(0.04,0.09,0.13,0.74 if enabled else 0.35)
	style.border_color = MINT if held else Color(0.78,0.89,0.9,0.7 if enabled else 0.3)
	style.set_border_width_all(maxi(1,roundi(2*float(_metrics.scale))))
	style.set_corner_radius_all(roundi(radius*float(_metrics.scale)))
	draw_style_box(style,rect)

func _text(rect: Rect2, text: String, font_size: int, color: Color = INK) -> void:
	var font := get_theme_default_font()
	var scaled := maxi(12,roundi(font_size*float(_metrics.scale)))
	var baseline := rect.get_center().y+(font.get_ascent(scaled)-font.get_descent(scaled))*0.5
	draw_string(font,Vector2(rect.position.x,baseline),text,HORIZONTAL_ALIGNMENT_CENTER,rect.size.x,scaled,color)

func _draw() -> void:
	if not _active or _zones.is_empty():
		return
	var s: float = _metrics.scale
	var stick: Rect2 = _zones[&"steer"]
	_box(stick,_state.owner(&"steer") >= 0,_drive_enabled,70)
	var center := stick.get_center()+Vector2(_state.axes().y*(stick.size.x-96*s)*0.5,0)
	draw_line(stick.get_center()-Vector2(100*s,0),stick.get_center()+Vector2(100*s,0),Color(0.7,0.85,0.84,0.4),s)
	draw_circle(center,48*s,Color(0.16,0.31,0.31,0.9))
	draw_arc(center,48*s,0,TAU,64,MINT if _drive_enabled else Color(0.5,0.6,0.6),2*s,true)
	_text(Rect2(center-Vector2(48,48)*s,Vector2(96,96)*s),"↔",28)
	_text(Rect2(Vector2(stick.position.x,stick.end.y+8*s),Vector2(stick.size.x,28*s)),"Поворот",17)
	for role in [&"accelerate",&"brake",&"camera",&"pause"]:
		var rect: Rect2 = _zones[role]
		var enabled := _drive_enabled if role in [&"accelerate",&"brake"] else true
		_box(rect,_state.owner(role) >= 0,enabled)
		var label: String = {&"accelerate":"ГАЗ",&"brake":"ТОРМОЗ",&"camera":"Камера",&"pause":"Ⅱ"}[role]
		_text(rect,label,22 if role != &"pause" else 34,MINT if role == &"accelerate" else INK)
		if role in [&"accelerate",&"brake"]:
			for line in range(3):
				var y := rect.position.y+(24+line*10)*s
				draw_line(Vector2(rect.get_center().x-18*s,y),Vector2(rect.get_center().x+18*s,y),Color(0.7,0.85,0.84,0.6),2*s)

func _exit_tree() -> void:
	reset()

class_name Hud
extends Control

const RaceView = preload("res://scripts/race_menu.gd")
const Platform = preload("res://scripts/race_platform.gd")
const TouchLayout = preload("res://scripts/race_touch_layout.gd")
const TV_CONTROLS := "↑ — газ   ↓ — тормоз / реверс   ←/→ — поворот   OK — камера   Назад — пауза\nВернуть на трассу — в паузе"
const TOUCH_CONTROLS := "Стик — поворот\nГаз / тормоз — удерживать\nВернуть на трассу — в паузе"

@onready var _speed: Label = $SpeedLabel
@onready var _mode: Label = $ModeLabel
@onready var _normal_controls: String = $ControlsLabel.text
var _tv_mode := Platform.is_tv()
var _tv_applied := false
var _touch_mode := Platform.is_touch()
var _touch_applied := false
var _touch_metrics: Dictionary = {}
var _desktop_rects: Dictionary = {}
var _track_caption := "Race: Time Attack"

func set_track_context(track: Dictionary) -> void:
	_track_caption = "Race: Time Attack" if track.is_empty() else str(track.name).to_upper()+" · "+str(track.year)
	$Title.text = _track_caption

func _ready() -> void:
	$Attribution.meta_clicked.connect(func(meta: Variant) -> void:
		if not _tv_mode and not _touch_mode:
			OS.shell_open(str(meta)))
	for node_name in ["HeaderPanel","Title","StatusPanel","SpeedLabel","ModeLabel","ControlsLabel","AttributionPanel","Attribution","EstimateNotice","RacePanel","RaceStats"]:
		var control := get_node(node_name) as Control
		_desktop_rects[node_name] = Rect2(control.offset_left,control.offset_top,control.offset_right-control.offset_left,control.offset_bottom-control.offset_top)
	set_tv_mode(_tv_mode)
	set_touch_mode(_touch_mode)

func set_touch_mode(enabled: bool) -> void:
	var touch := enabled and not _tv_mode
	if _touch_applied and touch == _touch_mode:
		return
	_touch_applied = true
	_touch_mode = touch
	if touch:
		$Title.text = _track_caption
		$ControlsLabel.text = TOUCH_CONTROLS
		_refresh_touch_layout(true)

func _refresh_touch_layout(force: bool = false) -> void:
	if not _touch_mode:
		return
	var metrics: Dictionary = TouchLayout.canvas_metrics(self)
	if force or metrics != _touch_metrics:
		_touch_metrics = metrics.duplicate(true)
		TouchLayout.apply_hud(self,metrics)

func _process(_delta: float) -> void:
	_refresh_touch_layout()

func _offsets(control: Control, rect: Rect2) -> void:
	control.offset_left = rect.position.x
	control.offset_top = rect.position.y
	control.offset_right = rect.end.x
	control.offset_bottom = rect.end.y

func set_tv_mode(enabled: bool) -> void:
	if _tv_applied and enabled == _tv_mode:
		return
	_tv_applied = true
	_tv_mode = enabled
	$ControlsLabel.text = TV_CONTROLS if enabled else _normal_controls
	$ControlsLabel.add_theme_font_size_override("font_size",22 if enabled else 19)
	$Title.text = _track_caption
	var rects := {"HeaderPanel":Rect2(96,54,520,60),"Title":Rect2(112,64,488,44),
		"StatusPanel":Rect2(96,-270,304,125),"SpeedLabel":Rect2(116,-263,272,67),
		"ModeLabel":Rect2(118,-192,266,36),"ControlsLabel":Rect2(96,-132,size.x-192,78),
		"AttributionPanel":Rect2(-600,54,504,130),"Attribution":Rect2(-584,64,472,66),
		"EstimateNotice":Rect2(-584,140,472,26),"RacePanel":Rect2(-280,54,560,178),
		"RaceStats":Rect2(-508,214,412,229)} if enabled else _desktop_rects
	for node_name in rects:
		_offsets(get_node(node_name),rects[node_name])

func set_status(speed_kph: float, camera_label: String) -> void:
	_speed.text = "%d км/ч" % roundi(maxf(0.0, speed_kph))
	_mode.text = camera_label

func set_race_state(state: Dictionary, driver_name: String, record_ms: Variant) -> void:
	$RacePanel.show()
	$RaceStats.show()
	$RacePanel/DriverLabel.text = driver_name
	$ControlsLabel.text = TOUCH_CONTROLS if _touch_mode else (TV_CONTROLS if _tv_mode else _normal_controls.replace("R — на старт","R — на трассу") + "   Esc — пауза")
	if state.phase == "roll_in":
		$RacePanel/LapLabel.text = "Старт с хода · 120 км/ч"
		$RacePanel/TimerLabel.text = str(clampi(int(state.get("countdown",3)),1,3))
	else:
		$RacePanel/LapLabel.text = "Круг %d / 3" % int(state.lap_number)
		$RacePanel/TimerLabel.text = RaceView.format_time(state.elapsed_lap_ms)
	$RaceStats/RecordLabel.text = "Личный рекорд  " + RaceView.format_time(record_ms)
	$RaceStats/BestLabel.text = "Лучший в заезде  " + RaceView.format_time(null if state.lap_times_ms.is_empty() else state.lap_times_ms.min())
	var lines: PackedStringArray = []
	for index in range(3):
		lines.append("Круг %d    %s" % [index+1,RaceView.format_time(state.lap_times_ms[index]) if index < state.lap_times_ms.size() else "—"])
	$RaceStats/LapsLabel.text = "\n".join(lines)

func clear_race_state() -> void:
	$RacePanel.hide()
	$RaceStats.hide()
	$ControlsLabel.text = TOUCH_CONTROLS if _touch_mode else (TV_CONTROLS if _tv_mode else _normal_controls)

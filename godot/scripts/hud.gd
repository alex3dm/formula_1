class_name Hud
extends Control

const RaceView = preload("res://scripts/race_menu.gd")

@onready var _speed: Label = $SpeedLabel
@onready var _mode: Label = $ModeLabel
@onready var _normal_controls: String = $ControlsLabel.text

func _ready() -> void:
	$Attribution.meta_clicked.connect(func(meta: Variant): OS.shell_open(str(meta)))

func set_status(speed_kph: float, camera_label: String) -> void:
	_speed.text = "%d км/ч" % roundi(maxf(0.0, speed_kph))
	_mode.text = camera_label

func set_race_state(state: Dictionary, driver_name: String, record_ms: Variant) -> void:
	$RacePanel.show()
	$RaceStats.show()
	$RacePanel/DriverLabel.text = driver_name
	$ControlsLabel.text = _normal_controls.replace("R — на старт","R — на трассу") + "   Esc — пауза"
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
	$ControlsLabel.text = _normal_controls

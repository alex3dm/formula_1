class_name Hud
extends Control

@onready var _speed: Label = $SpeedLabel
@onready var _mode: Label = $ModeLabel

func _ready() -> void:
	$Attribution.meta_clicked.connect(func(meta: Variant): OS.shell_open(str(meta)))

func set_status(speed_kph: float, camera_label: String) -> void:
	_speed.text = "%d км/ч" % roundi(maxf(0.0, speed_kph))
	_mode.text = camera_label

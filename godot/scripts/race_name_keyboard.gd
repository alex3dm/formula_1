class_name RaceNameKeyboard
extends Control

signal submitted(raw_name: String)
signal cancelled()

const RU := ["ЙЦУКЕНГШЩЗХЪ","ФЫВАПРОЛДЖЭ","ЯЧСМИТЬБЮЁ","0123456789"]
const EN := ["QWERTYUIOP","ASDFGHJKL","ZXCVBNM","0123456789"]
const INK := Color(0.95,0.97,0.99)
const MINT := Color(0.35,0.90,0.75)

var _draft := ""
var _latin := false
var _uppercase := true
var _panel: Panel
var _rows: VBoxContainer
var _actions: HBoxContainer
var _key_rows: Array = []
@onready var _input_router: Node = get_node("/root/RaceInputRouter")

static func _box(color: Color, border: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.border_color = border
	box.set_border_width_all(2)
	box.set_corner_radius_all(8)
	box.content_margin_left = 12
	box.content_margin_right = 12
	box.content_margin_top = 12
	box.content_margin_bottom = 12
	return box

func _label(node_name: String, font_size: int) -> Label:
	var label := Label.new()
	label.name = node_name
	label.set_meta("base_font",font_size)
	label.add_theme_color_override("font_color",INK)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(label)
	return label

func _button(parent: Node, node_name: String, text: String, callback: Callable, action: bool = false) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.set_meta("base_font",24 if action else 30)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_color_override("font_color",INK)
	button.add_theme_stylebox_override("normal",_box(Color(0.09,0.15,0.19),Color(0.2,0.3,0.34)))
	button.add_theme_stylebox_override("pressed",_box(Color(0.12,0.35,0.29),MINT))
	var focus := _box(Color(0,0,0,0),INK)
	focus.set_border_width_all(3)
	button.add_theme_stylebox_override("focus",focus)
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	z_index = 10
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(0.015,0.025,0.035,0.96)
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel = Panel.new()
	_panel.add_theme_stylebox_override("panel",_box(Color(0.055,0.09,0.12),MINT))
	add_child(_panel)
	_label("Title",40).text = "Имя гонщика"
	_label("Draft",28)
	_label("Counter",24)
	var error := _label("Error",24)
	error.max_lines_visible = 2
	error.add_theme_color_override("font_color",Color(1,0.64,0.59))
	_label("Hint",20).text = "Стрелки — выбор клавиши · OK — ввод · Назад — отмена"
	_rows = VBoxContainer.new()
	_panel.add_child(_rows)
	_actions = HBoxContainer.new()
	_panel.add_child(_actions)
	_button(_actions,"LayoutButton","RU / EN",func() -> void:
		_latin = not _latin
		_rebuild_keys()
		_actions.get_node("LayoutButton").grab_focus(),true)
	_button(_actions,"CaseButton","а / А",func() -> void:
		_uppercase = not _uppercase
		_rebuild_keys()
		_actions.get_node("CaseButton").grab_focus(),true)
	_button(_actions,"SpaceButton","Пробел",func() -> void: _append(" "),true)
	_button(_actions,"DeleteButton","Удалить",func() -> void:
		_draft = _draft.left(maxi(0,_draft.length()-1))
		_update_draft(),true)
	_button(_actions,"DoneButton","Готово",func() -> void: submitted.emit(_draft),true)
	_button(_actions,"CancelButton","Отмена",cancel,true)
	resized.connect(_layout)
	_rebuild_keys()
	hide()

func _append(character: String) -> void:
	if _draft.length() < 24:
		_draft += character
	_update_draft()

func _update_draft() -> void:
	(_panel.get_node("Draft") as Label).text = "Имя: "+_draft
	(_panel.get_node("Counter") as Label).text = str(_draft.length())+" / 24 · "+("EN" if _latin else "RU")
	(_panel.get_node("Error") as Label).text = ""

func _rebuild_keys() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_key_rows.clear()
	for alphabet in EN if _latin else RU:
		var row := HBoxContainer.new()
		_rows.add_child(row)
		var keys: Array[Control] = []
		for index in range(alphabet.length()):
			var character: String = alphabet.substr(index,1) if _uppercase else alphabet.substr(index,1).to_lower()
			keys.append(_button(row,"Key"+str(index),character,func() -> void: _append(character)))
		_key_rows.append(keys)
	_wire_keys()
	_update_draft()
	_layout()

func _wire(control: Control, top: Control, bottom: Control, left: Control, right: Control) -> void:
	control.focus_neighbor_top = control.get_path_to(top)
	control.focus_neighbor_bottom = control.get_path_to(bottom)
	control.focus_neighbor_left = control.get_path_to(left)
	control.focus_neighbor_right = control.get_path_to(right)
	control.focus_previous = control.get_path_to(left)
	control.focus_next = control.get_path_to(right)

func _wire_keys() -> void:
	var actions := _actions.get_children()
	for row_index in range(_key_rows.size()):
		var row: Array = _key_rows[row_index]
		for column in range(row.size()):
			var above: Array = _key_rows[row_index-1] if row_index > 0 else actions
			var below: Array = _key_rows[row_index+1] if row_index < _key_rows.size()-1 else actions
			_wire(row[column],above[mini(column,above.size()-1)],below[mini(column,below.size()-1)],row[posmod(column-1,row.size())],row[(column+1)%row.size()])
	for index in range(actions.size()):
		_wire(actions[index],_key_rows[-1][mini(index,_key_rows[-1].size()-1)],_key_rows[0][index],actions[posmod(index-1,actions.size())],actions[(index+1)%actions.size()])

func _layout() -> void:
	if _panel == null or _rows == null or _actions == null:
		return
	var scale := minf(size.x/1920.0,size.y/1080.0)
	_panel.position = Vector2(192,120)*scale
	_panel.size = Vector2(1536,840)*scale
	var labels := {"Title":Rect2(32,20,1472,64),"Draft":Rect2(32,100,1472,56),
		"Counter":Rect2(32,164,1472,32),"Error":Rect2(32,210,1472,66),"Hint":Rect2(32,748,1472,46)}
	for node_name in labels:
		var label := _panel.get_node(node_name) as Label
		label.position = labels[node_name].position*scale
		label.size = labels[node_name].size*scale
		label.add_theme_font_size_override("font_size",maxi(14,roundi(float(label.get_meta("base_font"))*scale)))
	_rows.position = Vector2(32,292)*scale
	_rows.size = Vector2(1472,326)*scale
	_rows.add_theme_constant_override("separation",roundi(10*scale))
	_actions.position = Vector2(32,646)*scale
	_actions.size = Vector2(1472,70)*scale
	_actions.add_theme_constant_override("separation",roundi(10*scale))
	var buttons: Array = _actions.get_children()
	for row in _key_rows:
		buttons.append_array(row)
	for button in buttons:
		button.add_theme_font_size_override("font_size",maxi(14,roundi(float(button.get_meta("base_font"))*scale)))
		button.custom_minimum_size.y = (70 if button.get_parent() == _actions else 74)*scale
	for row in _rows.get_children():
		row.add_theme_constant_override("separation",roundi(10*scale))

func open(initial_text: String = "") -> void:
	_draft = initial_text
	_latin = false
	_uppercase = true
	_rebuild_keys()
	show()
	_key_rows[0][0].grab_focus()

func show_error(message: String) -> void:
	(_panel.get_node("Error") as Label).text = message
	_actions.get_node("DoneButton").grab_focus()

func get_text() -> String:
	return _draft

func cancel() -> void:
	hide()
	cancelled.emit()

func _unhandled_input(event: InputEvent) -> void:
	if is_visible_in_tree() and _input_router.accept_once(event,&"race_back"):
		cancel()
		get_viewport().set_input_as_handled()

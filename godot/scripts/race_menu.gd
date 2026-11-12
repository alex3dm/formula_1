class_name RaceMenu
extends Control

const INK := Color(0.95,0.97,0.99)
const MUTED := Color(0.66,0.72,0.78)
const MINT := Color(0.35,0.90,0.75)
const PANEL := Color(0.075,0.105,0.135)
const BORDER := Color(0.20,0.26,0.31)
const Platform = preload("res://scripts/race_platform.gd")
const TvLayout = preload("res://scripts/race_tv_layout.gd")
const NameKeyboard = preload("res://scripts/race_name_keyboard.gd")

signal profile_selected(driver_id: String)
signal profile_create_requested(name: String)
signal start_requested()
signal history_requested()
signal repeat_requested()
signal profile_picker_requested()
signal pause_resume_requested()
signal rescue_requested()
signal restart_requested()
signal retry_save_requested()
signal retry_load_requested()
signal quit_requested()
signal leave_confirmed(accepted: bool)

var _pages: Array[Control] = []
var _confirm: ConfirmationDialog
var _tv_mode := Platform.is_tv()
var _selected_driver_id := ""
var _active_page := ""
var _credits_origin := "ProfilePage"
var _focus_by_page: Dictionary = {}
var _focus_preferred := ""
var _keyboard: Control

func configure_tv(enabled: bool) -> void:
	assert(not is_node_ready(),"Configure TV presentation before ready")
	_tv_mode = enabled

static func format_time(value: Variant) -> String:
	if value == null:
		return "—"
	var ms := int(value)
	return "%02d:%02d.%03d" % [ms/60000,(ms%60000)/1000,ms%1000]

static func _style(background: Color, border: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = background
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(10)
	box.content_margin_left = 20
	box.content_margin_right = 20
	box.content_margin_top = 10
	box.content_margin_bottom = 10
	return box

func _label(parent: Node, node_name: String, text: String, font_size: int = 24, color: Color = MUTED) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_size_override("font_size",font_size)
	label.add_theme_color_override("font_color",color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if _tv_mode and node_name == "ErrorLabel":
		label.max_lines_visible = 2
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label

func _button(parent: Node, node_name: String, text: String, callback: Callable, primary: bool = false) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.add_theme_font_size_override("font_size",28 if _tv_mode else 22)
	button.add_theme_color_override("font_color",Color(0.025,0.12,0.10) if primary else INK)
	if _tv_mode:
		button.add_theme_color_override("font_focus_color",Color(0.025,0.12,0.10) if primary else INK)
		button.add_theme_color_override("font_hover_color",Color(0.025,0.12,0.10) if primary else INK)
	button.add_theme_stylebox_override("normal",_style(MINT if primary else PANEL,BORDER))
	button.add_theme_stylebox_override("hover",_style(Color(0.43,0.96,0.82) if primary else Color(0.12,0.18,0.22),MINT))
	button.add_theme_stylebox_override("pressed",_style(Color(0.18,0.47,0.40),MINT))
	var focus := _style(Color(0,0,0,0),INK if _tv_mode else MINT)
	focus.set_border_width_all(3 if _tv_mode else 1)
	button.add_theme_stylebox_override("focus",focus)
	button.add_theme_stylebox_override("disabled",_style(PANEL,BORDER))
	button.pressed.connect(callback)
	parent.add_child(button)
	if _tv_mode:
		button.focus_entered.connect(func() -> void: _reveal_focus(button))
	return button

func _page(node_name: String) -> Control:
	var page := Panel.new()
	page.name = node_name
	page.add_theme_stylebox_override("panel",_style(PANEL,BORDER))
	add_child(page)
	_pages.append(page)
	return page

func _scroll(parent: Node, node_name: String) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = node_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = _tv_mode
	scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	scroll.get_h_scroll_bar().focus_mode = Control.FOCUS_NONE
	parent.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.name = "Rows"
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation",10)
	scroll.add_child(rows)
	return scroll

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var background := ColorRect.new()
	background.name = "Background"
	background.color = Color(0.035,0.05,0.07)
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_label(self,"Brand","Race: Time Attack" if _tv_mode else "СОЧИ АВТОДРОМ  /  ЗАЕЗД НА ВРЕМЯ",28 if _tv_mode else 23,MINT)
	var hint := _label(self,"RemoteHint","↑ ↓ ← → — выбор    OK — подтвердить    Назад — вернуться",20,INK)
	hint.visible = _tv_mode
	var profile := _page("ProfilePage")
	_label(profile,"Title","Кто сегодня за рулём?",44,INK)
	_label(profile,"Subtitle","Три круга с хода. Один лучший результат. У каждого гонщика своя история.",22)
	_label(profile,"ListLabel","СУЩЕСТВУЮЩИЕ ГОНЩИКИ",19)
	_scroll(profile,"DriverList")
	_label(profile,"NameLabel","Новый гонщик",29,INK)
	var input := LineEdit.new()
	input.name = "NameInput"
	input.placeholder_text = "Имя гонщика"
	input.add_theme_font_size_override("font_size",26)
	input.text_submitted.connect(func(_text: String) -> void: profile_create_requested.emit(input.text))
	profile.add_child(input)
	_label(profile,"NameHint","От 1 до 24 символов · без регистрации",19)
	_button(profile,"CreateButton","+ Создать профиль",func() -> void:
		if _tv_mode:
			_keyboard.open()
		else:
			profile_create_requested.emit(input.text))
	_label(profile,"ErrorLabel","",21,Color(1,0.64,0.59))
	var profile_details := _button(profile,"ErrorDetailsButton","Подробности ошибки",func() -> void: show_error_details(get_node("ProfilePage/ErrorLabel").text))
	profile_details.hide()
	profile_details.add_theme_font_size_override("font_size",20)
	_label(profile,"SelectedInfo","Личный рекорд: —",23,INK)
	_button(profile,"StartButton","Начать заезд →",func() -> void: start_requested.emit(),true)
	_button(profile,"HistoryButton","Личная история",func() -> void: history_requested.emit())
	_button(profile,"CreditsButton","Источники и лицензии",show_credits).visible = _tv_mode
	_button(profile,"QuitButton","Выйти из игры",func() -> void: quit_requested.emit()).visible = _tv_mode
	var result := _page("ResultPage")
	_label(result,"DriverTitle","",36,INK)
	_label(result,"DateLabel","",20)
	_label(result,"RecordLabel","",23,MINT)
	_label(result,"BestTimeLabel","",78,INK)
	_label(result,"BestLapLabel","",22)
	_label(result,"ComparisonPrevious","",24)
	_label(result,"ComparisonRecord","",24)
	var laps := HBoxContainer.new()
	laps.name = "Laps"
	laps.add_theme_constant_override("separation",16)
	result.add_child(laps)
	_label(result,"SavedLabel","✓ Сохранено на этом устройстве" if _tv_mode else "✓ Сохранено на этом компьютере",21,MINT)
	_label(result,"ErrorLabel","",21,Color(1,0.64,0.59))
	var result_details := _button(result,"ErrorDetailsButton","Подробности ошибки",func() -> void: show_error_details(get_node("ResultPage/ErrorLabel").text))
	result_details.hide()
	result_details.add_theme_font_size_override("font_size",20)
	_button(result,"RetrySaveButton","Повторить запись",func() -> void: retry_save_requested.emit())
	_button(result,"RepeatButton","Ещё три круга →",func() -> void: repeat_requested.emit(),true)
	_button(result,"HistoryButton","Личная история",func() -> void: history_requested.emit())
	_button(result,"ProfilesButton","Сменить гонщика",func() -> void: profile_picker_requested.emit())
	var history_page := _page("HistoryPage")
	_label(history_page,"DriverTitle","",38,INK)
	_label(history_page,"Subtitle","Сначала новые · только заезды выбранного гонщика",22)
	_scroll(history_page,"Scroll")
	_button(history_page,"BackButton","← К профилю",func() -> void: profile_picker_requested.emit())
	var pause := _page("PausePage")
	_label(pause,"Title","Пауза",44,INK)
	_label(pause,"Subtitle","Машина и таймер остановлены.",24)
	_button(pause,"ResumeButton","Продолжить →",func() -> void: pause_resume_requested.emit(),true)
	_button(pause,"RescueButton","Вернуть на трассу",func() -> void: rescue_requested.emit()).visible = _tv_mode
	_button(pause,"RestartButton","Заново три круга",func() -> void: restart_requested.emit())
	_button(pause,"ProfilesButton","Выбрать гонщика",func() -> void: profile_picker_requested.emit())
	_button(pause,"QuitButton","Выйти из игры",func() -> void: quit_requested.emit())
	var error_page := _page("LoadErrorPage")
	_label(error_page,"Title","Не удалось загрузить историю",38,INK)
	_label(error_page,"Message","",26)
	_button(error_page,"RetryButton","Повторить загрузку",func() -> void: retry_load_requested.emit(),true)
	_button(error_page,"QuitButton","Выйти",func() -> void: quit_requested.emit())
	var credits_page := _page("CreditsPage")
	_label(credits_page,"Title","Источники и лицензии",44,INK)
	_scroll(credits_page,"Scroll")
	_button(credits_page,"BackButton","← Назад",close_top_layer)
	_confirm = ConfirmationDialog.new()
	_confirm.name = "ConfirmDialog"
	_confirm.title = "Подтверждение"
	_confirm.ok_button_text = "Да, продолжить"
	_confirm.cancel_button_text = "Остаться"
	_confirm.confirmed.connect(func() -> void: leave_confirmed.emit(true))
	_confirm.canceled.connect(func() -> void: leave_confirmed.emit(false))
	add_child(_confirm)
	if _tv_mode:
		_confirm.get_label().add_theme_font_size_override("font_size",26)
		for button in [_confirm.get_cancel_button(),_confirm.get_ok_button()]:
			button.add_theme_font_size_override("font_size",28)
			# AcceptDialog manages button minimum sizes on popup. Theme padding
			# survives that layout pass, unlike custom_minimum_size.
			for state in ["normal","hover","pressed"]:
				var box := _style(PANEL,BORDER)
				box.content_margin_top = 18
				box.content_margin_bottom = 18
				button.add_theme_stylebox_override(state,box)
			var focus := _style(Color(0,0,0,0),INK)
			focus.set_border_width_all(3)
			button.add_theme_stylebox_override("focus",focus)
	var credits := RichTextLabel.new()
	credits.name = "Credits"
	credits.bbcode_enabled = true
	credits.scroll_active = false
	credits.add_theme_font_size_override("normal_font_size",17)
	credits.text = "[center]Локальные профили · Сочи 2021 · Игровая реконструкция\n[url=https://www.openstreetmap.org/copyright]© OpenStreetMap contributors · ODbL[/url]   |   [url=https://sketchfab.com/3d-models/mclaren-mp45-formula-1-3059d4532ecd48ca8da41e1cac971f22]McLaren MP4/5: dark_igorek · CC BY 4.0[/url][/center]"
	credits.meta_clicked.connect(func(meta: Variant) -> void:
		if _tv_mode:
			show_credits()
		else:
			OS.shell_open(str(meta)))
	add_child(credits)
	if _tv_mode:
		_keyboard = NameKeyboard.new()
		_keyboard.name = "NameKeyboard"
		_keyboard.submitted.connect(func(raw_name: String) -> void: profile_create_requested.emit(raw_name))
		_keyboard.cancelled.connect(func() -> void: _refresh_tv_focus("CreateButton"))
		add_child(_keyboard)
	resized.connect(_layout)
	_layout()
	show_profiles([],"")

func _place(page: String, node_name: String, x: float, y: float, width: float, height: float) -> void:
	var control := get_node(page+"/"+node_name) as Control
	control.position = Vector2(x,y)
	control.size = Vector2(maxf(width,1),maxf(height,1))

func _layout() -> void:
	if _pages.size() < 6:
		return
	if _tv_mode:
		TvLayout.apply(self)
		return
	var w := minf(1280,size.x-80)
	var h := minf(790,size.y-180)
	var origin := Vector2((size.x-w)*0.5,(size.y-h)*0.5)
	for page in _pages:
		page.position = origin
		page.size = Vector2(w,h)
	(get_node("Brand") as Control).position = origin-Vector2(0,65)
	(get_node("Brand") as Control).size = Vector2(w,40)
	(get_node("Credits") as Control).position = Vector2(40,size.y-68)
	(get_node("Credits") as Control).size = Vector2(size.x-80,62)
	var right := w*0.54
	var right_width := w-right-32
	_place("ProfilePage","Title",32,24,w-64,64)
	_place("ProfilePage","Subtitle",32,91,w-64,54)
	_place("ProfilePage","ListLabel",32,145,right-64,28)
	_place("ProfilePage","DriverList",32,181,right-64,h-310)
	_place("ProfilePage","NameLabel",right,175,right_width,38)
	_place("ProfilePage","NameInput",right,220,right_width,56)
	_place("ProfilePage","NameHint",right,280,right_width,27)
	_place("ProfilePage","CreateButton",right,318,260,48)
	_place("ProfilePage","ErrorLabel",right,378,right_width,maxf(40,h-492))
	_place("ProfilePage","SelectedInfo",32,h-109,right-64,84)
	_place("ProfilePage","HistoryButton",w-467,h-82,205,52)
	_place("ProfilePage","StartButton",w-244,h-82,212,52)
	_place("ResultPage","DriverTitle",32,25,w-64,54)
	_place("ResultPage","DateLabel",32,83,w-64,30)
	_place("ResultPage","RecordLabel",32,128,w*0.5-50,34)
	_place("ResultPage","BestTimeLabel",32,162,w*0.5-50,100)
	_place("ResultPage","BestLapLabel",32,266,w*0.5-50,30)
	_place("ResultPage","ComparisonPrevious",w*0.54,154,w*0.46-32,65)
	_place("ResultPage","ComparisonRecord",w*0.54,230,w*0.46-32,65)
	_place("ResultPage","Laps",32,h-240,w-64,95)
	_place("ResultPage","SavedLabel",32,h-142,w-300,45)
	_place("ResultPage","ErrorLabel",32,h-142,w-330,55)
	_place("ResultPage","RetrySaveButton",w-280,h-142,248,45)
	_place("ResultPage","RepeatButton",32,h-80,232,52)
	_place("ResultPage","HistoryButton",282,h-80,220,52)
	_place("ResultPage","ProfilesButton",520,h-80,240,52)
	_place("HistoryPage","DriverTitle",32,28,w-64,60)
	_place("HistoryPage","Subtitle",32,95,w-64,35)
	_place("HistoryPage","Scroll",32,147,w-64,h-247)
	_place("HistoryPage","BackButton",32,h-80,240,52)
	_place("PausePage","Title",40,40,w-80,70)
	_place("PausePage","Subtitle",40,120,w-80,50)
	for index in range(4):
		_place("PausePage",["ResumeButton","RestartButton","ProfilesButton","QuitButton"][index],40,200+index*66,370,52)
	_place("LoadErrorPage","Title",40,40,w-80,70)
	_place("LoadErrorPage","Message",40,135,w-80,180)
	_place("LoadErrorPage","RetryButton",40,h-90,310,55)
	_place("LoadErrorPage","QuitButton",370,h-90,170,55)

func _show(page_name: String) -> void:
	_remember_focus()
	_active_page = page_name
	show()
	_confirm.hide()
	for page in _pages:
		page.visible = page.name == page_name

func _clear(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()

func show_profiles(profiles: Array[Dictionary], selected_id: String, error: String = "") -> void:
	var first_selection := _selected_driver_id.is_empty() and not selected_id.is_empty()
	_show("ProfilePage")
	_selected_driver_id = selected_id
	var rows := get_node("ProfilePage/DriverList/Rows")
	_clear(rows)
	var selected := {}
	for profile in profiles:
		var id: String = profile.id
		var text: String = profile.name+"\nРекорд "+format_time(profile.best_ms)+"  ·  Заездов: "+str(profile.run_count)
		var button := _button(rows,"Driver"+str(rows.get_child_count()),text,func() -> void: profile_selected.emit(id))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size.y = 90
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.set_meta("driver_id",id)
		if id == selected_id:
			selected = profile
			button.add_theme_stylebox_override("normal",_style(Color(0.08,0.18,0.18),MINT))
	if profiles.is_empty():
		_label(rows,"Empty","Пока нет гонщиков. Создайте первый профиль.",24)
	(get_node("ProfilePage/StartButton") as Button).disabled = selected.is_empty()
	(get_node("ProfilePage/HistoryButton") as Button).disabled = selected.is_empty()
	(get_node("ProfilePage/SelectedInfo") as Label).text = "Личный рекорд: —" if selected.is_empty() else "Гонщик: "+selected.name+"\nЛичный рекорд: "+format_time(selected.best_ms)
	(get_node("ProfilePage/ErrorLabel") as Label).text = error
	get_node("ProfilePage/ErrorDetailsButton").visible = _tv_mode and not error.is_empty()
	if error.is_empty():
		(get_node("ProfilePage/NameInput") as LineEdit).clear()
	_refresh_tv_focus("StartButton" if first_selection else "")

func _delta(value: Variant) -> String:
	if value == null:
		return "—"
	if int(value) == 0:
		return "0.000 · без изменений"
	return ("−" if int(value) < 0 else "+")+("%.3f" % (absf(float(value))/1000.0))+(" · быстрее" if int(value) < 0 else " · медленнее")

func _local_date(utc: String) -> String:
	var timestamp := int(Time.get_unix_time_from_datetime_string(utc))
	timestamp += int(Time.get_time_zone_from_system().bias)*60
	return Time.get_datetime_string_from_unix_time(timestamp).replace("T"," ")

func show_result(driver: Dictionary, run: Dictionary, comparison: Dictionary, saved: bool, error: String = "") -> void:
	_show("ResultPage")
	(get_node("ResultPage/DriverTitle") as Label).text = str(driver.name)+" · Заезд №"+str(run.profile_run_number)
	(get_node("ResultPage/DateLabel") as Label).text = "Три круга завершены · "+_local_date(run.finished_at_utc)
	(get_node("ResultPage/RecordLabel") as Label).text = ("Первый личный рекорд" if comparison.record_before_ms == null else "Новый личный рекорд") if comparison.is_record else "Лучший круг заезда"
	(get_node("ResultPage/BestTimeLabel") as Label).text = format_time(comparison.best_ms)
	(get_node("ResultPage/BestLapLabel") as Label).text = "Лучший круг: "+str(comparison.best_lap_number)+" из 3"
	(get_node("ResultPage/ComparisonPrevious") as Label).text = "Первый заезд · пока не с чем сравнить" if comparison.previous_best_ms == null else "Предыдущий заезд: "+format_time(comparison.previous_best_ms)+"\n"+_delta(comparison.delta_previous_ms)
	(get_node("ResultPage/ComparisonRecord") as Label).text = "Личный рекорд устанавливается впервые" if comparison.record_before_ms == null else "Рекорд до заезда: "+format_time(comparison.record_before_ms)+"\n"+_delta(comparison.delta_record_ms)
	var laps := get_node("ResultPage/Laps")
	_clear(laps)
	for index in range(3):
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		laps.add_child(column)
		var winning: bool = index+1 == int(comparison.best_lap_number)
		_label(column,"LapLabel","Круг "+str(index+1)+(" · лучший" if winning else ""),22,MINT if winning else MUTED)
		_label(column,"TimeLabel",format_time(run.lap_times_ms[index]),36,INK)
	get_node("ResultPage/SavedLabel").visible = saved
	get_node("ResultPage/RetrySaveButton").visible = not saved
	(get_node("ResultPage/ErrorLabel") as Label).text = error
	get_node("ResultPage/ErrorDetailsButton").visible = _tv_mode and not error.is_empty()
	_refresh_tv_focus("RepeatButton" if saved else "RetrySaveButton")

func show_history(driver: Dictionary, runs: Array[Dictionary]) -> void:
	_show("HistoryPage")
	(get_node("HistoryPage/DriverTitle") as Label).text = "История: "+str(driver.name)
	var rows := get_node("HistoryPage/Scroll/Rows")
	_clear(rows)
	var header := HBoxContainer.new()
	rows.add_child(header)
	for text in ["Заезд / дата","Круг 1","Круг 2","Круг 3","Лучший"]:
		var cell := _label(header,"Column"+str(header.get_child_count()),text,20)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.custom_minimum_size = Vector2(150,45)
	for run in runs:
		var row: Control = PanelContainer.new() if _tv_mode else HBoxContainer.new()
		rows.add_child(row)
		var cells: Control = row
		if _tv_mode:
			row.focus_mode = Control.FOCUS_ALL
			row.set_meta("run_id",str(run.id))
			row.add_theme_stylebox_override("panel",_style(PANEL,BORDER))
			row.focus_entered.connect(func() -> void:
				var box := _style(PANEL,INK)
				box.set_border_width_all(3)
				row.add_theme_stylebox_override("panel",box)
				_reveal_focus(row))
			row.focus_exited.connect(func() -> void: row.add_theme_stylebox_override("panel",_style(PANEL,BORDER)))
			cells = HBoxContainer.new()
			row.add_child(cells)
		var values: Array = ["№"+str(run.profile_run_number)+"\n"+_local_date(run.finished_at_utc)]
		for ms in run.lap_times_ms:
			values.append(format_time(ms))
		values.append(format_time(run.lap_times_ms.min()))
		for value in values:
			var cell := _label(cells,"Column"+str(cells.get_child_count()),value,22,INK)
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cell.custom_minimum_size = Vector2(150,70)
	if runs.is_empty():
		_label(rows,"Empty","Ещё нет завершённых заездов. Поставьте первый рекорд!",26)
	_refresh_tv_focus()

func show_pause(can_rescue: bool = false) -> void:
	_show("PausePage")
	(get_node("PausePage/RescueButton") as Button).disabled = not can_rescue
	_refresh_tv_focus("ResumeButton")

func show_confirmation(message: String) -> void:
	show()
	_confirm.dialog_text = message
	if _tv_mode:
		_remember_focus()
		var background_focus := get_viewport().gui_get_focus_owner()
		if background_focus != null:
			background_focus.release_focus()
	_confirm.popup_centered(Vector2i(840,300) if _tv_mode else Vector2i(620,230))
	if _tv_mode:
		_confirm.get_cancel_button().call_deferred("grab_focus")

func show_load_error(message: String) -> void:
	_show("LoadErrorPage")
	(get_node("LoadErrorPage/Message") as Label).text = "Файл не перезаписан пустыми данными.\n"+message
	_refresh_tv_focus("RetryButton")

func _remember_focus() -> void:
	if not _tv_mode or not is_inside_tree() or _active_page.is_empty():
		return
	var focus := get_viewport().gui_get_focus_owner()
	if is_instance_valid(focus) and get_node(_active_page).is_ancestor_of(focus):
		_focus_by_page[_active_page] = "driver:"+str(focus.get_meta("driver_id")) if focus.has_meta("driver_id") else ("run:"+str(focus.get_meta("run_id")) if focus.has_meta("run_id") else str(focus.name))

func _refresh_tv_focus(preferred: String = "") -> void:
	if not _tv_mode:
		return
	_layout()
	_focus_preferred = preferred
	if not get_tree().process_frame.is_connected(_focus_tv_page):
		get_tree().process_frame.connect(_focus_tv_page,CONNECT_ONE_SHOT | CONNECT_DEFERRED)

func _focus_tv_page() -> void:
	if not is_visible_in_tree() or _confirm.visible or (_keyboard != null and _keyboard.visible):
		return
	TvLayout.focus_page(self,_active_page,_focus_preferred if not _focus_preferred.is_empty() else str(_focus_by_page.get(_active_page,"")))
	var focus := get_viewport().gui_get_focus_owner()
	if focus != null:
		_reveal_focus(focus)

func _reveal_focus(_control: Control) -> void:
	if not get_tree().process_frame.is_connected(_ensure_focus_visible):
		get_tree().process_frame.connect(_ensure_focus_visible,CONNECT_ONE_SHOT | CONNECT_DEFERRED)

func _ensure_focus_visible() -> void:
	var control := get_viewport().gui_get_focus_owner()
	if control == null or not control.is_visible_in_tree() or not control.has_focus():
		return
	var parent := control.get_parent()
	while parent != self and parent != null:
		if parent is ScrollContainer:
			parent.ensure_control_visible(control)
			return
		parent = parent.get_parent()

func show_credits() -> void:
	var sections: Array[String] = [FileAccess.get_file_as_string("res://assets/legal/third_party_notices.txt"),Engine.get_license_text()]
	for component in Engine.get_copyright_info():
		sections.append(str(component.name)+"\n"+JSON.stringify(component.parts))
	var licenses := Engine.get_license_info()
	for license_name in licenses:
		sections.append(str(license_name)+"\n"+str(licenses[license_name]))
	_show_text_sections("Источники и лицензии",sections)

func show_error_details(message: String) -> void:
	var sections: Array[String] = [message]
	_show_text_sections("Подробности ошибки",sections)

func _show_text_sections(title: String, sections: Array[String]) -> void:
	if _active_page != "CreditsPage":
		_credits_origin = _active_page
	_show("CreditsPage")
	get_node("CreditsPage/Title").text = title
	var rows := get_node("CreditsPage/Scroll/Rows")
	_clear(rows)
	_focus_by_page.erase("CreditsPage")
	for section in sections:
		for offset in range(0,section.length(),320):
			var button := _button(rows,"Section"+str(rows.get_child_count()),section.substr(offset,320),func() -> void: pass)
			button.set_meta("credit_section",true)
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_refresh_tv_focus()

func close_top_layer() -> bool:
	if _keyboard != null and _keyboard.visible:
		_keyboard.cancel()
		return true
	if _active_page == "CreditsPage":
		_show(_credits_origin)
		_refresh_tv_focus()
		return true
	return false

func profile_create_finished(result: Dictionary) -> void:
	if _keyboard == null or not _keyboard.visible:
		return
	if result.ok:
		_keyboard.hide()
		_refresh_tv_focus("StartButton")
	else:
		_keyboard.show_error(str(result.error))

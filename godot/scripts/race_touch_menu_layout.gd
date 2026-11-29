class_name RaceTouchMenuLayout
extends RefCounted

static func _fonts(control: Control, scale: float) -> void:
	if control is Label or control is BaseButton or control is LineEdit or control is RichTextLabel:
		var key := "normal_font_size" if control is RichTextLabel else "font_size"
		if not control.has_meta("touch_base_font"):
			control.set_meta("touch_base_font",control.get_theme_font_size(key))
		control.add_theme_font_size_override(key,maxi(12,roundi(float(control.get_meta("touch_base_font"))*scale)))
	if control is BaseButton:
		control.mouse_filter = Control.MOUSE_FILTER_PASS
		control.custom_minimum_size.y = (160 if control.has_meta("credit_section") else 96)*scale
		control.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if control is Label:
		control.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		if control.name == "Summary":
			control.custom_minimum_size.y = 144*scale
	for child in control.get_children():
		if child is Control:
			_fonts(child,scale)

static func apply(menu: Control, metrics: Dictionary) -> void:
	var safe: Rect2 = metrics.content_rect
	var s: float = metrics.scale
	_fonts(menu,s)
	var brand := menu.get_node("Brand") as Control
	brand.position = safe.position+Vector2(24,12)*s
	brand.size = Vector2(safe.size.x-48*s,44*s)
	var credits := menu.get_node("Credits") as RichTextLabel
	credits.position = Vector2(safe.position.x+24*s,safe.end.y-56*s)
	credits.size = Vector2(safe.size.x-48*s,52*s)
	credits.add_theme_font_size_override("normal_font_size",maxi(12,roundi(14*s)))
	var bounds := Rect2(safe.position+Vector2(24,72)*s,Vector2(safe.size.x-48*s,maxf(96*s,safe.size.y-136*s)))
	var pages := {
		"TrackPage":[["Title",72],["Subtitle",64],["TrackList",248],["NextButton",96],
			["ErrorLabel",72],["ErrorDetailsButton",96],["CreditsButton",96],["QuitButton",96]],
		"ProfilePage":[["Title",72],["Subtitle",64],["TrackLabel",48],["SelectedInfo",88],["ListLabel",36],["DriverList",320],
			["NameLabel",44],["NameInput",96],["NameHint",36],["CreateButton",96],["ErrorLabel",72],
			["ErrorDetailsButton",96],["StartButton",96],["HistoryButton",96],["TracksButton",96],["CreditsButton",96],["QuitButton",96]],
		"ResultPage":[["DriverTitle",80],["TrackLabel",48],["DateLabel",40],["RecordLabel",48],["BestTimeLabel",120],
			["BestLapLabel",40],["ComparisonPrevious",88],["ComparisonRecord",88],["Laps",128],["SavedLabel",56],
			["ErrorLabel",72],["ErrorDetailsButton",96],["RetrySaveButton",96],["RepeatButton",96],["HistoryButton",96],["ProfilesButton",96],["TracksButton",96]],
		"HistoryPage":[["DriverTitle",80],["TrackLabel",48],["Subtitle",56],["Scroll",360],["BackButton",96]],
		"PausePage":[["Title",80],["Subtitle",64],["ResumeButton",96],["RescueButton",96],["RestartButton",96],["ProfilesButton",96],["TracksButton",96],["QuitButton",96]],
		"LoadErrorPage":[["Title",80],["Message",360],["RetryButton",96],["QuitButton",96]],
		"CreditsPage":[["Title",80],["Scroll",360],["BackButton",96]],
	}
	for page_name in pages:
		var page := menu.get_node(page_name) as Control
		page.position = bounds.position
		page.size = bounds.size
		var scroll := page.get_node("TouchScroll") as ScrollContainer
		scroll.position = Vector2(16,16)*s
		scroll.size = page.size-Vector2(32,32)*s
		scroll.scroll_deadzone = maxi(8,roundi(16*s))
		var content := scroll.get_node("Content") as Control
		var width := maxf(1,scroll.size.x-24*s)
		var y := 8*s
		for entry: Array in pages[page_name]:
			var control: Control = menu.get_control(page_name+"/"+str(entry[0]))
			if entry[0] == "ErrorLabel":
				control.visible = not (control as Label).text.is_empty()
			if not control.visible:
				continue
			control.position = Vector2(8*s,y)
			control.size = Vector2(width-16*s,float(entry[1])*s)
			control.size.y = maxf(control.size.y,control.get_combined_minimum_size().y)
			y += control.size.y+16*s
			if control is ScrollContainer:
				control.scroll_deadzone = maxi(8,roundi(16*s))
		content.custom_minimum_size = Vector2(0,y+8*s)
		var rows_path := "TrackList/Rows" if page_name == "TrackPage" else ("DriverList/Rows" if page_name == "ProfilePage" else "Scroll/Rows")
		if page_name in ["TrackPage","ProfilePage","HistoryPage","CreditsPage"]:
			var rows: Control = menu.get_control(page_name+"/"+rows_path)
			rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var dialog := menu.get_node("ConfirmDialog") as ConfirmationDialog
	dialog.dialog_autowrap = true
	dialog.get_label().add_theme_font_size_override("font_size",maxi(18,roundi(26*s)))
	for button in [dialog.get_cancel_button(),dialog.get_ok_button()]:
		button.add_theme_font_size_override("font_size",maxi(18,roundi(26*s)))
		for state in ["normal","hover","pressed"]:
			var style := StyleBoxFlat.new()
			style.bg_color = Color(0.075,0.105,0.135)
			style.border_color = Color(0.35,0.9,0.75)
			style.set_border_width_all(1)
			style.set_content_margin_all(16*s)
			style.content_margin_top = 34*s
			style.content_margin_bottom = 34*s
			button.add_theme_stylebox_override(state,style)
	if dialog.visible:
		fit_confirmation(menu,metrics)

static func fit_confirmation(menu: Control, metrics: Dictionary, open: bool = false) -> void:
	var dialog := menu.get_node("ConfirmDialog") as ConfirmationDialog
	var safe: Rect2 = metrics.safe_rect
	var s: float = metrics.scale
	# Window decorations are outside its content rectangle. Bound both, and
	# recompute when safe area/aspect changes while the dialog is already open.
	var decoration_offset := Vector2(dialog.position-dialog.get_position_with_decorations())
	var decoration_size := Vector2(dialog.get_size_with_decorations()-dialog.size)
	var outer_size := Vector2(minf(840*s,safe.size.x-48*s),minf(360*s,safe.size.y-48*s))
	var content_size := Vector2i(outer_size-decoration_size)
	var position := Vector2i(safe.get_center()-outer_size*0.5+decoration_offset)
	if open:
		dialog.popup(Rect2i(position,content_size))
	else:
		dialog.size = content_size
		dialog.position = position

class_name RaceTvLayout
extends RefCounted

static func _place(menu: Control, path: String, rect: Rect2, scale: float) -> void:
	var control := menu.get_node(path) as Control
	control.position = rect.position*scale
	control.size = rect.size*scale

static func _scale(control: Control, scale: float) -> void:
	var font := "normal_font_size" if control is RichTextLabel else "font_size"
	if control is Label or control is Button or control is RichTextLabel:
		if not control.has_meta("tv_base_font"):
			control.set_meta("tv_base_font",control.get_theme_font_size(font))
		control.add_theme_font_size_override(font,maxi(12,roundi(float(control.get_meta("tv_base_font"))*scale)))
	if control.has_meta("driver_id"):
		control.custom_minimum_size.y = 96*scale
	if control.has_meta("track_id"):
		control.custom_minimum_size.y = 128*scale
	if control.has_meta("run_id"):
		control.custom_minimum_size.y = 86*scale
	if control.has_meta("credit_section"):
		control.custom_minimum_size.y = 176*scale
	for child in control.get_children():
		if child is Control:
			_scale(child,scale)

static func apply(menu: Control) -> void:
	var scale := minf(menu.size.x/1920.0,menu.size.y/1080.0)
	for page_name in ["TrackPage","ProfilePage","ResultPage","HistoryPage","PausePage","LoadErrorPage","CreditsPage"]:
		var page := menu.get_node(page_name) as Control
		page.position = Vector2(96,128)*scale
		page.size = Vector2(1728,812)*scale
		_scale(page,scale)
	_place(menu,"Brand",Rect2(96,54,1728,54),scale)
	_place(menu,"RemoteHint",Rect2(96,946,1728,30),scale)
	_place(menu,"Credits",Rect2(96,980,1728,46),scale)
	for node_name in ["Brand","RemoteHint","Credits"]:
		_scale(menu.get_node(node_name),scale)
	for node_name in ["NameInput","NameLabel","NameHint"]:
		menu.get_node("ProfilePage/"+node_name).hide()
	var tracks := {"Title":Rect2(32,24,1664,64),"Subtitle":Rect2(32,100,1664,48),
		"TrackList":Rect2(32,180,890,560),"NextButton":Rect2(970,220,726,76),
		"ErrorLabel":Rect2(970,324,726,60),"ErrorDetailsButton":Rect2(970,408,726,66),
		"CreditsButton":Rect2(970,580,726,70),"QuitButton":Rect2(970,676,726,70)}
	for node_name in tracks:
		_place(menu,"TrackPage/"+node_name,tracks[node_name],scale)
	var profile := {"Title":Rect2(32,20,1664,64),"Subtitle":Rect2(32,90,1664,36),
		"TrackLabel":Rect2(32,130,1664,34),"ListLabel":Rect2(32,180,780,30),
		"DriverList":Rect2(32,224,780,552),"SelectedInfo":Rect2(866,180,828,64),
		"ErrorLabel":Rect2(866,250,828,60),"ErrorDetailsButton":Rect2(866,316,828,54)}
	for node_name in profile:
		_place(menu,"ProfilePage/"+node_name,profile[node_name],scale)
	var actions := ["CreateButton","StartButton","HistoryButton","TracksButton","CreditsButton","QuitButton"]
	for index in range(actions.size()):
		_place(menu,"ProfilePage/"+actions[index],Rect2(866,380+index*68,828,66),scale)
	var result := {"DriverTitle":Rect2(32,24,1664,64),"TrackLabel":Rect2(32,94,1664,32),
		"DateLabel":Rect2(32,134,1664,36),"RecordLabel":Rect2(32,176,780,42),
		"BestTimeLabel":Rect2(32,226,780,110),"BestLapLabel":Rect2(32,348,780,40),
		"ComparisonPrevious":Rect2(866,198,828,80),
		"ComparisonRecord":Rect2(866,296,828,80),"Laps":Rect2(32,422,1664,108),
		"SavedLabel":Rect2(32,562,1664,50),"ErrorLabel":Rect2(32,550,1110,72),
		"ErrorDetailsButton":Rect2(32,642,1110,56),
		"RetrySaveButton":Rect2(1180,562,516,66),"RepeatButton":Rect2(32,710,398,66),
		"HistoryButton":Rect2(454,710,398,66),"ProfilesButton":Rect2(876,710,398,66),
		"TracksButton":Rect2(1298,710,398,66)}
	for node_name in result:
		_place(menu,"ResultPage/"+node_name,result[node_name],scale)
	for page_name in ["HistoryPage","CreditsPage"]:
		_place(menu,page_name+"/"+("DriverTitle" if page_name == "HistoryPage" else "Title"),Rect2(32,24,1664,70),scale)
		if page_name == "HistoryPage":
			_place(menu,"HistoryPage/TrackLabel",Rect2(32,100,1664,32),scale)
			_place(menu,"HistoryPage/Subtitle",Rect2(32,138,1664,36),scale)
		_place(menu,page_name+"/Scroll",Rect2(32,196 if page_name == "HistoryPage" else 158,1664,488 if page_name == "HistoryPage" else 526),scale)
		_place(menu,page_name+"/BackButton",Rect2(32,706,520,66),scale)
	_place(menu,"PausePage/Title",Rect2(40,40,1648,70),scale)
	_place(menu,"PausePage/Subtitle",Rect2(40,126,1648,60),scale)
	actions = ["ResumeButton","RescueButton","RestartButton","ProfilesButton","TracksButton","QuitButton"]
	for index in range(actions.size()):
		_place(menu,"PausePage/"+actions[index],Rect2(40,212+index*90,750,76),scale)
	_place(menu,"LoadErrorPage/Title",Rect2(40,40,1648,70),scale)
	_place(menu,"LoadErrorPage/Message",Rect2(40,140,1648,400),scale)
	_place(menu,"LoadErrorPage/RetryButton",Rect2(40,598,750,76),scale)
	_place(menu,"LoadErrorPage/QuitButton",Rect2(40,698,750,76),scale)

static func _available(control: Control) -> bool:
	return control.is_visible_in_tree() and control.focus_mode == Control.FOCUS_ALL and not (control is BaseButton and control.disabled)

static func _link(control: Control, direction: String, target: Control) -> void:
	control.set("focus_neighbor_"+direction,control.get_path_to(target))

static func _chain(controls: Array[Control]) -> void:
	for index in range(controls.size()):
		var control := controls[index]
		var previous := controls[maxi(0,index-1)]
		var following := controls[mini(controls.size()-1,index+1)]
		_link(control,"top",previous)
		_link(control,"bottom",following)
		_link(control,"left",control)
		_link(control,"right",control)
		control.focus_previous = control.get_path_to(previous)
		control.focus_next = control.get_path_to(following)

static func _buttons(parent: Node) -> Array[Control]:
	var result: Array[Control] = []
	for child in parent.get_children():
		if child is Control and _available(child):
			result.append(child)
	return result

static func focus_page(menu: Control, page: StringName, preferred: StringName = &"") -> void:
	var controls: Array[Control] = []
	var fallback: Control
	if page == &"TrackPage":
		var rows := _buttons(menu.get_node("TrackPage/TrackList/Rows"))
		for action in ["NextButton","ErrorDetailsButton","CreditsButton","QuitButton"]:
			var button := menu.get_node("TrackPage/"+action) as Control
			if _available(button):
				controls.append(button)
		_chain(controls)
		_chain(rows)
		var primary: Control = controls[0] if not controls.is_empty() else null
		var selected: Control = rows[0] if not rows.is_empty() else null
		for row in rows:
			if str(row.get_meta("track_id","")) == str(menu.get("_selected_track_id")):
				selected = row
			if primary != null:
				_link(row,"right",primary)
		if selected != null:
			for button in controls:
				_link(button,"left",selected)
		fallback = selected if selected != null else primary
		controls.append_array(rows)
	elif page == &"ProfilePage":
		var rows := _buttons(menu.get_node("ProfilePage/DriverList/Rows"))
		for action in ["ErrorDetailsButton","CreateButton","StartButton","HistoryButton","TracksButton","CreditsButton","QuitButton"]:
			var button := menu.get_node("ProfilePage/"+action) as Control
			if _available(button):
				controls.append(button)
		_chain(controls)
		_chain(rows)
		fallback = menu.get_node("ProfilePage/StartButton") if _available(menu.get_node("ProfilePage/StartButton")) else controls[0]
		var selected: Control = rows[0] if not rows.is_empty() else null
		for row in rows:
			if str(row.get_meta("driver_id","")) == str(menu.get("_selected_driver_id")):
				selected = row
			_link(row,"right",fallback)
		if selected != null:
			for button in controls:
				_link(button,"left",selected)
		controls.append_array(rows)
	elif page in [&"HistoryPage",&"CreditsPage"]:
		controls = _buttons(menu.get_node(str(page)+"/Scroll/Rows"))
		var back := menu.get_node(str(page)+"/BackButton") as Control
		controls.append(back)
		_chain(controls)
		if controls.size() > 1:
			_link(controls[0],"top",back)
		fallback = controls[0]
	else:
		var names := {&"ResultPage":["RetrySaveButton","ErrorDetailsButton","RepeatButton","HistoryButton","ProfilesButton","TracksButton"],
			&"PausePage":["ResumeButton","RescueButton","RestartButton","ProfilesButton","TracksButton","QuitButton"],
			&"LoadErrorPage":["RetryButton","QuitButton"]}
		for node_name in names.get(page,[]):
			var button := menu.get_node(str(page)+"/"+node_name) as Control
			if _available(button):
				controls.append(button)
		_chain(controls)
		if not controls.is_empty():
			fallback = controls[0]
	for control in controls:
		var key := "track:"+str(control.get_meta("track_id")) if control.has_meta("track_id") else ("driver:"+str(control.get_meta("driver_id")) if control.has_meta("driver_id") else ("run:"+str(control.get_meta("run_id")) if control.has_meta("run_id") else str(control.name)))
		if key == str(preferred):
			fallback = control
			break
	if fallback != null:
		fallback.grab_focus()

class_name RaceTouchLayout
extends RefCounted

static func _usable(rect: Rect2) -> bool:
	return rect.has_area() and rect.position.is_finite() and rect.size.is_finite()

static func screen_rect_to_canvas(rect: Rect2, canvas_to_screen: Transform2D, viewport_rect: Rect2) -> Rect2:
	if not _usable(rect) or not canvas_to_screen.is_finite() or is_zero_approx(canvas_to_screen.determinant()):
		return viewport_rect
	var clipped := (canvas_to_screen.affine_inverse()*rect).intersection(viewport_rect)
	return clipped if _usable(clipped) else viewport_rect

static func keyboard_overlap_height(rect: Rect2, canvas_to_screen: Transform2D, viewport_rect: Rect2) -> float:
	if not _usable(rect) or not canvas_to_screen.is_finite() or is_zero_approx(canvas_to_screen.determinant()):
		return 0.0
	var clipped := (canvas_to_screen.affine_inverse()*rect).intersection(viewport_rect)
	return clipped.size.y if _usable(clipped) and is_equal_approx(clipped.end.y,viewport_rect.end.y) else 0.0

static func make_metrics(viewport_rect: Rect2, safe_rect: Rect2, keyboard_height: float = 0.0) -> Dictionary:
	var viewport := viewport_rect if _usable(viewport_rect) else Rect2(0,0,1280,720)
	var safe := safe_rect.intersection(viewport) if _usable(safe_rect) else viewport
	if not _usable(safe):
		safe = viewport
	var height := clampf(keyboard_height,0,viewport.size.y) if is_finite(keyboard_height) else 0.0
	var available_bottom := minf(safe.end.y,viewport.end.y-height)
	var content := Rect2(safe.position,Vector2(safe.size.x,maxf(0,available_bottom-safe.position.y)))
	return {"viewport_rect":viewport,"safe_rect":safe,"content_rect":content,
		"keyboard_height":height,"scale":minf(safe.size.x,safe.size.y)/720.0}

static func canvas_metrics(control: Control) -> Dictionary:
	var transform := control.get_viewport().get_screen_transform()*control.get_global_transform_with_canvas()
	var inverse := control.get_global_transform_with_canvas().affine_inverse()
	var viewport := inverse*control.get_viewport_rect()
	var safe := viewport
	var keyboard_height := 0.0
	# Desktop safe areas describe the monitor, not the preview window.
	if OS.has_feature("android"):
		safe = screen_rect_to_canvas(Rect2(DisplayServer.get_display_safe_area()),transform,viewport)
		var height := DisplayServer.virtual_keyboard_get_height()
		if height > 0:
			var screen := control.get_window().current_screen
			var physical := Rect2(Vector2(DisplayServer.screen_get_position(screen)),Vector2(DisplayServer.screen_get_size(screen)))
			var keyboard := Rect2(Vector2(physical.position.x,physical.end.y-height),Vector2(physical.size.x,height))
			keyboard_height = keyboard_overlap_height(keyboard,transform,viewport)
	return make_metrics(viewport,safe,keyboard_height)

static func zones(safe_rect: Rect2) -> Dictionary:
	var s := minf(safe_rect.size.x,safe_rect.size.y)/720.0
	var left := safe_rect.position.x+24*s
	var right := safe_rect.end.x-24*s
	var bottom := safe_rect.end.y-48*s
	var top := safe_rect.position.y+24*s
	return {&"steer":Rect2(left,bottom-140*s,260*s,140*s),
		&"accelerate":Rect2(right-144*s,bottom-192*s,144*s,192*s),
		&"brake":Rect2(right-288*s,bottom-144*s,128*s,144*s),
		&"camera":Rect2(right-208*s,top,96*s,96*s),&"pause":Rect2(right-96*s,top,96*s,96*s)}

static func _place(hud: Control, path: String, rect: Rect2) -> void:
	var node := hud.get_node(path) as Control
	node.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	node.position = rect.position
	node.size = rect.size
	if node is Label:
		node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

static func apply_hud(hud: Control, metrics: Dictionary) -> void:
	var safe: Rect2 = metrics.safe_rect
	var s: float = metrics.scale
	var origin := safe.position
	var center := safe.get_center().x
	var rects := {"HeaderPanel":Rect2(origin+Vector2(24,24)*s,Vector2(240,72)*s),
		"Title":Rect2(origin+Vector2(32,30)*s,Vector2(224,60)*s),
		"StatusPanel":Rect2(origin+Vector2(24,148)*s,Vector2(240,92)*s),
		"SpeedLabel":Rect2(origin+Vector2(36,150)*s,Vector2(216,58)*s),
		"ModeLabel":Rect2(origin+Vector2(36,208)*s,Vector2(216,28)*s),
		"ControlsLabel":Rect2(origin+Vector2(24,270)*s,Vector2(260,72)*s),
		"RacePanel":Rect2(Vector2(center-170*s,origin.y+24*s),Vector2(340,112)*s),
		"RaceStats":Rect2(Vector2(safe.end.x-344*s,origin.y+152*s),Vector2(320,146)*s),
		"AttributionPanel":Rect2(Vector2(center-150*s,safe.end.y-176*s),Vector2(300,128)*s),
		"Attribution":Rect2(Vector2(center-144*s,safe.end.y-170*s),Vector2(288,70)*s),
		"EstimateNotice":Rect2(Vector2(center-144*s,safe.end.y-94*s),Vector2(288,44)*s)}
	for path in rects:
		_place(hud,path,rects[path])
	var child_rects := {"RacePanel/LapLabel":Rect2(8,4,324,26),"RacePanel/TimerLabel":Rect2(8,28,324,54),
		"RacePanel/DriverLabel":Rect2(8,84,324,24),"RaceStats/RecordLabel":Rect2(12,10,296,38),
		"RaceStats/BestLabel":Rect2(12,52,296,38),"RaceStats/LapsLabel":Rect2(12,94,296,48)}
	for path in child_rects:
		var rect: Rect2 = child_rects[path]
		_place(hud,path,Rect2(rect.position*s,rect.size*s))
	var fonts := {"Title":22,"SpeedLabel":42,"ModeLabel":18,"ControlsLabel":17,"Attribution":13,
		"EstimateNotice":13,"RacePanel/LapLabel":19,"RacePanel/TimerLabel":44,"RacePanel/DriverLabel":17,
		"RaceStats/RecordLabel":17,"RaceStats/BestLabel":17,"RaceStats/LapsLabel":16}
	for path in fonts:
		var node := hud.get_node(path) as Control
		node.add_theme_font_size_override("normal_font_size" if node is RichTextLabel else "font_size",maxi(12,roundi(fonts[path]*s)))

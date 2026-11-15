class_name RacePlatform
extends RefCounted

static func is_tv() -> bool:
	return resolve_mode(OS.has_feature("android_tv"),OS.has_feature("android_touch"),OS.get_cmdline_user_args()) == &"tv"

static func is_touch() -> bool:
	return resolve_mode(OS.has_feature("android_tv"),OS.has_feature("android_touch"),OS.get_cmdline_user_args()) == &"touch"

static func resolve_mode(tv_feature: bool, touch_feature: bool, args: PackedStringArray) -> StringName:
	if tv_feature or args.has("--tv-preview"):
		return &"tv"
	if touch_feature or args.has("--touch-preview"):
		return &"touch"
	return &"desktop"

static func uses_android_back() -> bool:
	return OS.has_feature("android")

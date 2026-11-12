class_name RacePlatform
extends RefCounted

static func is_tv() -> bool:
	return OS.has_feature("android_tv") or OS.get_cmdline_user_args().has("--tv-preview")

static func uses_android_back() -> bool:
	return OS.has_feature("android")

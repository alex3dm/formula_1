extends RefCounted

func test_platform_mode_priority(_tree: SceneTree, t: RefCounted) -> void:
	var platform: Script = load("res://scripts/race_platform.gd")
	t.expect(platform.has_method("resolve_mode"),"explicit touch platform resolver exists")
	if not platform.has_method("resolve_mode"):
		return
	for example in [
		[false,false,[],&"desktop"],
		[false,true,[],&"touch"],
		[false,false,["--touch-preview"],&"touch"],
		[true,false,[],&"tv"],
		[true,true,["--touch-preview"],&"tv"],
		[false,true,["--tv-preview"],&"tv"],
	]:
		t.expect(platform.call("resolve_mode",example[0],example[1],PackedStringArray(example[2])) == example[3],"input mode "+str(example))

func run(tree: SceneTree, t: RefCounted) -> void:
	test_platform_mode_priority(tree,t)

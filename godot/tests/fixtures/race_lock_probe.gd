extends SceneTree

const Store = preload("res://scripts/race_store.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not args[0].is_absolute_path():
		quit(3)
		return
	var store := Store.new(args[0])
	var opened := store.open()
	if not opened.ok:
		print("WRITER BLOCKED: ",opened.error)
		quit(2)
		return
	if store.list_profiles().is_empty() and not store.create_profile("Первый").ok:
		quit(4)
		return
	print("WRITER READY")
	if args.has("--hold"):
		await create_timer(30.0).timeout
	quit(0)

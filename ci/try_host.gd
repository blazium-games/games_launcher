extends SceneTree
## Trial branch only. The switcher and team games stay hidden when the engine files lack these.

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var bad := not Engine.has_singleton("Blazium")
	if not bad:
		var host = Engine.get_singleton("Blazium")
		for name in ["get_accounts", "switch_account", "remove_account", "set_keep_accounts", "get_library_with_managed", "set_game_channel"]:
			var there: bool = host.has_method(name)
			print("host method %s: %s" % [name, there])
			bad = bad or not there
		var session: Node = root.get_node("Session")
		print("switcher offered: %s" % session.accounts_supported())
		bad = bad or not session.accounts_supported()
	quit(1 if bad else 0)

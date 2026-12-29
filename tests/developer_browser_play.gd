extends SceneTree
## The Launcher and the install tool should agree when the desktop inventory
## is empty and only the project's Library row offers browser play.

const GAME := "aaaaaaaa-2222-4333-8444-555555555555"

class BrowserHost:
	extends RefCounted
	var browser := true

	func is_authenticated() -> bool:
		return true

	func get_library_with_managed() -> Dictionary:
		var game := {
			"game_uid": GAME, "name": "Test build", "developer": "OurStudio",
			"source": "developer", "project_role": "developer", "can_manage": false,
			"owned": false, "license_uid": "", "has_browser_build": browser,
		}
		return {"success": true, "data": {"library": [game], "truncated": false}}

	func list_game_files(uid: String) -> Dictionary:
		return {"success": true, "data": {
			"game_uid": uid, "manager": false, "channel": "dev", "files": [],
		}}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var session: Node = root.get_node("Session")
	var installs: Node = root.get_node("Installs")
	var host := BrowserHost.new()
	session.use_library_cache_for_tests(OS.get_user_data_dir().path_join("browser-library-test.json"))
	session.use_host_for_tests(host)
	var player: Node = load("res://scripts/player_mcp.gd").new()
	var failed := false
	for offered in [true, false, true]:
		host.browser = offered
		session.invalidate_library()
		var result: Dictionary = player._run({"game_uid": GAME}, "install")
		var in_library: bool = installs.plays_in_browser(session.files(GAME), GAME)
		if in_library != offered or result.get("plays_in_browser", false) != offered or result.get("started", false):
			push_error("The install tool and Library must agree about browser play after a refresh")
			failed = true
		if offered and (not result.get("ok", false) or result.get("url", "") != installs.browser_url(GAME)):
			push_error("Browser play must return the selected game's link")
			failed = true
	player.free()
	print("Developer browser play: ", "FAILED" if failed else "ok")
	quit(1 if failed else 0)

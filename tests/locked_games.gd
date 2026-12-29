extends SceneTree
## A game that our staff turned off stays in the library and must not start or install. A game that
## is no longer sold still plays, and installs only while the service allows it.

const LabPolicy := preload("res://scripts/lab_policy.gd")
const GAME := "aaaaaaaa-2222-4333-8444-555555555555"
const OFF := "Our staff turned this game off."
const UNSOLD := "This game is no longer sold."

var _failed := false
var session: Node
var installs: Node
var mcp: Node
var main: Control


class Host:
	extends RefCounted

	func is_authenticated() -> bool:
		return true


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	session = root.get_node("Session")
	installs = root.get_node("Installs")
	mcp = root.get_node("PlayerMcp")
	LabPolicy.use_for_tests({}, OS.get_user_data_dir().path_join("choice-locks"))
	session.use_library_cache_for_tests(OS.get_user_data_dir().path_join("library-locks.json"))
	session.use_host_for_tests(Host.new())
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await _turned_off()
	await _no_longer_sold()
	_remove_install()
	main.queue_free()
	session._scripted = {}
	session.use_host_for_tests(null)
	LabPolicy.use_for_tests({})
	await process_frame
	print("locked game checks: %s" % ("FAILED" if _failed else "ok"))
	quit(1 if _failed else 0)


func _ok(data: Dictionary) -> Dictionary:
	return {"success": true, "ok": true, "http_status": 200, "data": data}


func _refused(status: int = 404) -> Dictionary:
	return {"success": false, "ok": false, "http_status": status, "code": 4040, "error": "Not found"}


func _library(lock: Dictionary) -> Dictionary:
	var row := {"game_uid": GAME, "name": "Harbor", "source": "purchase", "status": "release"}
	row.merge(lock)
	return _ok({"library": [row]})


## Scripts the service: one bought game, with what its library row says about a lock.
func _service(lock: Dictionary) -> void:
	session._scripted = {
		"get_library": _library(lock),
		"get_game_overview": _refused(),
		"get_game_changelog": _ok({}),
		"list_game_files": _ok({"channel": "stable", "manager": false, "files": [{"file_uid": "s2", "build_id": "b2", "channel": "stable",
			"os": installs.os_name(), "arch": "x86_64", "downloadable": true, "latest": true, "scan": "clean"}]}),
		"get_download": _refused(),
	}
	session._free_games = {}
	session.invalidate_library()


func _installed() -> void:
	var dir: String = installs.game_dir(GAME)
	DirAccess.make_dir_recursive_absolute(dir)
	installs._write_text(installs.record_path(GAME), JSON.stringify({"file_uid": "s1", "channel": "stable", "title": "Harbor"}))
	installs._write_text(installs._marker(GAME), dir.path_join("game.exe"))


func _remove_install() -> void:
	if installs.is_installed(GAME):
		installs.uninstall(GAME, true)


func _text(node: Node = main) -> String:
	var out := ""
	if (node is Label or node is Button) and (node as Control).is_visible_in_tree():
		out += str(node.text) + "\n"
	for child in node.get_children():
		out += _text(child)
	return out


func _has_button(text: String) -> bool:
	for button: Button in main._body.find_children("*", "Button", true, false):
		if button.text == text:
			return true
	return false


func _turned_off() -> void:
	var lock := {"disabled": {"kind": "malware", "title": "Disabled for safety", "reason": OFF, "can_download": false,
		"support_url": "https://blazium.games/support", "developer": "studio", "developer_url": "https://studio.blazium.games"}}
	for installed in [false, true]:
		if installed:
			_installed()
		_service(lock)
		for page in ["library", "play", "install", "install_prompt"]:
			main._show(page, {"uid": GAME, "channel": ""})
			await process_frame
			check(_text().contains("Disabled for safety") and _text().contains(OFF), "%s says why" % page)
			check(_has_button("Contact the developer") and _has_button("Contact our staff"), "%s has both links" % page)
			for button in ["Play", "Install", "Update", "Buy", "Play in your browser"]:
				check(not _has_button(button), "%s offers no %s" % [page, button])
			check(not installed or _has_button("Uninstall"), "%s can remove it" % page)
		check(str(mcp._run({"game_uid": GAME}, "install").get("error", "")) == OFF, "the install tool says why")
		check(str(installs._prepare(GAME, "s2").get("error", "")) == OFF, "no download starts")
	check(str(installs.launch(GAME).get("error", "")) == OFF, "an installed copy does not start")
	check(installs.revoked_game_uids().is_empty(), "the game still belongs to its owner")
	# Turned off while the library page was open.
	_service({})
	main._show("library", {})
	check(_has_button("Play") and session.may_play(GAME, true), "without a lock it plays")
	session._scripted["get_library"] = _library(lock)
	check(session.may_play(GAME), "drawing a page does not ask again")
	check(not session.may_play(GAME, true), "the next start sees the lock")
	# Offline, the saved library still knows it.
	session._scripted["get_library"] = _refused(503)
	session.invalidate_library()
	check(not session.may_play(GAME, true) and not session.library_is_live(), "a saved lock counts offline")
	_remove_install()


func _no_longer_sold() -> void:
	var notice := {"kind": "copyright", "title": "No longer sold", "reason": UNSOLD, "can_download": false, "support_url": "https://blazium.games/support"}
	_service({"notice": notice})
	for page in ["library", "play", "install", "install_prompt"]:
		main._show(page, {"uid": GAME, "channel": ""})
		await process_frame
		check(_text().contains(UNSOLD) and _has_button("Contact our staff"), "%s informs" % page)
		check(not _has_button("Install") and not _has_button("Buy"), "%s offers no download" % page)
	check(str(mcp._run({"game_uid": GAME}, "install").get("error", "")) == UNSOLD, "the install tool says why")
	_installed()
	for page in ["library", "play", "install_prompt"]:
		main._show(page, {"uid": GAME, "channel": ""})
		check(_has_button("Play") and not _has_button("Update"), "%s keeps Play and offers no update" % page)
	check(session.may_play(GAME, true), "it still starts")
	_remove_install()
	notice["can_download"] = true
	_service({"notice": notice})
	for page in ["library", "play", "install_prompt"]:
		main._show(page, {"uid": GAME, "channel": ""})
		check(_has_button("Install"), "%s installs while downloads are open" % page)
	# A game for the browser only: the notice decides, whatever the download says.
	for browser in [true, false]:
		for download in [false, true]:
			notice["can_download"] = download
			notice["can_play_in_browser"] = browser
			_service({"notice": notice})
			session._scripted["list_game_files"] = _ok({"channel": "stable", "manager": false, "files": [{"file_uid": "w1", "build_id": "b3",
				"channel": "stable", "os": "web", "downloadable": true, "latest": true, "scan": "clean"}]})
			for page in ["library", "play", "install", "install_prompt"]:
				main._show(page, {"uid": GAME, "channel": ""})
				await process_frame
				check(_has_button("Play in your browser") == browser, "%s follows can_play_in_browser %s with can_download %s" % [page, browser, download])
				check(not _has_button("Install"), "%s offers no install of a browser game" % page)
	# An older build that only the browser still has is not in the list.
	notice["can_download"] = false
	notice["can_play_in_browser"] = true
	_service({"notice": notice})
	session._scripted["list_game_files"] = _refused()
	main._show("library", {})
	check(_has_button("Play in your browser"), "the library card needs no file list for it")

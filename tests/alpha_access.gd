extends SceneTree
## A person with an alpha or beta seat, or who bought early access, must be able to install. Everybody
## else hears why not. The library, game page, play card, install link and agent tools have to agree.

const LabPolicy := preload("res://scripts/lab_policy.gd")
const GAME := "aaaaaaaa-2222-4333-8444-555555555555"

var _failed := false
var _os := ""
var _other := ""
var session: Node
var installs: Node
var shell: Node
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
	shell = root.get_node("Shell")
	mcp = root.get_node("PlayerMcp")
	_os = installs.os_name()
	_other = "linux" if _os == "windows" else "windows"
	LabPolicy.use_for_tests({}, OS.get_user_data_dir().path_join("choice-alpha"))
	session.use_library_cache_for_tests(OS.get_user_data_dir().path_join("library-alpha.json"))
	session.use_host_for_tests(Host.new())
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	_picks()
	_updates()
	await _pages()
	await _no_access()
	_refusals()
	await _reasons()
	_fresh_library()
	_checkout()
	await _installed_without_library_entry()
	_remove_install()
	main.queue_free()
	session._scripted = {}
	session.use_host_for_tests(null)
	LabPolicy.use_for_tests({})
	await process_frame
	print("alpha access checks: %s" % ("FAILED" if _failed else "ok"))
	quit(1 if _failed else 0)


func _file(uid: String, channel: String, os_name: String = "", scan: String = "clean") -> Dictionary:
	return {"file_uid": uid, "build_id": "build-" + uid, "channel": channel, "os": _os if os_name == "" else os_name, "arch": "x86_64", "downloadable": scan == "clean", "latest": true, "scan": scan}


func _listing(channel: String, files: Array, manager: bool = false) -> Dictionary:
	return {"channel": channel, "manager": manager, "files": files}


func _ok(data: Dictionary) -> Dictionary:
	return {"success": true, "ok": true, "http_status": 200, "data": data}


## Scripts the service: one game, the person's library row (or none) and the files they may download.
func _service(source: String, status: String, listing: Dictionary, price: int = 0) -> void:
	var rows: Array = [] if source == "" else [{"game_uid": GAME, "name": "Harbor", "source": source, "status": status}]
	session._scripted = {
		"get_library": _ok({"library": rows}),
		"get_game_overview": _ok({"asset": {"uid": GAME, "name": "Harbor", "username": "studio", "vanity_name": "harbor", "status": status, "price_cents": price}}),
		"get_game_changelog": _ok({}),
		"list_game_files": _ok(listing),
		"get_download": {"success": false, "ok": false, "http_status": 404, "code": 4040, "error": "File not found"},
	}
	session._free_games = {}
	session.invalidate_library()


func _installed(file_uid: String, channel: String) -> void:
	var dir: String = installs.game_dir(GAME)
	DirAccess.make_dir_recursive_absolute(dir)
	installs._write_text(installs.record_path(GAME), JSON.stringify({"file_uid": file_uid, "channel": channel, "title": "Harbor"}))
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


## No channel named: the followed one first, then the others in a fixed order. A named one is strict.
func _picks() -> void:
	check(installs.pick_listed_file(_listing("alpha", [_file("s", "stable")]), "") == "s", "an alpha seat gets the stable build when alpha has none")
	check(installs.pick_listed_file(_listing("stable", [_file("a", "alpha")]), "") == "a", "a build on alpha is found when stable has none")
	check(installs.pick_listed_file(_listing("alpha", [_file("s", "stable"), _file("a", "alpha")]), "") == "a", "the followed channel comes first")
	check(installs.pick_listed_file(_listing("stable", [_file("b", "beta"), _file("a", "alpha")]), "") == "a", "the order does not depend on the list")
	check(installs.pick_listed_file(_listing("alpha", [_file("s", "stable")]), "alpha") == "", "a named channel stays strict")
	check(installs.pick_listed_file(_listing("alpha", [_file("a", "alpha", "", "scanning"), _file("s", "stable")]), "") == "s", "a build that is still scanned is passed over")
	check(installs.pick_listed_file(_listing("stable", [_file("d", "dev")]), "") == "", "a player never falls back to dev")
	check(installs.pick_listed_file(_listing("stable", [_file("d", "dev")], true), "") == "d", "a manager does")
	check(installs.pick_listed_file(_listing("stable", [_file("w", "alpha", "web"), _file("o", "alpha", _other)]), "") == "", "builds for something else are not picked")


func _updates() -> void:
	var old := {"file_uid": "old", "channel": "stable"}
	var offer: Dictionary = installs.plan_update(old, _listing("alpha", [_file("s2", "stable")]), _os)
	check(str(offer.get("file_uid", "")) == "s2" and str(offer.get("channel", "")) == "stable", "a stable install that came from the fallback gets stable updates")
	check(installs.plan_update({"file_uid": "s2", "channel": "stable"}, _listing("alpha", [_file("s2", "stable")]), _os).is_empty(), "and none when it is current")
	check(installs.plan_update({"file_uid": "a", "channel": "alpha"}, _listing("stable", [_file("a", "alpha")]), _os).is_empty(), "an alpha install from the fallback is current too")
	offer = installs.plan_update(old, _listing("alpha", [_file("s", "stable"), _file("a", "alpha")]), _os)
	check(str(offer.get("channel", "")) == "alpha" and str(offer.get("from", "")) == "stable", "a move to the followed channel says where it comes from")
	offer = installs.plan_update({"file_uid": "d1", "channel": "dev"}, _listing("stable", [_file("s", "stable"), _file("d2", "dev")], true), _os)
	check(str(offer.get("file_uid", "")) == "d2", "a manager stays on the installed channel")
	# A promoted build is listed on both channels. The record keeps the one that was picked.
	var both := _listing("stable", [_file("p", "alpha"), _file("p", "stable")])
	check(str(installs._file_row(both, "p", "stable").get("channel", "")) == "stable", "the record names the channel that was picked")


## A seat: every page offers the same thing, and names the real channel.
func _pages() -> void:
	_service("preview", "alpha", _listing("alpha", [_file("s", "stable")]))
	main._show("library", {})
	check(_has_button("Install") and _text().contains("Alpha access"), "the library offers the seat and marks it")
	main._show("play", {"uid": GAME})
	check(_has_button("Install") and _text().contains("Alpha access"), "the play card does too")
	main._show("listing", {"uid": GAME})
	check(_has_button("Play") and _text().contains("Alpha access"), "the game page does too")
	main._show("install_prompt", {"uid": GAME, "channel": ""})
	check(_text().contains("Install Harbor (stable)?") and _has_button("Install"), "the link names the channel that is downloaded")
	main._show("install", {"uid": GAME, "channel": ""})
	await process_frame
	check(session._host_log.has("get_download") and not _text().contains("No download"), "the install asks for the file")
	_service("preview", "beta", _listing("beta", [_file("b", "beta")]))
	main._show("install_prompt", {"uid": GAME, "channel": ""})
	check(_text().contains("Install Harbor (beta)?"), "a beta seat reads beta")
	main._show("library", {})
	check(_text().contains("Beta access"), "a beta seat is marked")
	_service("purchase", "alpha", _listing("alpha", [_file("a", "alpha")]))
	main._show("library", {})
	check(not _text().contains("Alpha access") and _has_button("Install"), "a bought game is not marked as a seat")

	# Installed on alpha, and the link names no channel.
	_installed("a", "alpha")
	_service("preview", "alpha", _listing("alpha", [_file("a", "alpha")]))
	main._show("library", {})
	check(_has_button("Play") and _text().contains("Alpha access"), "an installed alpha with an active seat keeps Play")
	_service("preview", "alpha", _listing("alpha", [_file("a2", "alpha"), _file("s", "stable")]))
	main._show("install_prompt", {"uid": GAME, "channel": ""})
	check(_text().contains("alpha channel") and not _text().contains("stable"), "an update names the installed channel")
	# A move to another channel is never called a plain update.
	_installed("s", "stable")
	main._show("library", {})
	check(_has_button("Switch to alpha") and not _has_button("Update"), "the library names the move")
	main._show("play", {"uid": GAME})
	check(_has_button("Switch to alpha") and not _has_button("Update"), "the play card names the move")
	main._show("install_prompt", {"uid": GAME, "channel": ""})
	check(_has_button("Switch to alpha") and _text().contains("stable") and _text().contains("alpha"), "the link names the move")
	_remove_install()


## A free alpha without a seat, and a seat that was taken away.
func _no_access() -> void:
	_service("", "alpha", _listing("stable", [_file("s", "stable")]))
	check(not session.may_play(GAME), "a price of zero does not open an alpha")
	for page in ["listing", "play", "install", "install_prompt", "checkout"]:
		main._show(page, {"uid": GAME, "channel": ""})
		var shown := _text()
		check(shown.contains("You do not have access to this alpha.") and _has_button("Open store page"), "%s says how to join" % page)
		check(not _has_button("Install") and not _has_button("Buy") and not _has_button("Play") and not shown.contains("Free to play") and not shown.contains("$0.00"), "%s offers nothing that fails" % page)
	var told: Dictionary = mcp._run({"game_uid": GAME}, "install")
	check(str(told.get("error", "")).contains("access to this alpha") and str(told.get("store_url", "")) == "https://studio.blazium.games/harbor", "the install tool says it too")
	_installed("s", "stable")
	session.library()
	check(installs.offer_for(GAME).is_empty(), "no update without a seat")
	main._show("install_prompt", {"uid": GAME, "channel": ""})
	check(_has_button("Uninstall") and _has_button("Open store page") and not _has_button("Play"), "a seat that was taken away can be removed")
	main._show("play", {"uid": GAME})
	check(_has_button("Uninstall") and not _has_button("Play"), "the play card agrees")
	check(str(mcp._run({"game_uid": GAME}, "launch").get("error", "")).contains("access to this alpha"), "and so does the start")
	_remove_install()
	# The developer has no library row and needs no seat.
	_service("", "alpha", _listing("stable", [_file("d", "dev")], true))
	main._show("play", {"uid": GAME})
	check(_has_button("Install"), "a manager can install the alpha")
	# A library that did not load says nothing about access.
	_service("", "alpha", _listing("stable", [_file("s", "stable")]))
	session._scripted["get_library"] = _refused(503, 5030, "down")
	check(not session.play_options(GAME).join, "an outage is not called missing access")
	# A price still leads to the checkout, and a released free game stays open.
	_service("", "alpha", _listing("stable", []), 500)
	main._show("listing", {"uid": GAME})
	check(_has_button("Buy"), "a paid alpha can be bought")
	_service("", "release", _listing("stable", [_file("s", "stable")]))
	main._show("play", {"uid": GAME})
	check(_has_button("Install"), "a released free game needs no seat")
	await process_frame


func _refused(status: int, code: int, message: String) -> Dictionary:
	return {"success": false, "ok": false, "http_status": status, "code": code, "error": message}


## The service has the last word. Its answer must not become "ask IT".
func _refusals() -> void:
	var seat: String = installs.download_access_text(_refused(403, 4270, "Apply for the alpha or beta to download this game"))
	check(seat.contains("alpha or beta") and not seat.contains("403"), "4270 is about the seat, got: %s" % seat)
	var channel: String = installs.download_access_text(_refused(403, 4074, "This file isn't on your channel"))
	check(channel.contains("channel") and not channel.contains("403"), "4074 is about the channel, got: %s" % channel)
	check(installs.download_access_text(_refused(409, 4099, "This file is still being scanned")).contains("still being scanned"), "4099 is about the scan")
	check(installs.download_access_text(_refused(422, 4220, "rejected")).contains("virus scan"), "4220 is about the scan result")
	check(installs.download_access_text(_refused(403, 4030, "no")).contains("403"), "another refusal keeps its text")
	_service("preview", "alpha", _listing("alpha", [_file("a", "alpha")]))
	session._scripted["get_download"] = _refused(403, 4270, "Apply")
	main._show("install", {"uid": GAME, "channel": ""})
	check(_has_button("Open store page") and _text().contains("alpha or beta"), "a refused download leads to the store page")


## Four different reasons for no download, the same on each page.
func _reasons() -> void:
	var cases := [
		["no build for this computer", _listing("alpha", [_file("o", "alpha", _other)])],
		["still being scanned", _listing("alpha", [_file("a", "alpha", "", "scanning")])],
		["did not pass the virus scan", _listing("alpha", [_file("a", "alpha", "", "infected")])],
		["no build that you can download yet", _listing("alpha", [])],
		["plays in your browser", _listing("alpha", [_file("w", "alpha", "web")])],
	]
	for item in cases:
		_service("preview", "alpha", item[1])
		for page in ["library", "play", "install", "install_prompt"]:
			main._show(page, {"uid": GAME, "channel": ""})
			check(_text().contains(str(item[0])) or (page == "library" and _has_button("Play in your browser")), "%s says: %s" % [page, item[0]])
			check(not _has_button("Install"), "%s offers no install: %s" % [page, item[0]])
		var told: Dictionary = mcp._run({"game_uid": GAME}, "install")
		check((str(told.get("error", "")) + str(told.get("message", ""))).contains(str(item[0]).replace("your browser", "the browser")), "the install tool says: %s" % item[0])
	_service("preview", "alpha", _listing("alpha", [_file("s", "stable")]))
	main._show("install", {"uid": GAME, "channel": "beta"})
	check(_text().contains("beta") and _text().contains("Available: stable"), "a named channel without a build lists the others")
	session._scripted["list_game_files"] = _refused(503, 5030, "down")
	check(str(mcp._run({"game_uid": GAME}, "install").get("error", "")).contains("503"), "a failed list is not called a missing build")
	await process_frame


## Accepted on the website while the launcher is open: no restart, no visit to the Library page.
func _fresh_library() -> void:
	var files := _listing("alpha", [_file("a", "alpha")])
	for page in ["play", "install_prompt"]:
		_service("", "alpha", files, 500)
		session.library()
		session._scripted["get_library"] = _ok({"library": [{"game_uid": GAME, "name": "Harbor", "source": "preview", "status": "alpha"}]})
		main._show(page, {"uid": GAME, "channel": ""})
		check(_has_button("Install"), "%s sees a new seat" % page)
	_service("", "alpha", files)
	session.library()
	session._scripted["get_library"] = _ok({"library": [{"game_uid": GAME, "source": "preview", "status": "alpha"}]})
	check((mcp._run({}, "library").get("library", []) as Array).size() == 1, "the library tool sees a new seat")


## The launcher can only buy the edition the service picks, so it has to name it.
func _checkout() -> void:
	_service("", "alpha", _listing("stable", []), 500)
	session._scripted["quote_purchase"] = _ok({"price_cents": 500, "total_cents": 565, "sku": "e1", "sku_name": "Base game"})
	main._show("checkout", {"uid": GAME})
	check(_text().contains("Edition: Base game"), "the checkout names the edition")
	var confirm: Node = root.get_node("Confirm")
	mcp._run({"game_uid": GAME}, "purchase")
	check(str(confirm.pending_body()).contains("Base game"), "the purchase tool names the edition")
	confirm._cancel()
	var box := VBoxContainer.new()
	main._body.add_child(box)
	main._editions({"username": "studio", "vanity_name": "harbor", "skus": [{"name": "Base game", "price_cents": 500}, {"name": "Alpha access", "price_cents": 900}]}, box)
	check(_text(box).contains("Alpha access") and _text(box).contains("Choose an edition on the store page"), "other editions are bought on the store page")


## A free game and a developer's own game have no library entry. Installed, both keep Play in the library.
func _installed_without_library_entry() -> void:
	_installed("s", "stable")
	_service("", "released", _listing("stable", [_file("s", "stable")]))
	shell.show_page("library")
	await process_frame
	check(_has_button("Play") and not _text().contains("No longer in your library"), "an installed free game can be played from the library")
	_service("", "alpha", _listing("", [_file("s", "stable")], true), 1000)
	check(session.may_play(GAME), "a developer may play their own paid game")
	var options: Dictionary = session.play_options(GAME)
	check(options.play and not options.buy, "and is not asked to buy it")
	shell.show_page("library")
	await process_frame
	check(_has_button("Play") and not _text().contains("No longer in your library"), "their own game can be played from the library")
	_service("", "released", _listing("stable", [_file("s", "stable")]), 1000)
	check(not session.may_play(GAME) and session.play_options(GAME).buy, "anyone else still has to buy a paid game")
	shell.show_page("library")
	await process_frame
	check(not _has_button("Play") and _text().contains("No longer in your library"), "a paid game that was lost offers no Play")
	_two_installed()
	await process_frame
	_service("", "alpha", _listing("alpha", []))
	shell.show_page("library")
	await process_frame
	check(not _has_button("Play") and _text().contains("No longer in your library"), "a free alpha without access offers no Play")


## The folder of the lost game comes first on disk. The game that can be played must not end up under its heading.
func _two_installed() -> void:
	var lost := "11111111-2222-4333-8444-555555555555"
	var dir: String = installs.game_dir(lost)
	DirAccess.make_dir_recursive_absolute(dir)
	installs._write_text(installs.record_path(lost), JSON.stringify({"file_uid": "l", "channel": "stable", "title": "Lost game"}))
	installs._write_text(installs._marker(lost), dir.path_join("game.exe"))
	_service("", "released", _listing("stable", [_file("s", "stable")]), 1000)
	session.library()
	session._free_games = {GAME: true}
	session._scripted["get_game_overview"] = _ok({"asset": {"uid": lost, "name": "Lost game", "username": "studio", "vanity_name": "lost", "status": "released", "price_cents": 1000}})
	main._show("library", {})
	var shown := _text()
	check(shown.find("Harbor") >= 0 and shown.find("Harbor") < shown.find("Installed, not owned"), "games that can be played come before the heading")
	check(shown.find("Lost game") > shown.find("Installed, not owned"), "and the lost one comes after it")
	session._scripted["get_library"] = {"success": false, "ok": false, "http_status": 503, "code": 5030, "error": "down"}
	main._show("library", {})
	check(_text().contains("appear when you are online again") and not _text().contains("Lost game"), "offline, the page says that installed games are missing")
	installs.uninstall(lost, true)

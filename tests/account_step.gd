extends SceneTree
## New terms (or another open account step) refuse every call until the person is done on the website.
## The launcher has to say so on each page, with the link, and go on by itself afterwards.

const LabPolicy := preload("res://scripts/lab_policy.gd")
const GAME := "11111111-2222-4333-8444-555555555555"

var _failed := false


class Host:
	extends RefCounted
	var open := true
	var signed_in := true
	var calls := 0

	func _refused() -> Dictionary:
		return {"success": false, "ok": false, "http_status": 403, "code": 4110, "error": "Review and accept the updated Terms of Service and Privacy Policy to continue"}

	func is_authenticated() -> bool:
		return signed_in

	func get_library() -> Dictionary:
		return _refused() if open else {"success": true, "ok": true, "http_status": 200, "data": {"library": [{"game_uid": GAME, "name": "New Game"}]}}

	func get_user_settings() -> Dictionary:
		calls += 1
		if not signed_in:
			return {"success": false, "ok": false, "http_status": 401, "code": 4008, "error": "Login session could not be found"}
		return _refused() if open else {"success": true, "ok": true, "http_status": 200, "data": {}}

	func get_download(_uid: String) -> Dictionary:
		return _refused()

	func purchase_game(_uid: String, _kind: String, _amount: int, _total: int, _key: String) -> Dictionary:
		return _refused()


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	var session: Node = root.get_node("Session")
	var installs: Node = root.get_node("Installs")
	LabPolicy.use_for_tests({}, OS.get_user_data_dir().path_join("choice-step"))
	session.use_library_cache_for_tests(OS.get_user_data_dir().path_join("library-step.json"))
	session.write_library_cache({"library": [{"game_uid": GAME, "name": "Saved Game"}]}, int(Time.get_unix_time_from_system()))
	session.use_host_for_tests(null)
	var main: Control = (load("res://scripts/main.gd") as Script).new()
	root.add_child(main)
	await process_frame
	var host := Host.new()
	session.use_host_for_tests(host)
	var panel := main.find_child("AccountStep", true, false) as Control
	check(panel != null and not panel.visible, "nothing is announced before a call was refused")

	# Library: the saved games stay, and it does not claim to be offline.
	main._show("library", {})
	check(panel.visible and _text(panel).contains("Accept the updated terms on blazium.games"), "the library says what is open")
	check(_text(main).contains("Saved Game"), "the saved library is still shown")
	check(not _text(main).contains("Offline"), "an online person is not told to be offline")
	check(session.status()["account_step"]["url"] == "https://blazium.games/account/finish", "the launcher's own tools get the link")

	# Download and purchase name the same step.
	check(installs.download_access_text(session.download(GAME)).contains("updated terms"), "a refused download names the terms")
	check(session.error_text(session.payload(host.purchase_game(GAME, "purchase", 0, 0, "k"))).contains("updated terms"), "a refused purchase names the terms")
	check(installs.download_access_text({"http_status": 403, "code": 4030, "error": "no"}).contains("403"), "another refusal keeps its own text")
	check(session.account_step_text({"code": "game_mismatch"}) == "", "a code in words is not an account step")

	# Still open: asking again changes nothing.
	check(not session.check_account_step() and panel.visible, "an open step stays announced")

	# Accepted in the browser: coming back to the window is enough.
	host.open = false
	session._account_step_checked_ms = -10000
	session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await process_frame
	check(session.account_step == "" and not panel.visible, "the notice goes when the window gets the focus")
	check(_text(main).contains("New Game"), "the library is loaded again by itself")
	var before := host.calls
	session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await process_frame
	check(host.calls == before, "nothing is asked while nothing is open")

	# Retry on the library page is enough too.
	host.open = true
	main._show("library", {})
	check(panel.visible, "a second change is announced again")
	host.open = false
	main._show("library", {})
	await process_frame
	check(not panel.visible, "a library that loads clears the notice")

	# A session that ended meanwhile does not keep the notice.
	host.open = true
	main._show("library", {})
	host.signed_in = false
	session.check_account_step()
	check(session.account_step == "", "an ended session shows the sign-in page instead")

	print("account step checks: %s" % ("FAILED" if _failed else "ok"))
	quit(1 if _failed else 0)


func _text(node: Node) -> String:
	var out := ""
	if node is Label or node is Button:
		out += str(node.text) + "\n"
	for child in node.get_children():
		out += _text(child)
	return out

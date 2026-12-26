extends SceneTree
## The launcher's own MCP tools. Offline: nothing here signs in or reaches the service.

const LabPolicy := preload("res://scripts/lab_policy.gd")

var _failed := false


class McpStubHost:
	extends Object

	var signed_in := true
	var login_attempts := 0
	var calls: Array = []
	var respond_calls: Array = []

	func is_authenticated() -> bool:
		return signed_in

	func logout() -> void:
		signed_in = false

	func start_login() -> void:
		login_attempts += 1

	func call_method(name: String, args: Array) -> Dictionary:
		calls.append([name, args])
		return {}


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	var mcp: Node = root.get_node("PlayerMcp")
	var session: Node = root.get_node("Session")
	var installs: Node = root.get_node("Installs")
	var remote: Node = root.get_node("LauncherRemote")
	var names: PackedStringArray = mcp.tool_names()
	var documented := PackedStringArray([
		"sign_in", "session", "sign_out", "search", "open_listing", "library", "install", "uninstall",
		"launch", "game_status", "quote", "purchase", "top_up_link", "redeem", "review", "bug_report",
		"friends", "friends_playing", "friend_request", "friend_respond", "unfriend", "open_friends",
		"open_chat", "send_message", "invite", "join_channel", "cli_status",
		"launcher_state", "chat_state", "uri_check",
	])
	check(names.size() == documented.size(), "the tool list has %d tools, expected %d" % [names.size(), documented.size()])
	for doc_name in documented:
		check(names.has(doc_name), "tool %s is registered" % doc_name)
	for req_name in mcp.REQUIRED.keys():
		check(names.has(req_name), "required arguments name a real tool: %s" % req_name)
	for pub_name in mcp.PUBLIC_TOOLS:
		check(names.has(pub_name), "public tools name a real tool: %s" % pub_name)

	check(not session.is_authenticated(), "the test starts signed out")
	# Signed out, every account tool says to sign in, and nothing is put in front of the person.
	var confirm: Node = root.get_node("Confirm")
	for tool_name in names:
		if mcp.PUBLIC_TOOLS.has(tool_name):
			continue
		var args := {"game_uid": "g", "code": "c", "username": "u", "target": "t", "text": "x", "message": "m", "q": "q", "amount_cents": 500, "accept": true, "uri": "blazium://library"}
		var result: Dictionary = mcp.refusal(args, tool_name)
		check(not bool(result.get("ok", true)), "%s is refused while signed out" % tool_name)
		check(str(result.get("error", "")).contains("sign_in"), "%s names sign_in" % tool_name)
		check(not confirm.is_pending(), "%s opened no dialog while signed out" % tool_name)

	# Signed-out diagnostic tools still work safely without returning secrets.
	var early_state: Dictionary = mcp._run({}, "launcher_state")
	check(bool(early_state.get("ok", false)) and not bool(early_state.get("signed_in", true)), "launcher_state reports signed_out safely")
	check(not JSON.stringify(early_state).contains("token"), "launcher_state omits tokens")
	var valid_uri: Dictionary = mcp._run({"uri": "blazium://install/12345678-1234-4234-8234-123456789abc?channel=beta"}, "uri_check")
	check(bool(valid_uri.get("ok", false)) and str(valid_uri.get("route", "")) == "install_prompt" and bool(valid_uri.get("requires_account", false)), "uri_check validates install routes")
	var hub_uri: Dictionary = mcp._run({"uri": "blazium://hub/open"}, "uri_check")
	check(not bool(hub_uri.get("ok", true)) and str(hub_uri.get("parsed", {}).get("error", "")).contains("Hub"), "uri_check flags hub-only links")
	var remote_uri: Dictionary = remote._uri_check({"uri": "blazium://launcher"})
	check(bool(remote_uri.get("ok", false)) and not bool(remote_uri.get("requires_account", true)), "LauncherRemote uri_check matches")
	var remote_state: Dictionary = remote._launcher_state({})
	check(bool(remote_state.get("ok", false)), "LauncherRemote launcher_state answers cleanly")

	# A missing argument is refused by name, even before the sign-in check.
	var missing: Dictionary = mcp.refusal({}, "redeem")
	check(str(missing.get("error", "")) == "code is required", "a missing code is named")
	check(str(mcp.refusal({"game_uid": "  "}, "launch").get("error", "")) == "game_uid is required", "a blank game_uid is refused")
	check(str(mcp.refusal({"game_uid": "g"}, "bug_report").get("error", "")) == "message is required", "a missing message is named")
	check(str(mcp.refusal({}, "friend_respond").get("error", "")) == "accept is required", "friend_respond requires accept")
	check(str(mcp.refusal({}, "uri_check").get("error", "")) == "uri is required", "uri_check requires uri")
	check(mcp.refusal({}, "session").is_empty(), "session needs nothing")
	check(mcp.refusal({"q": "snake"}, "search").is_empty(), "search needs no account")
	check(not mcp.refusal({}, "search").is_empty(), "search needs a query")

	# The Profile page shows people-readable rows, and a null from the service never reads as "<null>".
	check(session.text_of(null) == "", "null is empty text")
	check(session.text_of("<null>") == "", "the host's word for null is empty text")
	session.profile = {"logged_on": true, "user_id": 0, "uid": "abc", "display_name": null, "avatar_url": null, "username": "snake", "jwt": "secret"}
	var rows: Array = session.profile_rows()
	var flat := JSON.stringify(rows)
	check(flat.contains("snake") and flat.contains("Not set") and flat.contains("abc"), "the profile rows name the person")
	check(not flat.contains("null") and not flat.contains("secret") and not flat.contains("logged_on"), "the profile rows hide raw fields")
	session.profile = {}
	check(session.error_text({"ok": false, "code": "game_mismatch"}) == session.GAME_MISMATCH_TEXT, "a host refusal for another game is put in words")
	check(session.error_text({"error": {"message": "Nope"}}) == "Nope", "service messages pass through")

	# Helper windows open beside the launcher, on its screen, inside the usable area.
	var shell_script := load("res://scripts/shell.gd")
	var usable := Rect2i(0, 0, 1920, 1040)
	var spot: Vector2i = shell_script.window_spot(Rect2i(100, 100, 1100, 720), Vector2i(420, 640), usable)
	check(spot == Vector2i(1212, 100), "the friends window opens to the right when it fits, got %s" % spot)
	spot = shell_script.window_spot(Rect2i(1000, 100, 1000 - 80, 720), Vector2i(420, 640), usable)
	check(spot.x == 1000 - 420 - 12, "it opens to the left when the right side is full, got %s" % spot)
	spot = shell_script.window_spot(Rect2i(0, 0, 1920, 1040), Vector2i(420, 640), usable)
	check(spot.x >= 0 and spot.x + 420 <= 1920, "it stays on screen over a full-screen launcher, got %s" % spot)
	spot = shell_script.window_spot(Rect2i(500, 900, 800, 600), Vector2i(420, 640), usable)
	check(spot.y + 640 <= 1040, "it is never pushed below the screen, got %s" % spot)
	check(spot.y >= 0, "nor above it")

	mcp._outcome("friend", {"ok": false, "error": {"message": "A declined request can be sent again tomorrow"}}, "sent")
	check(not bool(mcp.last_action.get("ok", true)) and str(mcp.last_action.get("message", "")) == "A declined request can be sent again tomorrow", "a refused confirmed action is kept in words for session")
	mcp._outcome("friend", {"ok": true}, "Friend request sent to puck")
	check(bool(mcp.last_action.get("ok", false)) and str(mcp.last_action.get("message", "")) == "Friend request sent to puck", "a confirmed action that worked is kept for session")
	var first: Vector2i = shell_script.window_spot(Rect2i(100, 100, 700, 720), Vector2i(420, 640), usable)
	var second: Vector2i = shell_script.window_spot(Rect2i(100, 100, 700, 720), Vector2i(420, 640), usable, Rect2i(first, Vector2i(420, 640)))
	check(not Rect2i(first, Vector2i(420, 640)).intersects(Rect2i(second, Vector2i(420, 640))), "a second helper window does not cover the first")
	var tight: Vector2i = shell_script.window_spot(Rect2i(100, 100, 1000, 720), Vector2i(420, 640), usable, Rect2i(1112, 100, 420, 640))
	check(Rect2i(tight, Vector2i(420, 640)).end.x <= usable.end.x, "a second helper window stays on the screen")

	# Authenticated MCP flow validation (open_chat, friend_respond, top_up_link, uninstall, chat_state).
	var stub := McpStubHost.new()
	session.use_host_for_tests(stub)
	var game_uid := "550e8400-e29b-41d4-a716-446655440099"
	session._scripted = {
		"list_friends": {"success": true, "data": {"requests": [{"username": "puck", "uid": "req-puck-1"}], "friends": []}},
		"respond_friend_request": {"success": true, "data": {"status": "accepted", "username": "puck"}},
		"create_top_up": {"success": false, "error": {"message": "Card checkouts disabled in test"}},
		"get_payment_options": {"success": false},
		"get_library": {"success": true, "data": {"library": []}},
		"get_game_overview": {"success": true, "data": {"name": "Harbor"}},
		"get_game_changelog": {"success": true, "data": {}},
	}

	# open_chat validation & auto-detection.
	var bad_kind: Dictionary = mcp._run({"kind": "invalid", "target": "ada"}, "open_chat")
	check(not bool(bad_kind.get("ok", true)), "open_chat rejects unknown kind")
	var bad_uid: Dictionary = mcp._run({"kind": "game", "target": "not-a-uid"}, "open_chat")
	check(not bool(bad_uid.get("ok", true)), "open_chat rejects invalid game uid")
	var bad_user: Dictionary = mcp._run({"kind": "friend", "target": "bad user"}, "open_chat")
	check(not bool(bad_user.get("ok", true)), "open_chat rejects invalid friend target")
	var good_game_chat: Dictionary = mcp._run({"target": game_uid}, "open_chat")
	check(bool(good_game_chat.get("ok", false)) and str(good_game_chat.get("kind", "")) == "game", "open_chat auto-detects game uid")
	var good_friend_chat: Dictionary = mcp._run({"kind": "friend", "target": "ada"}, "open_chat")
	check(bool(good_friend_chat.get("ok", false)) and str(good_friend_chat.get("kind", "")) == "friend", "open_chat opens friend tab")

	var chat_snap: Dictionary = mcp._run({}, "chat_state")
	check(bool(chat_snap.get("ok", false)) and (chat_snap.get("tabs", []) as Array).size() == 2, "chat_state inspects all open tabs")

	# friend_respond resolves incoming request by username, confirms, and resets friend cache.
	var bad_bool: Dictionary = mcp._run({"username": "puck", "accept": "yes"}, "friend_respond")
	check(not bool(bad_bool.get("ok", true)), "friend_respond rejects non-boolean accept")
	var missing_target: Dictionary = mcp._run({"accept": true}, "friend_respond")
	check(not bool(missing_target.get("ok", true)), "friend_respond requires username or request_uid")
	var no_req: Dictionary = mcp._run({"username": "nobody", "accept": true}, "friend_respond")
	check(not bool(no_req.get("ok", true)), "friend_respond fails cleanly when no incoming request matches")
	session._friends_loaded = true
	var ask_resp: Dictionary = mcp._run({"username": "puck", "accept": true}, "friend_respond")
	check(bool(ask_resp.get("needs_confirm", false)) and str(ask_resp.get("confirm_id", "")) == "friend_respond", "friend_respond opens confirm dialog")
	var state_while_confirm: Dictionary = mcp._run({}, "launcher_state")
	check(bool(state_while_confirm.get("confirm", {}).get("pending", false)) and str(state_while_confirm.get("confirm", {}).get("id", "")) == "friend_respond", "launcher_state reports pending confirm")
	confirm._accept()
	check(bool(mcp.last_action.get("ok", false)) and str(mcp.last_action.get("id", "")) == "friend_respond", "friend_respond records ok outcome")
	check(not session._friends_loaded, "friend_respond invalidates friend cache on accept")

	# top_up_link failure does not poll an empty uid and records failure outcome cleanly.
	var ask_top: Dictionary = mcp._run({"amount_cents": 1000}, "top_up_link")
	check(bool(ask_top.get("needs_confirm", false)) and str(ask_top.get("confirm_id", "")) == "top_up", "top_up_link asks confirm")
	confirm._accept()
	check(not bool(mcp.last_action.get("ok", true)) and str(mcp.last_action.get("id", "")) == "top_up", "top_up_link error records failed outcome")
	check(root.get_node("Shell").pending_page != "topup", "top_up_link error does not enter empty topup polling")

	# uninstall confirm records outcome in last_action.
	var inst_dir: String = installs.game_dir(game_uid)
	DirAccess.make_dir_recursive_absolute(inst_dir)
	var dummy := FileAccess.open(inst_dir.path_join("installed.path"), FileAccess.WRITE)
	dummy.store_string(inst_dir.path_join("game.exe"))
	dummy.close()
	var ask_un: Dictionary = mcp._run({"game_uid": game_uid}, "uninstall")
	check(bool(ask_un.get("needs_confirm", false)) and str(ask_un.get("confirm_id", "")) == "uninstall", "uninstall asks confirm")
	confirm._accept()
	check(bool(mcp.last_action.get("ok", false)) and str(mcp.last_action.get("id", "")) == "uninstall", "uninstall records outcome in last_action")
	check(not installs.is_installed(game_uid), "uninstall removes local marker")

	var chat: Node = root.get_node("Shell").chat_window()
	check(chat.tab_count() == 2, "chat window holds the two tabs")
	mcp._run({}, "sign_out")
	check(chat.tab_count() == 0, "signing out forgets every chat tab")
	check(not session.is_authenticated(), "the previous account is signed out")
	for tool in ["session", "launcher_state"]:
		var state: Dictionary = mcp._run({}, tool)
		check(state.get("last_action") == {}, "%s forgets the previous person's action" % tool)

	# A failed choice must block sign-in even outside the window.
	var parent := OS.get_user_data_dir().path_join("mcp-choice-%d" % Time.get_ticks_usec())
	LabPolicy.use_for_tests({}, parent.path_join("shared"))
	check(not LabPolicy.set_shared_choice(true), "missing parent prevents saving shared mode")
	var blocked: Dictionary = mcp._run({"open_browser": false}, "sign_in")
	check(not blocked.get("ok", true) and not blocked.get("pending", false), "a failed choice cannot start a sign-in")
	check(str(blocked.get("error", "")).contains("launcher sign-in screen"), "the error explains where to retry")
	check(stub.login_attempts == 0, "the host did not start an unprotected sign-in")
	check(DirAccess.make_dir_absolute(parent) == OK and LabPolicy.set_shared_choice(true), "the player can retry after fixing permissions")
	var retry: Dictionary = mcp._run({"open_browser": false}, "sign_in")
	check(retry.get("pending", false) and stub.login_attempts == 1, "the saved choice allows sign-in again")
	LabPolicy.set_shared_choice(false)
	DirAccess.remove_absolute(parent)
	LabPolicy.use_for_tests({})
	session._scripted = {}
	session.use_host_for_tests(null)
	stub.free()
	if _failed:
		quit(1)
		return
	print("player mcp ok")
	quit(0)

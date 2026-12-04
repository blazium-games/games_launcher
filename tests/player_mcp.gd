extends SceneTree
## The launcher's own MCP tools. Offline: nothing here signs in or reaches the service.

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	var mcp: Node = root.get_node("PlayerMcp")
	var session: Node = root.get_node("Session")
	var names: PackedStringArray = mcp.tool_names()
	var documented := PackedStringArray([
		"sign_in", "session", "sign_out", "search", "open_listing", "library", "install", "uninstall",
		"launch", "game_status", "quote", "purchase", "top_up_link", "redeem", "review", "bug_report",
		"friends", "friends_playing", "friend_request", "unfriend", "open_friends", "open_chat", "send_message",
		"invite", "join_channel", "cli_status",
	])
	check(names.size() == documented.size(), "the tool list has %d tools, expected %d" % [names.size(), documented.size()])
	for name in documented:
		check(names.has(name), "tool %s is registered" % name)
	for name in mcp.REQUIRED.keys():
		check(names.has(name), "required arguments name a real tool: %s" % name)
	for name in mcp.PUBLIC_TOOLS:
		check(names.has(name), "public tools name a real tool: %s" % name)

	check(not session.is_authenticated(), "the test starts signed out")
	# Signed out, every account tool says to sign in, and nothing is put in front of the person.
	var confirm: Node = root.get_node("Confirm")
	for name in names:
		if mcp.PUBLIC_TOOLS.has(name):
			continue
		var args := {"game_uid": "g", "code": "c", "username": "u", "target": "t", "text": "x", "message": "m", "q": "q", "amount_cents": 500}
		var result: Dictionary = mcp.refusal(args, name)
		check(not bool(result.get("ok", true)), "%s is refused while signed out" % name)
		check(str(result.get("error", "")).contains("sign_in"), "%s names sign_in" % name)
		check(not confirm.is_pending(), "%s opened no dialog while signed out" % name)

	# A missing argument is refused by name, even before the sign-in check.
	var missing: Dictionary = mcp.refusal({}, "redeem")
	check(str(missing.get("error", "")) == "code is required", "a missing code is named")
	check(str(mcp.refusal({"game_uid": "  "}, "launch").get("error", "")) == "game_uid is required", "a blank game_uid is refused")
	check(str(mcp.refusal({"game_uid": "g"}, "bug_report").get("error", "")) == "message is required", "a missing message is named")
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
	var shell := load("res://scripts/shell.gd")
	var usable := Rect2i(0, 0, 1920, 1040)
	var spot: Vector2i = shell.window_spot(Rect2i(100, 100, 1100, 720), Vector2i(420, 640), usable)
	check(spot == Vector2i(1212, 100), "the friends window opens to the right when it fits, got %s" % spot)
	spot = shell.window_spot(Rect2i(1000, 100, 1000 - 80, 720), Vector2i(420, 640), usable)
	check(spot.x == 1000 - 420 - 12, "it opens to the left when the right side is full, got %s" % spot)
	spot = shell.window_spot(Rect2i(0, 0, 1920, 1040), Vector2i(420, 640), usable)
	check(spot.x >= 0 and spot.x + 420 <= 1920, "it stays on screen over a full-screen launcher, got %s" % spot)
	spot = shell.window_spot(Rect2i(500, 900, 800, 600), Vector2i(420, 640), usable)
	check(spot.y + 640 <= 1040, "it is never pushed below the screen, got %s" % spot)
	check(spot.y >= 0, "nor above it")

	if _failed:
		quit(1)
		return
	mcp._outcome("friend", {"ok": false, "error": {"message": "A declined request can be sent again tomorrow"}}, "sent")
	check(not bool(mcp.last_action.get("ok", true)) and str(mcp.last_action.get("message", "")) == "A declined request can be sent again tomorrow", "a refused confirmed action is kept in words for session")
	mcp._outcome("friend", {"ok": true}, "Friend request sent to puck")
	check(bool(mcp.last_action.get("ok", false)) and str(mcp.last_action.get("message", "")) == "Friend request sent to puck", "a confirmed action that worked is kept for session")
	var first: Vector2i = shell.window_spot(Rect2i(100, 100, 700, 720), Vector2i(420, 640), usable)
	var second: Vector2i = shell.window_spot(Rect2i(100, 100, 700, 720), Vector2i(420, 640), usable, Rect2i(first, Vector2i(420, 640)))
	check(not Rect2i(first, Vector2i(420, 640)).intersects(Rect2i(second, Vector2i(420, 640))), "a second helper window does not cover the first")
	var tight: Vector2i = shell.window_spot(Rect2i(100, 100, 1000, 720), Vector2i(420, 640), usable, Rect2i(1112, 100, 420, 640))
	check(Rect2i(tight, Vector2i(420, 640)).end.x <= usable.end.x, "a second helper window stays on the screen")
	var chat: Node = root.get_node("Shell").chat_window()
	chat.open_friend("ada")
	check(chat.tab_count() == 1, "a friend chat tab opens")
	session.signed_out.emit()
	check(chat.tab_count() == 0, "signing out forgets every chat tab")
	print("player mcp ok")
	quit(0)
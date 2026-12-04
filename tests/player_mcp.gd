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
		"friends", "friends_playing", "friend_request", "open_friends", "open_chat", "send_message",
		"invite", "join_channel",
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

	if _failed:
		quit(1)
		return
	print("player mcp ok")
	quit(0)
extends Node
## Player tools only, localhost. Confirm before purchase, top-up, redeem, friend requests, sends, and invites.

const TOOLS := [
	["sign_in", "Start signing in and return the link and short code. The person finishes in a browser. wait_seconds waits for them", {"open_browser": "boolean", "wait_seconds": "integer"}],
	["session", "Whether someone is signed in, who, and the sign-in link while one is open. Never returns a token", {}],
	["sign_out", "Sign out and delete the kept session", {}],
	["search", "Search the catalog", {"q": "string"}],
	["open_listing", "Open a game listing", {"game_uid": "string"}],
	["library", "List owned games", {}],
	["install", "Install an owned game", {"game_uid": "string", "channel": "string"}],
	["uninstall", "Uninstall a local copy after confirm", {"game_uid": "string"}],
	["launch", "Launch an owned installed game", {"game_uid": "string"}],
	["game_status", "installed, running, or not_installed", {"game_uid": "string"}],
	["quote", "Live purchase quote", {"game_uid": "string", "kind": "string", "amount_cents": "integer"}],
	["purchase", "Buy or donate with wallet balance after confirm", {"game_uid": "string", "kind": "string", "amount_cents": "integer"}],
	["top_up_link", "Open a live card Checkout link after confirm", {"amount_cents": "integer"}],
	["redeem", "Redeem a key after confirm", {"code": "string"}],
	["review", "Write a review for a game you own or played", {"game_uid": "string", "enjoyed": "boolean", "quality": "integer", "with_friends": "boolean", "text": "string"}],
	["bug_report", "Report a bug for a game you own or played", {"game_uid": "string", "message": "string"}],
	["friends", "List friends and requests", {}],
	["friends_playing", "What friends are playing", {}],
	["friend_request", "Send a friend request after confirm", {"username": "string"}],
	["open_friends", "Open the friends window", {}],
	["open_chat", "Open a friend or game chat tab", {"kind": "string", "target": "string"}],
	["send_message", "Send a chat message after confirm", {"target": "string", "text": "string"}],
	["invite", "Invite a friend to a game after confirm", {"username": "string", "game_uid": "string"}],
	["join_channel", "Join a game channel", {"game_uid": "string"}],
]

## Every tool except these needs a signed-in account. They answer before anything is shown to the person.
const PUBLIC_TOOLS := ["sign_in", "session", "sign_out", "search", "open_listing", "game_status", "uninstall"]
const SIGN_IN_FIRST := "Not signed in. Call sign_in first, then try again."
## Arguments a tool cannot run without. A missing one is refused by name instead of reaching the service.
const REQUIRED := {
	"open_listing": ["game_uid"],
	"install": ["game_uid"],
	"uninstall": ["game_uid"],
	"launch": ["game_uid"],
	"game_status": ["game_uid"],
	"quote": ["game_uid"],
	"purchase": ["game_uid"],
	"review": ["game_uid"],
	"bug_report": ["game_uid", "message"],
	"join_channel": ["game_uid"],
	"redeem": ["code"],
	"friend_request": ["username"],
	"invite": ["username", "game_uid"],
	"open_chat": ["target"],
	"send_message": ["target", "text"],
	"search": ["q"],
}


func _ready() -> void:
	call_deferred("_register")


func _register() -> void:
	if not Engine.has_singleton("JustAMCPRuntime"):
		return
	var runtime = Engine.get_singleton("JustAMCPRuntime")
	if not runtime.has_method("register_tool"):
		return
	for spec in TOOLS:
		var schema := {"type": "object", "properties": {}, "additionalProperties": false}
		for key in spec[2].keys():
			schema["properties"][key] = {"type": spec[2][key]}
		if REQUIRED.has(spec[0]):
			schema["required"] = REQUIRED[spec[0]]
		runtime.register_tool(spec[0], spec[1], schema, Callable(self, "_run").bind(spec[0]))


func tool_names() -> PackedStringArray:
	var names: PackedStringArray = []
	for spec in TOOLS:
		names.append(spec[0])
	return names


## Starts a sign-in and hands back the link and short code, so a person on another screen can
## finish it. With wait_seconds it then waits for them. It never reports a token.
func _sign_in(open_browser: bool, wait_seconds: int) -> Dictionary:
	if Session.is_authenticated():
		return {"ok": true, "signed_in": true, "session": Session.status()}
	Session.start_login(open_browser)
	var waited := 0.0
	while waited < 20.0 and Session.login_url == "" and Session.login_error == "":
		await get_tree().create_timer(0.25).timeout
		waited += 0.25
	if Session.login_error != "":
		return {"ok": false, "error": Session.login_error}
	if Session.login_url == "":
		return {"ok": false, "error": "The sign-in service did not answer. Try again."}
	var waited_for_person := 0.0
	while waited_for_person < float(wait_seconds) and not Session.is_authenticated() and Session.login_error == "":
		await get_tree().create_timer(1.0).timeout
		waited_for_person += 1.0
	if Session.is_authenticated():
		return {"ok": true, "signed_in": true, "session": Session.status()}
	if Session.login_error != "":
		return {"ok": false, "error": Session.login_error}
	return {"ok": true, "signed_in": false, "session": Session.status(), "message": "Open the link and sign in, then call session to see when it is done."}


## Why a call cannot run yet, or an empty dictionary when it can.
func refusal(args: Dictionary, name: String) -> Dictionary:
	for key in REQUIRED.get(name, []):
		if str(args.get(key, "")).strip_edges().is_empty():
			return {"ok": false, "error": "%s is required" % key}
	if not PUBLIC_TOOLS.has(name) and not Session.is_authenticated():
		return {"ok": false, "error": SIGN_IN_FIRST, "needs_sign_in": true}
	return {}


func _run(args: Dictionary, name: String) -> Dictionary:
	var refused := refusal(args, name)
	if not refused.is_empty():
		return refused
	match name:
		"sign_in":
			return await _sign_in(bool(args.get("open_browser", true)), clampi(int(args.get("wait_seconds", 0)), 0, 600))
		"session":
			return {"ok": true, "session": Session.status()}
		"sign_out":
			Session.sign_out()
			return {"ok": true, "session": Session.status()}
		"search":
			return Session.search_games(str(args.get("q", "")))
		"open_listing":
			Shell.show_listing(str(args.get("game_uid", "")), false)
			return {"ok": true}
		"library":
			return Session.library()
		"install":
			return await Installs.install_file_with_progress(str(args.get("game_uid", "")), Installs.pick_file(str(args.get("game_uid", "")), str(args.get("channel", ""))))
		"uninstall":
			var game_uid := str(args.get("game_uid", ""))
			if Installs.install_in_progress(game_uid):
				return {"ok": false, "error": "Wait for the install to finish"}
			if not Installs.is_installed(game_uid) and not Installs.is_running(game_uid):
				return {"ok": false, "error": "That game is not installed"}
			var title := Session.display_name(Session.game_title(game_uid), game_uid)
			var running := Installs.is_running(game_uid)
			return Confirm.ask("uninstall", "Uninstall %s?" % title, Installs.uninstall_prompt(title, running), func ():
				Installs.uninstall(game_uid, true)
			)
		"launch":
			return Installs.launch(str(args.get("game_uid", "")))
		"game_status":
			var status := Installs.status(str(args.get("game_uid", "")))
			return {"ok": true, "status": "not_installed" if status == "stopped" else status}
		"quote":
			return Session.quote(str(args.get("game_uid", "")), str(args.get("kind", "purchase")), int(args.get("amount_cents", 0)))
		"purchase":
			var game_uid := str(args.get("game_uid", ""))
			var kind := str(args.get("kind", "purchase"))
			var quoted := Session.quote(game_uid, kind, int(args.get("amount_cents", 0)))
			if not Session.ok(quoted):
				return {"ok": false, "error": Session.error_text(quoted)}
			var total := int(quoted.get("total_cents", args.get("amount_cents", 0)))
			var title := Session.display_name(Session.game_title(game_uid), game_uid)
			var price := int(quoted.get("price_cents", args.get("amount_cents", 0)))
			return Confirm.ask("purchase", "Buy %s?" % title, Session.purchase_confirm_text(total, title), func ():
				var result := Session.purchase(game_uid, kind, price, total, Session.purchase_key(game_uid, kind, total))
				if Session.ok(result):
					Session.clear_purchase_key(game_uid, kind, total)
			)
		"top_up_link":
			Session.load_payment_options()
			var cents := int(args.get("amount_cents", 0))
			if cents < Session.top_up_min_cents() or cents > Session.top_up_max_cents():
				return {"ok": false, "error": Session.top_up_refusal()}
			return Confirm.ask("top_up", "Add funds?", Session.card_checkout_text(cents), func ():
				var created := Session.create_top_up(cents)
				var url := str(created.get("checkout_url", ""))
				if not url.is_empty():
					External.open(url)
				Shell.poll_top_up(str(created.get("top_up_uid", "")))
			)
		"redeem":
			return Confirm.ask("redeem", "Redeem this key?", str(args.get("code", "")), func ():
				Session.redeem(str(args.get("code", "")))
			)
		"review":
			return Session.write_review(str(args.get("game_uid", "")), bool(args.get("enjoyed", false)), int(args.get("quality", 0)), bool(args.get("with_friends", false)), str(args.get("text", "")))
		"bug_report":
			return Session.report_bug(str(args.get("game_uid", "")), str(args.get("message", "")))
		"friends":
			return Session.friends()
		"friends_playing":
			return Session.friends_playing()
		"friend_request":
			return Confirm.ask("friend", "Send friend request?", str(args.get("username", "")), func ():
				Session.send_friend_request(str(args.get("username", "")))
			)
		"open_friends":
			Shell.open_friends()
			return {"ok": true}
		"open_chat":
			if str(args.get("kind", "")) == "game":
				Shell.open_chat_game(str(args.get("target", "")))
			else:
				Shell.open_chat_friend(str(args.get("target", "")))
			return {"ok": true}
		"send_message":
			return Confirm.ask("send", "Send this message?", "To %s: %s" % [str(args.get("target", "")), str(args.get("text", ""))], func ():
				IrcClient.send_privmsg(str(args.get("target", "")), str(args.get("text", "")))
			)
		"invite":
			return Confirm.ask("invite", "Invite this friend?", str(args.get("username", "")), func ():
				IrcClient.send_invite(str(args.get("username", "")), str(args.get("game_uid", "")))
			)
		"join_channel":
			IrcClient.join_game(str(args.get("game_uid", "")))
			Shell.open_chat_game(str(args.get("game_uid", "")))
			return {"ok": true}
	return {"ok": false, "error": "unknown tool"}

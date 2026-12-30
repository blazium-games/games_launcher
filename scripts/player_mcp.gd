extends Node
## Player tools only, localhost. Confirm before purchase, top-up, redeem, friend requests, removing a friend, sends, and invites.
## A computer's managed policy (scripts/lab_policy.gd) refuses the tools for whatever it turns off.

const LabPolicy := preload("res://scripts/lab_policy.gd")

const TOOLS := [
	["sign_in", "Start signing in. Returns at once. The person finishes in a browser; call session for the link and short code and to see when it is done", {"open_browser": "boolean"}],
	["session", "Whether someone is signed in, who, and the sign-in link while one is open. Never returns a token", {}],
	["sign_out", "Sign out and delete the kept session", {}],
	["search", "Search the catalog", {"q": "string"}],
	["open_listing", "Open a game listing", {"game_uid": "string"}],
	["library", "List owned games", {}],
	["install", "Start installing an owned game and return at once. Poll game_status for installing, then installed", {"game_uid": "string", "channel": "string"}],
	["uninstall", "Uninstall a local copy after confirm", {"game_uid": "string"}],
	["launch", "Launch an owned installed game", {"game_uid": "string"}],
	["game_status", "installing, installed, running, or not_installed", {"game_uid": "string"}],
	["quote", "Live purchase quote", {"game_uid": "string", "kind": "string", "amount_cents": "integer"}],
	["purchase", "Buy or donate with wallet balance after confirm", {"game_uid": "string", "kind": "string", "amount_cents": "integer"}],
	["top_up_link", "Open a live card Checkout link after confirm", {"amount_cents": "integer"}],
	["redeem", "Redeem a key after confirm", {"code": "string"}],
	["review", "Write a review for a game you own or played", {"game_uid": "string", "enjoyed": "boolean", "quality": "integer", "with_friends": "boolean", "text": "string"}],
	["bug_report", "Report a bug for a game you own or played", {"game_uid": "string", "message": "string"}],
	["friends", "List friends and requests", {}],
	["friends_playing", "What friends are playing", {}],
	["friend_request", "Send a friend request after confirm", {"username": "string"}],
	["friend_respond", "Accept or decline a pending incoming friend request after confirm", {"username": "string", "request_uid": "string", "accept": "boolean"}],
	["unfriend", "Remove a friend, or take back a friend request that has not been answered, after confirm", {"username": "string"}],
	["open_friends", "Open the friends window", {}],
	["open_chat", "Open a friend or game chat tab", {"kind": "string", "target": "string"}],
	["send_message", "Send a chat message after confirm. target is a friend username or a game uid (that game's chat)", {"target": "string", "text": "string"}],
	["invite", "Invite a friend to a game after confirm", {"username": "string", "game_uid": "string"}],
	["join_channel", "Join a game channel", {"game_uid": "string"}],
	["cli_status", "Where blazium-cli is on this computer, its version, whether a terminal finds it by name, and whether the launcher has its own copy to install. Reads only", {}],
	["launcher_state", "Read current page, notice, pending confirm dialog, helper windows, chat summary, and install counts. Reads only; never returns secrets or tokens", {}],
	["chat_state", "Inspect IRC connection state, joined game channels, outbox queue, and open chat tabs without sending anything", {}],
	["uri_check", "Validate a blazium:// URI and return its parsed route plan without navigating or changing state", {"uri": "string"}],
]

## Every tool except these needs a signed-in account. They answer before anything is shown to the person.
const PUBLIC_TOOLS := ["sign_in", "session", "sign_out", "search", "open_listing", "game_status", "uninstall", "cli_status", "launcher_state", "uri_check"]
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
	"friend_respond": ["accept"],
	"unfriend": ["username"],
	"invite": ["username", "game_uid"],
	"open_chat": ["target"],
	"send_message": ["target", "text"],
	"search": ["q"],
	"uri_check": ["uri"],
}


func _ready() -> void:
	Session.signed_out.connect(_on_signed_out)
	call_deferred("_register")


func _on_signed_out() -> void:
	# Both public status tools return this field. It can name a purchase or a friend.
	last_action = {}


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


## Starts a sign-in and returns at once. The runtime calls tools synchronously, so nothing here waits.
## The link and short code show up in session once the service has answered. It never reports a token.
func _sign_in(open_browser: bool) -> Dictionary:
	if Session.is_authenticated():
		return {"ok": true, "signed_in": true, "session": Session.status()}
	if LabPolicy.choice_failed():
		return {"ok": false, "error": "Could not save the shared computer setting. Retry on the launcher sign-in screen."}
	var waiting_on_person: bool = Session.login_url != "" and Session.login_error == "" and Session.login_state in [1, 2, 3]
	if not waiting_on_person:
		Session.start_login(open_browser)
	if Session.login_error != "":
		return {"ok": false, "error": Session.login_error}
	return {"ok": true, "signed_in": false, "pending": true, "session": Session.status(), "message": "Sign-in started. Call session for the link and code, open the link in a browser, and call session again to see when it is done."}


## Why a call cannot run yet, or an empty dictionary when it can.
func refusal(args: Dictionary, name: String) -> Dictionary:
	for key in REQUIRED.get(name, []):
		if not args.has(key) or str(args.get(key, "")).strip_edges().is_empty():
			return {"ok": false, "error": "%s is required" % key}
	var blocked := LabPolicy.tool_block(LabPolicy.active(), name)
	if blocked != "":
		return {"ok": false, "error": blocked, "blocked_by_policy": true}
	if not PUBLIC_TOOLS.has(name) and not Session.is_authenticated():
		return {"ok": false, "error": SIGN_IN_FIRST, "needs_sign_in": true}
	return {}


## What the last confirmed action did. A confirm answers later, so the result is kept for `session`
## and shown in the launcher window.
var last_action: Dictionary = {}


func _outcome(id: String, result: Dictionary, done: String) -> void:
	var okay := Session.ok(result)
	var text := done if okay else Session.error_text(result)
	last_action = {"id": id, "ok": okay, "message": text}
	Shell.show_flash(text)


func launcher_state_snapshot() -> Dictionary:
	var safe_extra := {}
	for key in ["uid", "channel", "q", "username", "launch"]:
		if Shell.pending_extra.has(key):
			safe_extra[key] = Shell.pending_extra[key]
	if Shell.pending_extra.has("code"):
		safe_extra["has_code"] = not str(Shell.pending_extra.get("code", "")).is_empty()
	var confirm_title := ""
	if Confirm._title != null:
		confirm_title = Confirm._title.text
	return {
		"ok": true,
		"signed_in": Session.is_authenticated(),
		"page": Shell.pending_page,
		"extra": safe_extra,
		"notice": Shell.notice,
		"pending_uri": Session.pending_uri,
		"last_action": last_action,
		"policy": LabPolicy.summary(LabPolicy.active()),
		"confirm": {
			"pending": Confirm.is_pending(),
			"id": Confirm._pending_id,
			"title": confirm_title,
			"body": Confirm.pending_body() if Confirm.is_pending() else "",
		},
		"windows": {
			"friends_open": Shell._friends != null and Shell._friends.visible,
			"chat_open": Shell._chats != null and Shell._chats.visible,
		},
		"chat": {
			"state": IrcClient.state_text(),
			"connected": IrcClient.connected,
			"registered": IrcClient.registered,
			"login_refused": IrcClient.login_refused,
			"unread_total": ChatStore.total_unread(),
			"tab_count": ChatStore.order.size(),
		},
		"installs": {
			"installed_count": Installs.installed_game_uids().size(),
			"revoked_count": Installs.revoked_game_uids().size(),
			"pending_updates": Installs.pending_update_count() if Session.is_authenticated() else 0,
		},
	}


func chat_state_snapshot() -> Dictionary:
	var tabs: Array = []
	for key in ChatStore.order:
		var conv := ChatStore.get_conv(str(key))
		var raw_lines: Array = conv.get("lines", [])
		var recent: Array = []
		var start := maxi(0, raw_lines.size() - 10)
		for i in range(start, raw_lines.size()):
			var entry: Dictionary = raw_lines[i]
			recent.append({
				"at": int(entry.get("at", 0)),
				"nick": str(entry.get("nick", "")),
				"text": str(entry.get("text", "")),
				"mine": bool(entry.get("mine", false)),
				"kind": str(entry.get("kind", "chat")),
				"state": str(entry.get("state", "sent")),
			})
		tabs.append({
			"key": str(key),
			"title": str(conv.get("title", "")),
			"game": bool(conv.get("game", false)),
			"uid": str(conv.get("uid", "")),
			"channel": str(conv.get("channel", "")),
			"unread": int(conv.get("unread", 0)),
			"line_count": raw_lines.size(),
			"recent_lines": recent,
		})
	return {
		"ok": true,
		"state": IrcClient.state_text(),
		"connected": IrcClient.connected,
		"registered": IrcClient.registered,
		"login_refused": IrcClient.login_refused,
		"nick": IrcClient.nick,
		"outbox_size": IrcClient.outbox_size(),
		"pending_joins": IrcClient._pending_joins.duplicate(),
		"active_joins": IrcClient._active_joins.duplicate(),
		"wanted_games": ChatStore.wanted_games(),
		"viewing": ChatStore.viewing,
		"total_unread": ChatStore.total_unread(),
		"tabs": tabs,
	}


func uri_check_snapshot(raw_uri: String) -> Dictionary:
	var parsed: Dictionary = UriRouter.parse(raw_uri)
	var valid := bool(parsed.get("ok", false))
	return {
		"ok": valid,
		"parsed": parsed,
		"route": UriRouter.route_plan(parsed) if valid else "",
		"requires_account": valid and str(parsed.get("host", "")) != "launcher",
		"blocked_by_policy": UriRouter.policy_block(parsed) if valid else "",
	}


func _resolve_friend_request(req_uid: String, username: String) -> Dictionary:
	if not req_uid.is_empty():
		return {"uid": req_uid, "username": username if not username.is_empty() else req_uid}
	var list := Session.friends()
	if not Session.ok(list):
		return {"error": Session.error_text(list)}
	for bucket in ["requests", "incoming"]:
		var rows = list.get(bucket, [])
		if not (rows is Array):
			continue
		for row in rows:
			if not (row is Dictionary):
				continue
			var who := str(row.get("username", "")).strip_edges().to_lower()
			var uid := str(row.get("uid", row.get("request_uid", ""))).strip_edges()
			if who == username and not uid.is_empty():
				return {"uid": uid, "username": who}
	return {"error": "No pending friend request from %s" % username}


func _run(args: Dictionary, name: String) -> Dictionary:
	var refused := refusal(args, name)
	if not refused.is_empty():
		return refused
	match name:
		"sign_in":
			return _sign_in(bool(args.get("open_browser", true)))
		"session":
			return {"ok": true, "session": Session.status(), "last_action": last_action}
		"sign_out":
			Session.sign_out()
			return {"ok": true, "session": Session.status()}
		"search":
			return Session.search_games(str(args.get("q", "")))
		"open_listing":
			Shell.show_listing(str(args.get("game_uid", "")), false)
			return {"ok": true}
		"library":
			Session.invalidate_library()
			return Session.library()
		"install":
			var install_uid := str(args.get("game_uid", ""))
			if Installs.install_in_progress(install_uid):
				return {"ok": true, "started": true, "message": "Already installing"}
			var access := Session.play_options(install_uid)
			if access.join:
				return {"ok": false, "error": Session.no_access_text(access.overview), "store_url": Session.store_url(access.overview)}
			var closed: String = Session.no_install_text(install_uid)
			if closed != "":
				return {"ok": false, "error": closed}
			var listing := Session.files(install_uid)
			var issue := Installs.listing_failure_text(listing)
			if issue != "":
				return {"ok": false, "error": issue}
			var wanted := str(args.get("channel", ""))
			var picked := Installs.pick_download(listing, wanted, Installs.os_name())
			var file_uid := str(picked["file_uid"])
			if file_uid.is_empty():
				if Installs.plays_in_browser(listing, install_uid):
					return {"ok": true, "plays_in_browser": true, "url": Installs.browser_url(install_uid), "message": "This game plays in the browser and is not downloaded"}
				return {"ok": false, "error": Installs.missing_text(wanted, listing.get("files", []), Installs.os_name())}
			# The install yields while it downloads. Started without waiting, it runs on and a failure
			# before the first wait comes back as the result.
			var started = Callable(Installs, "install_file_with_progress").call(install_uid, file_uid, str(picked["channel"]))
			if started is Dictionary:
				return started
			return {"ok": true, "started": true, "message": "Installing. Call game_status to follow it."}
		"uninstall":
			var game_uid := str(args.get("game_uid", ""))
			if Installs.install_in_progress(game_uid):
				return {"ok": false, "error": "Wait for the install to finish"}
			if not Installs.is_installed(game_uid) and not Installs.is_running(game_uid):
				return {"ok": false, "error": "That game is not installed"}
			var title := Session.display_name(Session.game_title(game_uid), game_uid)
			var running := Installs.is_running(game_uid)
			return Confirm.ask("uninstall", Locale.say("Uninstall {0}?", [title]), Installs.uninstall_prompt(title, running), func ():
				var removed := Installs.uninstall(game_uid, true)
				_outcome("uninstall", removed, Locale.say("{0} uninstalled", [title]))
			)
		"launch":
			Session.invalidate_library()
			return Installs.launch(str(args.get("game_uid", "")))
		"game_status":
			var status := Installs.status(str(args.get("game_uid", "")))
			if Installs.install_in_progress(str(args.get("game_uid", ""))):
				status = "installing"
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
			var edition := Session.edition_text(quoted)
			var detail := title if edition == "" else "%s. %s" % [title, edition]
			return Confirm.ask("purchase", Locale.say("Buy {0}?", [title]), Session.purchase_confirm_text(total, detail), func ():
				var result := Session.purchase(game_uid, kind, price, total, Session.purchase_key(game_uid, kind, total))
				if Session.ok(result):
					Session.clear_purchase_key(game_uid, kind, total)
				_outcome("purchase", result, Locale.say("Bought {0}", [title]))
			)
		"top_up_link":
			Session.load_payment_options()
			var cents := int(args.get("amount_cents", 0))
			if cents < Session.top_up_min_cents() or cents > Session.top_up_max_cents():
				return {"ok": false, "error": Session.top_up_refusal()}
			return Confirm.ask("top_up", "Add funds?", Session.card_checkout_text(cents), func ():
				var created := Session.create_top_up(cents)
				var url := str(created.get("checkout_url", ""))
				var top_up_uid := str(created.get("top_up_uid", ""))
				if not Session.ok(created) or url.is_empty() or top_up_uid.is_empty():
					_outcome("top_up", created if not Session.ok(created) else {"ok": false, "error": "Could not start card checkout"}, "")
					return
				External.open(url)
				_outcome("top_up", {"ok": true}, "Opened card Checkout in your browser")
				Shell.poll_top_up(top_up_uid)
			)
		"redeem":
			return Confirm.ask("redeem", "Redeem this key?", str(args.get("code", "")), func ():
				_outcome("redeem", Session.redeem(str(args.get("code", ""))), "Key redeemed. The game is in your library.")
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
			var who := str(args.get("username", "")).strip_edges().to_lower()
			return Confirm.ask("friend", "Send friend request?", Locale.say("Send a friend request to {0}", [who]), func ():
				_outcome("friend", Session.send_friend_request(who), Locale.say("Friend request sent to {0}", [who]))
			)
		"friend_respond":
			if typeof(args.get("accept")) != TYPE_BOOL:
				return {"ok": false, "error": "accept must be true or false"}
			var accept := bool(args.get("accept"))
			var req_uid := str(args.get("request_uid", "")).strip_edges()
			var requester := str(args.get("username", "")).strip_edges().to_lower()
			if req_uid.is_empty() and requester.is_empty():
				return {"ok": false, "error": "request_uid or username is required"}
			var resolved := _resolve_friend_request(req_uid, requester)
			if resolved.has("error"):
				return {"ok": false, "error": str(resolved["error"])}
			var target_uid := str(resolved["uid"])
			var target_name := str(resolved["username"])
			var verb := "Accept" if accept else "Decline"
			return Confirm.ask("friend_respond", Locale.say("{0} {1}?", [verb, target_name], [0]), Locale.say("{0} friend request from {1}", [verb, target_name], [0]), func ():
				var res := Session.respond_friend_request(target_uid, accept)
				var done := Locale.say("Accepted friend request from {0}", [target_name]) if accept else Locale.say("Declined friend request from {0}", [target_name])
				_outcome("friend_respond", res, done)
			)
		"unfriend":
			var former := str(args.get("username", "")).strip_edges().to_lower()
			return Confirm.ask("unfriend", Locale.say("Remove {0}?", [former]), Locale.say("{0} will be removed from your friends, or their pending request taken back.", [former]), func ():
				_outcome("unfriend", Session.remove_friend(former), Locale.say("{0} removed", [former]))
			)
		"open_friends":
			Shell.open_friends()
			return {"ok": true}
		"open_chat":
			var chat_kind := str(args.get("kind", "")).strip_edges().to_lower()
			var chat_target := str(args.get("target", "")).strip_edges()
			if chat_kind != "" and chat_kind != "friend" and chat_kind != "game":
				return {"ok": false, "error": "kind must be friend or game"}
			var want_game := chat_kind == "game" or (chat_kind == "" and UriRouter.valid_uid(chat_target))
			if want_game:
				if not UriRouter.valid_uid(chat_target):
					return {"ok": false, "error": "target must be a valid game uid"}
				Shell.open_chat_game(chat_target)
			else:
				if not IrcClient.target_ok(chat_target):
					return {"ok": false, "error": "target must be a valid username"}
				Shell.open_chat_friend(chat_target)
			var chat_key := ChatStore.key_game(chat_target) if want_game else ChatStore.key_friend(chat_target)
			if not ChatStore.has(chat_key):
				return {"ok": false, "error": ChatStore.limit_text(want_game)}
			return {"ok": true, "kind": "game" if want_game else "friend", "key": chat_key}
		"send_message":
			# A game uid means that game's chat; otherwise the target is a friend or a channel name.
			var raw_target := str(args.get("target", "")).strip_edges()
			var is_game := UriRouter.valid_uid(raw_target)
			var channel := IrcClient.game_channel(raw_target) if is_game else raw_target
			var shown := "%s chat" % Session.display_name(Session.game_title(raw_target), raw_target) if is_game else raw_target
			var message := str(args.get("text", ""))
			return Confirm.ask("send", "Send this message?", Locale.say("To {0}: {1}", [shown, message]), func ():
				if is_game:
					# The same path as the Chat window: the chat is opened in the store and joined, window or not.
					ChatStore.open(ChatStore.key_game(raw_target), Session.display_name(Session.game_title(raw_target), raw_target), true, raw_target.to_lower(), channel)
					IrcClient.join_game(raw_target)
				var sent: Dictionary = IrcClient.send_message(channel, message)
				var done := Locale.say("Message sent to {0}", [shown])
				if bool(sent.get("queued", false)):
					done = Locale.say("Chat is reconnecting. The message to {0} will be sent when it is back.", [shown])
				_outcome("send", {"ok": bool(sent.get("ok", false)), "error": str(sent.get("error", ""))} if not bool(sent.get("ok", false)) else {"ok": true, "queued": bool(sent.get("queued", false))}, done)
			)
		"invite":
			var friend := str(args.get("username", "")).strip_edges().to_lower()
			var invite_uid := str(args.get("game_uid", "")).strip_edges()
			var invite_game := Session.display_name(Session.game_title(invite_uid), invite_uid)
			return Confirm.ask("invite", Locale.say("Invite {0}?", [friend]), Locale.say("Invite {0} to play {1}", [friend, invite_game]), func ():
				var invited := IrcClient.send_invite(friend, invite_uid)
				_outcome("invite", {"ok": true} if invited else {"ok": false, "error": "The invite was not sent. Check that chat is connected."}, Locale.say("Invite sent to {0}", [friend]))
			)
		"cli_status":
			return {"ok": true, "cli": LauncherUpdates.cli_status()}
		"join_channel":
			IrcClient.join_game(str(args.get("game_uid", "")))
			Shell.open_chat_game(str(args.get("game_uid", "")))
			return {"ok": true}
		"launcher_state":
			return launcher_state_snapshot()
		"chat_state":
			return chat_state_snapshot()
		"uri_check":
			return uri_check_snapshot(str(args.get("uri", "")))
	return {"ok": false, "error": "unknown tool"}

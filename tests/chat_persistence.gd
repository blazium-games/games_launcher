extends SceneTree
## The persistent chat: the store keeps history apart from the window, the connection stays up on its own
## schedule, joins are paced, and a server refusal is shown.

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	var store: Node = root.get_node_or_null("ChatStore")
	var irc: Node = root.get_node_or_null("IrcClient")
	if store == null or irc == null:
		push_error("autoload missing")
		quit(1)
		return
	_store(store)
	_keepalive(irc)
	_joins(irc)
	_refusals(irc, store)
	_outbox(irc, store)
	if _failed:
		quit(1)
		return
	print("chat_persistence ok")
	quit(0)


func _store(store: Node) -> void:
	store.clear()
	var friend: String = store.key_friend("Ada")
	check(friend == "friend:ada", "friend keys are lower case")
	var made: Dictionary = store.open(friend, "ada", false)
	check(bool(made["ok"]) and bool(made["created"]), "a chat opens")
	store.add_line(friend, "ada", "hello", 100)
	check(store.unread_of(friend) == 1 and store.total_unread() == 1, "a line nobody is looking at is unread")
	store.set_viewing(friend)
	check(store.total_unread() == 0, "looking at a chat reads it")
	store.add_line(friend, "ada", "again", 101)
	check(store.total_unread() == 0, "a line in the chat being viewed is not unread")
	store.set_viewing("")
	for i in 600:
		store.add_line(friend, "ada", "n%d" % i, 200 + i)
	check(store.get_conv(friend)["lines"].size() == store.MAX_LINES, "history is capped")
	check(store.get_conv(friend)["lines"][-1]["text"] == "n599", "the newest line is kept")
	store.add_line(friend, "me", "mine", 900, true)
	var before: int = store.total_unread()
	store.add_line(friend, "me", "mine too", 901, true)
	check(store.total_unread() == before, "my own lines are not unread")
	for i in store.MAX_DIRECT_CHATS:
		store.open(store.key_friend("u%d" % i), "u%d" % i, false)
	check(not bool(store.open(store.key_friend("one_too_many"), "x", false)["ok"]), "private chats are capped")
	store.want_game("D5CB8EE0-9598-49D1-9CE9-2ED98ACD1610")
	check(store.wanted_games() == ["d5cb8ee0-9598-49d1-9ce9-2ed98acd1610"], "joined games are remembered in lower case")
	check(store.file_for("Ada") == store.file_for("ada") and not store.file_for("ada").contains("ada"), "the chat file does not spell the username")
	store.set_account("persist_test")
	store.open("game:d5cb8ee0-9598-49d1-9ce9-2ed98acd1610", "A Game", true, "d5cb8ee0-9598-49d1-9ce9-2ed98acd1610", "#gd0080d6342b727a3")
	store.want_game("d5cb8ee0-9598-49d1-9ce9-2ed98acd1610")
	store.add_line("game:d5cb8ee0-9598-49d1-9ce9-2ed98acd1610", "bob", "gg", 5)
	store.flush()
	store.set_account("other_test")
	check(store.order.is_empty() and store.wanted_games().is_empty(), "another account starts empty")
	var announced: Array = []
	store.opened.connect(func (key: String) -> void: announced.append(key))
	store.set_account("persist_test")
	check(announced == ["game:d5cb8ee0-9598-49d1-9ce9-2ed98acd1610"], "a restored chat tells a window that is already built")
	check(store.has("game:d5cb8ee0-9598-49d1-9ce9-2ed98acd1610"), "the same account gets its chats back")
	check(store.wanted_games().size() == 1, "the joined set comes back")
	check(store.get_conv("game:d5cb8ee0-9598-49d1-9ce9-2ed98acd1610")["lines"][0]["text"] == "gg", "history comes back")
	var path: String = store.file_for("persist_test")
	store.clear()
	check(not FileAccess.file_exists(path), "signing out removes the saved chat")
	check(store.order.is_empty(), "signing out empties the store")


func _keepalive(irc: Node) -> void:
	check(irc.keepalive_action(10000, 5000, 0, 30000, 15000) == "none", "a recent connection is left alone")
	check(irc.keepalive_action(40000, 5000, 0, 30000, 15000) == "ping", "a quiet connection is pinged after 30 s")
	check(irc.keepalive_action(50000, 5000, 40000, 30000, 15000) == "none", "a ping is given 15 s")
	check(irc.keepalive_action(56000, 5000, 40000, 30000, 15000) == "dead", "no answer in 15 s is a dead link")
	check(irc.keepalive_action(56000, 45000, 40000, 30000, 15000) == "none", "any data after the ping counts as an answer")
	check(irc.backoff_seconds(1) == 1.0, "the first reconnect waits 1 s")


func _joins(irc: Node) -> void:
	var times: Array = []
	for i in irc.JOIN_BURST:
		check(irc.join_allowed(times, 1000, irc.JOIN_BURST, irc.JOIN_WINDOW_MS), "a join under the burst is allowed")
		times.append(1000)
	check(not irc.join_allowed(times, 1500, irc.JOIN_BURST, irc.JOIN_WINDOW_MS), "the burst is the most joins in a window")
	check(irc.join_allowed(times, 1000 + irc.JOIN_WINDOW_MS, irc.JOIN_BURST, irc.JOIN_WINDOW_MS), "joins are allowed again after the window")
	check(irc.JOIN_BURST < 10, "joining stays under the server's 10 joins per 20 s")


func _refusals(irc: Node, store: Node) -> void:
	var gone: Dictionary = irc.send_refusal(irc.parse_line(":irc.blazium.online 401 me ghost :No such nick"))
	check(str(gone.get("target", "")) == "ghost" and str(gone.get("text", "")).contains("not online"), "no such nick is explained")
	check(irc.send_refusal(irc.parse_line(":ghost!u@h 401 me ghost :No such nick")).is_empty(), "a person cannot fake a server refusal")
	check(irc.send_refusal(irc.parse_line(":irc.blazium.online 005 me x :y")).is_empty(), "other numerics are not refusals")
	store.clear()
	store.open("friend:ghost", "ghost", false)
	irc._on_line(":irc.blazium.online 401 me ghost :No such nick")
	var lines: Array = store.get_conv("friend:ghost")["lines"]
	check(lines.size() == 1 and lines[0]["kind"] == "system", "a refusal is written into that chat")
	store.clear()


func _outbox(irc: Node, store: Node) -> void:
	store.clear()
	irc.connected = false
	irc.registered = false
	irc._tls = null
	irc.login_refused = false
	irc._outbox.clear()
	var result: Dictionary = irc.send_message("zed", "hi there")
	check(bool(result["ok"]) and bool(result["queued"]), "offline sends are queued")
	check(store.get_conv("friend:zed")["lines"][0]["state"] == "sending", "a queued line shows as waiting")
	irc._expire_outbox(Time.get_ticks_msec() + irc.OUTBOX_MS + 1)
	check(irc.outbox_size() == 0, "a message that waited a minute is dropped")
	check(store.get_conv("friend:zed")["lines"][0]["state"] == "failed", "the dropped line says so")
	check(irc.state_text() != "", "the connection has a state in words")
	irc._outbox.clear()
	store.clear()

extends Node
## IRC over ircs://irc.blazium.online:6697. SASL PLAIN uses the short-lived token, not the site JWT.
## One connection serves the whole signed-in session: it opens after sign-in, stays up while nobody has a
## chat window open, and closes on sign-out. Windows, pages and tools only subscribe to it.

signal line(channel: String, nick: String, text: String, at: int)
signal status(text: String)
## The connection in words: Connected, Connecting, Reconnecting in 3 s, and so on.
signal state_changed(text: String)
signal invite(from_nick: String, game_uid: String)
signal joined(channel: String)

const LabPolicy := preload("res://scripts/lab_policy.gd")

const IDLE_MS := 90000
const MAX_TABS := 20
const CONNECT_MS := 15000
## A quiet connection is asked it is still there every 30 s. No answer or data within 15 s ends it.
const PING_EVERY_MS := 30000
const PONG_WAIT_MS := 15000
## The server allows 10 channel joins in 20 s. Joining stays under that.
const JOIN_BURST := 8
const JOIN_WINDOW_MS := 20000
const OUTBOX_MAX := 50
const OUTBOX_MS := 60000
const OUTBOX_PACE_MS := 300

var connected: bool = false
var login_refused: bool = false
## True once the server has accepted the nick (numeric 001). Channels can be joined from then on.
var registered: bool = false
var nick: String = ""
var _tls: StreamPeerTLS
var _tcp: StreamPeerTCP
var _host: String = ""
var _started_ms: int = 0
var _raw: PackedByteArray = PackedByteArray()
var _cap_sent: bool = false
var _sasl_sent: bool = false
var _token: String = ""
var _pending_joins: Array[String] = []
var _active_joins: Array[String] = []
var _attempt: int = 0
var _retry_msec: int = 0
var _last_rx_ms: int = 0
var _ping_sent_ms: int = 0
var _join_times: Array = []
var _outbox: Array = []
var _last_out_ms: int = 0
var _state_shown: String = ""
var _tls_options_for_tests: TLSOptions = null


func set_tls_options_for_tests(opts: TLSOptions) -> void:
	_tls_options_for_tests = opts


func _ready() -> void:
	Session.authenticated.connect(begin_session)
	Session.signed_out.connect(sign_out)
	# Chat is on for the whole session, so a launcher that starts already signed in connects too.
	if Session.is_authenticated():
		call_deferred("begin_session")


## Starts the one connection for a signed-in session, in the background.
func begin_session() -> void:
	# A computer with chat turned off never opens the connection or asks the service for a chat token.
	if LabPolicy.chat_disabled():
		return
	login_refused = false
	sync_account()
	connect_session()


## Ensures ChatStore has bound the signed-in account before tabs or wanted games are recorded.
func sync_account() -> void:
	if ChatStore.account() != "" or not Session.is_authenticated():
		return
	var acct := str(Session.profile.get("username", "")).strip_edges()
	if acct == "":
		acct = str(Session.irc_session().get("username", "")).strip_edges()
	if acct != "":
		ChatStore.set_account(acct)


## Opens the connection unless one is open, opening, or already waiting to retry.
func ensure_connected() -> void:
	connect_session()


func is_busy() -> bool:
	return connected or _tls != null or _tcp != null or _retry_msec > 0


func connect_session() -> void:
	if LabPolicy.chat_disabled():
		return
	if login_refused or connected or _tls != null or _tcp != null or _retry_msec > 0:
		return
	var session := Session.irc_session()
	nick = str(session.get("username", ""))
	_token = str(session.get("token", ""))
	if nick != "" and not _token.is_empty():
		ChatStore.set_account(nick)
	var host := str(session.get("host", "irc.blazium.online"))
	var port := int(session.get("port", 6697))
	if nick.is_empty() or _token.is_empty():
		status.emit(str(session.get("error", "Chat is not available")))
		if _attempt > 0:
			_schedule_retry()
		return
	# The socket is opened first. TLS starts on it once the connection is up (see _process).
	_host = host
	_tcp = StreamPeerTCP.new()
	var err: Error = _tcp.connect_to_host(host, port)
	if err != OK:
		_tcp = null
		note_disconnect()
		return
	_started_ms = Time.get_ticks_msec()
	_last_rx_ms = _started_ms
	set_process(true)


func _process(_delta: float) -> void:
	_update_state()
	_expire_outbox(Time.get_ticks_msec())
	if _tcp != null and _tls == null:
		_tcp.poll()
		var tcp_status := _tcp.get_status()
		if tcp_status == StreamPeerTCP.STATUS_CONNECTED:
			_tls = StreamPeerTLS.new()
			var tls_opts := _tls_options_for_tests if _tls_options_for_tests != null else TLSOptions.client()
			if _tls.connect_to_stream(_tcp, _host, tls_opts) != OK:
				note_disconnect()
			return
		if tcp_status == StreamPeerTCP.STATUS_ERROR or tcp_status == StreamPeerTCP.STATUS_NONE or Time.get_ticks_msec() - _started_ms > CONNECT_MS:
			note_disconnect()
		return
	if _tls == null:
		if _retry_msec > 0 and Time.get_ticks_msec() >= _retry_msec:
			_retry_msec = 0
			connect_session()
		return
	_tls.poll()
	var st := _tls.get_status()
	if st == StreamPeerTLS.STATUS_CONNECTED and not _cap_sent:
		_register()
	elif st == StreamPeerTLS.STATUS_ERROR or st == StreamPeerTLS.STATUS_ERROR_HOSTNAME_MISMATCH or st == StreamPeerTLS.STATUS_DISCONNECTED:
		note_disconnect()
		return
	if st != StreamPeerTLS.STATUS_CONNECTED:
		# Still in the TLS handshake: nothing to read yet, and the connection can still time out.
		if Time.get_ticks_msec() - _started_ms > CONNECT_MS:
			note_disconnect()
		return
	if connected:
		var now := Time.get_ticks_msec()
		match keepalive_action(now, _last_rx_ms, _ping_sent_ms, PING_EVERY_MS, PONG_WAIT_MS):
			"ping":
				_ping_sent_ms = now
				_send("PING :launcher")
			"dead":
				note_disconnect()
				return
		_pump_joins(now)
		_pump_outbox(now)
	var available := _tls.get_available_bytes()
	if available <= 0:
		return
	var got: Array = _tls.get_data(available)
	if got.size() < 2 or int(got[0]) != OK or not (got[1] is PackedByteArray):
		note_disconnect()
		return
	_last_rx_ms = Time.get_ticks_msec()
	for row in push_bytes(got[1]):
		_on_line(row)


func _register() -> void:
	_cap_sent = true
	_send("CAP REQ :sasl")
	_send("NICK %s" % nick)
	_send("USER %s 0 * :%s" % [nick, nick])
	_send("AUTHENTICATE PLAIN")


## Asks for a game's chat. The join is remembered for the account, so it returns after a reconnect and
## after a restart, and it is sent at a pace the server allows.
func join_game(game_uid: String) -> void:
	var uid := game_uid.strip_edges().to_lower()
	if LabPolicy.chat_disabled() or game_join_line(uid).is_empty():
		return
	sync_account()
	ChatStore.want_game(uid)
	if not _active_joins.has(uid) and not _pending_joins.has(uid):
		_pending_joins.append(uid)
	ensure_connected()
	_pump_joins(Time.get_ticks_msec())


func part_game(game_uid: String) -> void:
	var uid := game_uid.strip_edges().to_lower()
	ChatStore.unwant_game(uid)
	_pending_joins.erase(uid)
	_active_joins.erase(uid)
	var command := game_part_line(uid)
	if command.is_empty():
		return
	_send(command)


## True while fewer than `burst` joins were sent in the last `window` ms.
func join_allowed(times: Array, now: int, burst: int, window: int) -> bool:
	var recent := 0
	for t in times:
		if now - int(t) < window:
			recent += 1
	return recent < burst


func _pump_joins(now: int) -> void:
	if not (connected and registered) or _pending_joins.is_empty():
		return
	_join_times = _join_times.filter(func (t: Variant) -> bool: return now - int(t) < JOIN_WINDOW_MS)
	while not _pending_joins.is_empty() and join_allowed(_join_times, now, JOIN_BURST, JOIN_WINDOW_MS):
		var uid: String = _pending_joins.pop_front()
		_send("GAMEJOIN %s" % uid)
		_join_times.append(now)
		if not _active_joins.has(uid):
			_active_joins.append(uid)


## Sends a message, or keeps it until the connection is back. The result says which happened.
func send_message(target: String, text: String) -> Dictionary:
	if LabPolicy.chat_disabled():
		return {"ok": false, "queued": false, "error": LabPolicy.CHAT_OFF}
	var command := privmsg_line(target, text)
	if command.is_empty():
		return {"ok": false, "queued": false, "error": "There is nothing to send, or the name is not valid."}
	var clean := command.substr(command.find(" :") + 2)
	var key := _key_for(target, true)
	if key == "":
		if target.begins_with("#"):
			return {"ok": false, "queued": false, "error": "That game chat is not open."}
		return {"ok": false, "queued": false, "error": ChatStore.limit_text(false)}
	var now_unix := int(Time.get_unix_time_from_system())
	if connected and registered and _tls != null:
		if _send(command):
			ChatStore.add_line(key, nick, clean, now_unix, true)
			line.emit(target, nick, clean, now_unix)
			return {"ok": true, "queued": false}
		note_disconnect()
	if login_refused or _outbox.size() >= OUTBOX_MAX:
		return {"ok": false, "queued": false, "error": "Chat is not connected, so the message was not sent."}
	var id := ChatStore.add_line(key, nick, clean, now_unix, true, "chat", "sending")
	_outbox.append({"target": target, "text": clean, "key": key, "id": id, "at_ms": Time.get_ticks_msec(), "command": command})
	ensure_connected()
	status.emit("Chat is reconnecting. Your message will be sent when it is back.")
	return {"ok": true, "queued": true}


func send_privmsg(target: String, text: String) -> bool:
	return bool(send_message(target, text).get("ok", false))


func outbox_size() -> int:
	return _outbox.size()


## Sends kept messages once the connection is up, one every 300 ms.
func _pump_outbox(now: int) -> void:
	if _outbox.is_empty() or not (connected and registered) or now - _last_out_ms < OUTBOX_PACE_MS:
		return
	var item: Dictionary = _outbox.pop_front()
	if not _send(str(item["command"])):
		_outbox.push_front(item)
		note_disconnect()
		return
	_last_out_ms = now
	ChatStore.set_line_state(str(item["key"]), int(item["id"]), "sent")


## A message that waited a minute is given up on, and the conversation says so.
func _expire_outbox(now: int) -> void:
	while not _outbox.is_empty() and now - int(_outbox[0]["at_ms"]) >= OUTBOX_MS:
		var item: Dictionary = _outbox.pop_front()
		var key := str(item["key"])
		ChatStore.set_line_state(key, int(item["id"]), "failed")
		ChatStore.add_line(key, "", "Not sent. Chat was not connected for a minute. Send it again.", int(Time.get_unix_time_from_system()), false, "system")


## `ping` when the connection has been quiet for `every` ms, `dead` when a ping got no answer and no
## other data came within `wait` ms, `none` otherwise. Any data counts as an answer.
func keepalive_action(now: int, last_rx: int, ping_sent: int, every: int, wait: int) -> String:
	if ping_sent > 0 and last_rx < ping_sent:
		return "dead" if now - ping_sent >= wait else "none"
	if last_rx > 0 and now - last_rx >= every:
		return "ping"
	return "none"


## The conversation a target belongs to. A private chat is opened on first use; a game channel is not.
func _key_for(target: String, create: bool) -> String:
	if target.begins_with("#"):
		return ChatStore.key_for_channel(target)
	var key := ChatStore.key_friend(target)
	if ChatStore.has(key):
		return key
	if not create:
		return ""
	var made := ChatStore.open(key, target.strip_edges().to_lower(), false)
	if not bool(made.get("ok", false)):
		status.emit(str(made.get("error", "")))
		return ""
	return key

func send_invite(username: String, game_uid: String) -> bool:
	if not target_ok(username) or not UriRouter.valid_uid(game_uid):
		return false
	return send_privmsg(username, "PLAY:%s" % game_uid)


func _send(text: String) -> bool:
	var line := (text + String.chr(13) + "\n").to_utf8_buffer()
	if _tls == null or text.contains(String.chr(13)) or text.contains("\n") or line.has(0):
		return false
	return _tls.put_data(line) == OK


func _finish_login() -> void:
	if connected:
		return
	connected = true
	_attempt = 0
	_retry_msec = 0
	_ping_sent_ms = 0
	_last_rx_ms = Time.get_ticks_msec()
	_send("CAP END")
	status.emit("Connected as %s" % nick)


## The server accepted the nick. Only now can a game channel be joined.
func _on_registered() -> void:
	registered = true
	# Game chats the account had open come back; they are sent at the pace the server allows.
	for uid in ChatStore.wanted_games():
		if not _active_joins.has(uid) and not _pending_joins.has(uid):
			_pending_joins.append(uid)
	_pump_joins(Time.get_ticks_msec())


## Signing out ends chat too: close the connection and stop the retries until someone signs in.
func sign_out() -> void:
	login_refused = true
	if _tls != null:
		_tls.disconnect_from_stream()
	if _tcp != null:
		_tcp.disconnect_from_host()
	_active_joins.clear()
	_pending_joins.clear()
	_outbox.clear()
	_join_times.clear()
	nick = ""
	_token = ""
	_host = ""
	_attempt = 0
	_ping_sent_ms = 0
	if Session.switching:
		# The account stays on this computer, and so do its saved chats.
		ChatStore.set_account("")
	else:
		ChatStore.clear()
	note_disconnect()
	_update_state()


func note_disconnect() -> void:
	if login_refused:
		connected = false
		registered = false
		_cap_sent = false
		_sasl_sent = false
		_raw = PackedByteArray()
		_tls = null
		_tcp = null
		_retry_msec = 0
		return
	connected = false
	registered = false
	_cap_sent = false
	_sasl_sent = false
	_ping_sent_ms = 0
	_raw = PackedByteArray()
	if _tcp != null:
		_tcp.disconnect_from_host()
	_tls = null
	_tcp = null
	for uid in _active_joins:
		if not _pending_joins.has(uid):
			_pending_joins.append(uid)
	_active_joins.clear()
	_attempt += 1
	_schedule_retry()
	status.emit("Reconnecting to chat")


func _schedule_retry() -> void:
	var seconds := backoff_seconds(_attempt) * (1.0 + randf() * 0.25)
	_retry_msec = Time.get_ticks_msec() + int(seconds * 1000.0)
	set_process(true)


func backoff_seconds(attempt: int) -> float:
	var exp := 1.0
	var steps := attempt - 1
	if steps < 0:
		steps = 0
	for _i in steps:
		exp *= 2.0
		if exp >= 30.0:
			return 30.0
	return exp


## SASL PLAIN is "\0nick\0token" in base64. The NUL bytes cannot live in a GDScript String, so the
## message is built from bytes.
func sasl_plain(user: String, token: String) -> String:
	var bytes := PackedByteArray([0])
	bytes.append_array(user.to_utf8_buffer())
	bytes.append(0)
	bytes.append_array(token.to_utf8_buffer())
	return Marshalls.raw_to_base64(bytes)


func idle_timed_out(last_ms: int, now_ms: int, limit_ms: int) -> bool:
	return last_ms > 0 and limit_ms > 0 and now_ms - last_ms >= limit_ms


func target_ok(target: String) -> bool:
	if target.is_empty() or target.length() > 200:
		return false
	for i in target.length():
		var ch := target.unicode_at(i)
		if ch < 33 or ch == 44 or ch == 58:
			return false
	return true


func game_join_line(game_uid: String) -> String:
	if not UriRouter.valid_uid(game_uid):
		return ""
	return "GAMEJOIN %s" % game_uid


func game_part_line(game_uid: String) -> String:
	if not UriRouter.valid_uid(game_uid):
		return ""
	return "GAMEPART %s" % game_uid


func privmsg_line(target: String, text: String) -> String:
	if not target_ok(target):
		return ""
	var clean := text.replace(String.chr(13), "").replace("\n", " ").strip_edges()
	if clean.is_empty():
		return ""
	return "PRIVMSG %s :%s" % [target, clean]


func push_bytes(chunk: PackedByteArray) -> PackedStringArray:
	var lines := PackedStringArray()
	_raw.append_array(chunk)
	while true:
		var nl := _raw.find(10)
		if nl < 0:
			break
		var row := _raw.slice(0, nl)
		_raw = _raw.slice(nl + 1)
		if row.size() > 0 and row[row.size() - 1] == 13:
			row = row.slice(0, row.size() - 1)
		lines.append(row.get_string_from_utf8())
	if _raw.size() > 65536:
		_raw = PackedByteArray()
	return lines


func parse_line(raw: String) -> Dictionary:
	var text := raw.strip_edges()
	var prefix := ""
	if text.begins_with(":"):
		var sp := text.find(" ")
		if sp < 0:
			return {"prefix": text.substr(1), "command": "", "params": []}
		prefix = text.substr(1, sp - 1)
		text = text.substr(sp + 1).strip_edges()
	var trailing := ""
	var has_trailing := false
	var colon := text.find(" :")
	if colon >= 0:
		trailing = text.substr(colon + 2)
		text = text.substr(0, colon)
		has_trailing = true
	var params: Array = []
	if not text.is_empty():
		params = text.split(" ", false)
	var command := ""
	if params.size() > 0:
		command = str(params[0])
		params = params.slice(1)
	if has_trailing:
		params.append(trailing)
	return {"prefix": prefix, "command": command, "params": params}


func server_numeric(parsed: Dictionary, code: String) -> bool:
	if str(parsed.get("command", "")) != code:
		return false
	var prefix := str(parsed.get("prefix", ""))
	return prefix != "" and not prefix.contains("!") and not prefix.contains("@")


func join_channel_from(raw: String) -> String:
	var parsed := parse_line(raw)
	if str(parsed.get("command", "")) != "JOIN":
		return ""
	var params: Array = parsed.get("params", [])
	if params.is_empty():
		return ""
	var channel := str(params[0]).strip_edges().trim_prefix(":")
	if not channel.begins_with("#"):
		return ""
	return channel


func _on_line(raw: String) -> void:
	var parsed := parse_line(raw)
	var command := str(parsed.get("command", ""))
	var params: Array = parsed.get("params", [])
	if command == "PING":
		var token := str(params[0]) if params.size() > 0 else ""
		token = token.replace(String.chr(13), "").replace("\n", "")
		_send("PONG " + token)
		_last_rx_ms = Time.get_ticks_msec()
		return
	if command == "AUTHENTICATE":
		var arg := str(params[0]) if params.size() > 0 else ""
		if arg == "+" and not _sasl_sent:
			_sasl_sent = true
			_send("AUTHENTICATE %s" % sasl_plain(nick, _token))
		return
	if server_numeric(parsed, "903"):
		_finish_login()
		return
	if server_numeric(parsed, "001"):
		_on_registered()
		return
	if server_numeric(parsed, "904") or server_numeric(parsed, "906"):
		var reason := ""
		if params.size() > 0:
			reason = str(params[params.size() - 1])
		refuse_login(reason)
		return
	var channel := join_channel_from(raw)
	if channel != "":
		# Only our own JOIN names a channel for a tab. Other people joining are not ours to bind.
		var who := str(parsed.get("prefix", ""))
		if who.contains("!"):
			who = who.substr(0, who.find("!"))
		if who.to_lower() == nick.to_lower():
			bind_joined_channel(ChatStore.convs, channel)
			joined.emit(channel)
		return
	var refusal := send_refusal(parsed)
	if not refusal.is_empty():
		_show_refusal(refusal)
		return
	if command != "PRIVMSG" or params.size() < 2 or not raw.begins_with(":"):
		return
	var prefix := str(parsed.get("prefix", ""))
	var bang := prefix.find("!")
	var from_nick := prefix.substr(0, bang) if bang > 0 else prefix
	var target := str(params[0])
	var text := str(params[1])
	var now_unix := int(Time.get_unix_time_from_system())
	if text.begins_with("PLAY:"):
		var known_friend := Session.is_friend(from_nick)
		if not known_friend and Session.may_refresh_friends():
			Session.invalidate_friends()
			known_friend = Session.is_friend(from_nick)
		var uid := accept_play_invite(target, from_nick, text, known_friend)
		if uid != "":
			invite.emit(from_nick, uid)
			var invite_key := _key_for(from_nick, true)
			if invite_key != "":
				var title := Session.game_title(uid)
				ChatStore.add_line(invite_key, from_nick, play_invite_line(from_nick, title), now_unix, false, "invite", "sent", {"uid": uid}, true)
		return
	var where := from_nick if target.to_lower() == nick.to_lower() else target
	line.emit(where, from_nick, text, now_unix)
	var key := _key_for(where, true)
	if key == "":
		return
	var mention := nick != "" and text.to_lower().contains(nick.to_lower())
	ChatStore.add_line(key, from_nick, text, now_unix, false, "chat", "sent", {}, mention or not where.begins_with("#"))


func play_invite_uid(channel: String, text: String, friend: bool) -> String:
	if channel.begins_with("#") or not friend or not text.begins_with("PLAY:"):
		return ""
	var uid := text.substr(5).strip_edges()
	if not UriRouter.valid_uid(uid):
		return ""
	return uid


func accept_play_invite(target: String, from_nick: String, text: String, friend: bool) -> String:
	if from_nick.strip_edges().is_empty():
		return ""
	if nick != "" and target.to_lower() != nick.to_lower():
		return ""
	return play_invite_uid(target, text, friend)


## The server names a game's channel "#g" and the first 16 hex digits of the SHA-256 of its uid.
func game_channel(game_uid: String) -> String:
	return "#g" + game_uid.strip_edges().to_lower().sha256_text().substr(0, 16)


func bind_joined_channel(pages: Dictionary, channel: String) -> String:
	var name := channel.strip_edges()
	if name.begins_with(":"):
		name = name.substr(1)
	if not name.begins_with("#"):
		return ""
	var low := name.to_lower()
	var best_key := ""
	var best_len := 0
	for key in pages.keys():
		var id := str(key)
		if not id.begins_with("game:"):
			continue
		var uid := id.substr(5)
		if uid == "":
			continue
		var uid_low := uid.to_lower()
		if low == game_channel(uid).to_lower() or low == "#game-" + uid_low or low == "#" + uid_low or low.ends_with("-" + uid_low):
			if uid.length() > best_len:
				best_len = uid.length()
				best_key = id
	if best_key == "":
		return ""
	pages[best_key]["channel"] = name
	return best_key


func can_open_tab(open_count: int) -> bool:
	return open_count < MAX_TABS


func refuse_login(reason: String) -> void:
	login_refused = true
	connected = false
	registered = false
	_cap_sent = false
	_sasl_sent = false
	_retry_msec = 0
	_attempt = 0
	if _tls != null:
		_tls.disconnect_from_stream()
		_tls = null
	if _tcp != null:
		_tcp.disconnect_from_host()
		_tcp = null
	var text := "Chat login failed"
	var detail := reason.strip_edges()
	if detail != "" and detail.to_lower() != nick.to_lower():
		text = Locale.say("Chat login failed: {0}", [detail])
	status.emit(text)


func allow_chat_retry() -> void:
	login_refused = false
	_attempt = 0
	_retry_msec = 0
	connect_session()


func play_invite_label(title: String) -> String:
	var name := title.strip_edges()
	if name == "":
		return "a game"
	return name


func play_invite_line(who: String, title: String) -> String:
	var label := play_invite_label(title)
	var gloss: Array = [1] if label == "a game" else []
	return Locale.say("{0} invited you to play {1}", [who, label], gloss)


## What the server said no to, as `{target, text}`, or an empty dictionary for anything else. Only
## numerics from the server itself count; a person cannot fake one in chat.
func send_refusal(parsed: Dictionary) -> Dictionary:
	var prefix := str(parsed.get("prefix", ""))
	if prefix.contains("!") or prefix.is_empty():
		return {}
	var command := str(parsed.get("command", ""))
	var params: Array = parsed.get("params", [])
	if params.size() < 2:
		return {}
	var target := str(params[1])
	var reason := str(params[params.size() - 1]).strip_edges()
	match command:
		"401":
			return {"target": target, "text": Locale.say("{0} is not online, so the message was not delivered.", [target])}
		"403":
			return {"target": target, "text": Locale.say("{0} is not a chat that exists.", [target])}
		"404":
			return {"target": target, "text": Locale.say("The message to {0} was not delivered. {1}", [target, reason])}
		"442":
			return {"target": target, "text": Locale.say("You are not in {0}.", [target])}
		"477", "531":
			return {"target": target, "text": Locale.say("{0} is not taking messages from you. {1}", [target, reason])}
		"482":
			return {"target": target, "text": Locale.say("You are not allowed to do that in {0}.", [target])}
		"411", "412":
			return {"target": target, "text": "There was nothing to send."}
	return {}


func _show_refusal(refusal: Dictionary) -> void:
	var target := str(refusal.get("target", ""))
	var text := str(refusal.get("text", ""))
	var key := _key_for(target, false) if target != "" else ""
	if key != "":
		ChatStore.add_line(key, "", text, int(Time.get_unix_time_from_system()), false, "system")
	status.emit(text)


## The connection in words, for the label next to the Chat button.
func state_text() -> String:
	if not Session.is_authenticated():
		return "Signed out"
	if login_refused:
		return "Chat is off for this sign-in"
	if connected and registered:
		return "Connected"
	if connected or _tls != null or _tcp != null:
		return "Connecting"
	if _retry_msec > 0:
		var left := ceili(maxf(0.0, float(_retry_msec - Time.get_ticks_msec()) / 1000.0))
		return Locale.say("Reconnecting in {0} s", [maxi(1, left)])
	return "Connecting"


func _update_state() -> void:
	var text := state_text()
	if text != _state_shown:
		_state_shown = text
		state_changed.emit(text)
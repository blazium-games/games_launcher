extends Node
## Every chat conversation, kept apart from the Chat window. The connection writes here for every line,
## including game-channel lines and private messages that arrive while no window is open, and the window
## only draws what is stored. History is capped, saved per account and cleared when that account signs out.

signal changed(key: String)
signal line_added(key: String, entry: Dictionary)
signal opened(key: String)
signal closed(key: String)
signal unread_changed(total: int)
## A short sentence for a new private message, mention or invite while the Chat window is not showing it.
signal notice(text: String)

const LabPolicy := preload("res://scripts/lab_policy.gd")

const MAX_LINES := 500
const SAVE_LINES := 100
const MAX_GAME_CHATS := 30
const MAX_DIRECT_CHATS := 30
const SAVE_DELAY_SEC := 2.0
const FILE_VERSION := 1

## key -> conversation. A key is "friend:<name>" or "game:<uid>".
var convs: Dictionary = {}
## Keys in tab order.
var order: Array = []
## The conversation the window is showing right now. Empty while the window is closed or hidden.
var viewing: String = ""

var _account: String = ""
var _wanted_games: Array = []
var _next_id: int = 1
var _unread_total: int = 0
var _save_timer: Timer
var _dirty: bool = false
var _notice_ms: int = 0


func _ready() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = SAVE_DELAY_SEC
	_save_timer.timeout.connect(flush)
	add_child(_save_timer)
	# Only an administrator can purge all accounts' old files. Both modes skip chat reads and writes.
	if LabPolicy.shared_by_admin():
		forget_saved_chats("user://")


## Deletes every saved chat file in a folder. Used on a shared computer, where chat is never saved.
static func forget_saved_chats(dir_path: String) -> int:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return 0
	var removed := 0
	for file_name in dir.get_files():
		if file_name.begins_with("chat_") and file_name.ends_with(".json"):
			if dir.remove(file_name) == OK:
				removed += 1
	return removed


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		flush()


static func key_friend(username: String) -> String:
	return "friend:" + username.strip_edges().to_lower()


static func key_game(game_uid: String) -> String:
	return "game:" + game_uid.strip_edges().to_lower()


static func is_game_key(key: String) -> bool:
	return key.begins_with("game:")


static func trim_lines(lines: Array, cap: int) -> Array:
	if cap <= 0:
		return []
	if lines.size() <= cap:
		return lines
	return lines.slice(lines.size() - cap)


## The file one account's chat is kept in. The name is a hash, so it does not spell the username.
static func file_for(username: String) -> String:
	var name := username.strip_edges().to_lower()
	if name.is_empty():
		return ""
	return "user://chat_%s.json" % name.sha256_text().substr(0, 16)


func account() -> String:
	return _account


func count(game: bool) -> int:
	var total := 0
	for key in order:
		if is_game_key(str(key)) == game:
			total += 1
	return total


func limit_for(game: bool) -> int:
	return MAX_GAME_CHATS if game else MAX_DIRECT_CHATS


func limit_reached(game: bool) -> bool:
	return count(game) >= limit_for(game)


func limit_text(game: bool) -> String:
	if game:
		return Locale.say("You have {0} game chats open. Close one to open another.", [MAX_GAME_CHATS])
	return Locale.say("You have {0} private chats open. Close one to open another.", [MAX_DIRECT_CHATS])


func has(key: String) -> bool:
	return convs.has(key)


## Opens a conversation, or returns the one that is open. Fails only at the limit.
func open(key: String, title: String, game: bool, game_uid: String = "", channel: String = "") -> Dictionary:
	if convs.has(key):
		return {"ok": true, "created": false}
	if limit_reached(game):
		return {"ok": false, "error": limit_text(game)}
	convs[key] = {
		"key": key, "title": title, "game": game, "uid": game_uid, "channel": channel,
		"lines": [], "unread": 0,
	}
	order.append(key)
	_touch()
	opened.emit(key)
	changed.emit(key)
	return {"ok": true, "created": true}


func get_conv(key: String) -> Dictionary:
	var found: Variant = convs.get(key, {})
	return found if found is Dictionary else {}


func key_for_channel(channel: String) -> String:
	var low := channel.strip_edges().to_lower()
	if low == "":
		return ""
	for key in order:
		if str(convs[key].get("channel", "")).to_lower() == low:
			return str(key)
	return ""


func set_channel(key: String, channel: String) -> void:
	if convs.has(key):
		convs[key]["channel"] = channel


func set_title(key: String, title: String) -> void:
	if convs.has(key) and str(convs[key].get("title", "")) != title:
		convs[key]["title"] = title
		changed.emit(key)


## Adds one line. `notify` asks for a short notice when the line is new to someone who is not looking
## at this conversation. Returns the id of the line, or -1 when the conversation is not open.
func add_line(key: String, nick: String, text: String, at: int, mine: bool = false, kind: String = "chat", state: String = "sent", extra: Dictionary = {}, notify: bool = false) -> int:
	if not convs.has(key):
		return -1
	var entry := {"id": _next_id, "at": at, "nick": nick, "text": text, "mine": mine, "kind": kind, "state": state}
	for k in extra.keys():
		entry[k] = extra[k]
	_next_id += 1
	var conv: Dictionary = convs[key]
	var lines: Array = conv["lines"]
	lines.append(entry)
	conv["lines"] = trim_lines(lines, MAX_LINES)
	var counts := not mine and kind != "system" and kind != "state"
	if counts and viewing != key:
		conv["unread"] = int(conv.get("unread", 0)) + 1
		_set_unread(_unread_total + 1)
		if notify:
			_announce(conv, nick, text, kind)
	_touch()
	line_added.emit(key, entry)
	return int(entry["id"])


func set_line_state(key: String, line_id: int, state: String) -> void:
	if not convs.has(key):
		return
	for entry in convs[key]["lines"]:
		if int(entry.get("id", -1)) == line_id:
			entry["state"] = state
			changed.emit(key)
			_touch()
			return


func unread_of(key: String) -> int:
	return int(get_conv(key).get("unread", 0))


func total_unread() -> int:
	return _unread_total


func mark_read(key: String) -> void:
	if not convs.has(key):
		return
	var had := int(convs[key].get("unread", 0))
	if had <= 0:
		return
	convs[key]["unread"] = 0
	_set_unread(maxi(0, _unread_total - had))
	changed.emit(key)


func set_viewing(key: String) -> void:
	viewing = key
	if key != "":
		mark_read(key)


## Closes a conversation. A game chat also leaves the saved set of joined games.
func close(key: String) -> void:
	if not convs.has(key):
		return
	var conv: Dictionary = convs[key]
	_set_unread(maxi(0, _unread_total - int(conv.get("unread", 0))))
	if bool(conv.get("game", false)):
		unwant_game(str(conv.get("uid", "")))
	convs.erase(key)
	order.erase(key)
	if viewing == key:
		viewing = ""
	_touch()
	closed.emit(key)


func wanted_games() -> Array:
	return _wanted_games.duplicate()


func want_game(game_uid: String) -> void:
	var uid := game_uid.strip_edges().to_lower()
	if uid != "" and not _wanted_games.has(uid):
		_wanted_games.append(uid)
		_touch()


func unwant_game(game_uid: String) -> void:
	var uid := game_uid.strip_edges().to_lower()
	if _wanted_games.has(uid):
		_wanted_games.erase(uid)
		_touch()


## Called once the account is known. A different account starts empty; the same account keeps what it has.
func set_account(username: String) -> void:
	var name := username.strip_edges().to_lower()
	if name == _account:
		return
	if _account != "":
		flush()
	_wipe_memory()
	_account = name
	if name != "":
		_load()


## Signing out forgets everything on screen and on disk for this account.
func clear() -> void:
	var path := file_for(_account)
	_wipe_memory()
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_account = ""
	_dirty = false


func flush() -> void:
	if not _dirty or _account == "":
		return
	_dirty = false
	if LabPolicy.shared_computer():
		return
	var path := file_for(_account)
	if path == "":
		return
	var saved := {}
	for key in order:
		var conv: Dictionary = convs[key]
		var rows: Array = []
		for entry in trim_lines(conv["lines"], SAVE_LINES):
			if str(entry.get("state", "sent")) == "sending":
				continue
			rows.append({
				"at": int(entry.get("at", 0)), "nick": str(entry.get("nick", "")), "text": str(entry.get("text", "")),
				"mine": bool(entry.get("mine", false)), "kind": str(entry.get("kind", "chat")),
				"uid": str(entry.get("uid", "")),
			})
		saved[key] = {"title": str(conv.get("title", "")), "game": bool(conv.get("game", false)), "uid": str(conv.get("uid", "")), "channel": str(conv.get("channel", "")), "lines": rows}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({"version": FILE_VERSION, "games": _wanted_games, "order": order, "conversations": saved}))
	file.close()


func _load() -> void:
	var path := file_for(_account)
	if LabPolicy.shared_computer() or path == "" or not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary) or int(parsed.get("version", 0)) != FILE_VERSION:
		return
	var games: Variant = parsed.get("games", [])
	if games is Array:
		for uid in games:
			want_game(str(uid))
	var saved: Variant = parsed.get("conversations", {})
	var keys: Variant = parsed.get("order", [])
	if not (saved is Dictionary) or not (keys is Array):
		return
	for key in keys:
		var name := str(key)
		var row: Variant = saved.get(name, null)
		if not (row is Dictionary) or not (name.begins_with("friend:") or name.begins_with("game:")):
			continue
		var game := bool(row.get("game", false))
		if limit_reached(game):
			continue
		convs[name] = {
			"key": name, "title": str(row.get("title", "")), "game": game, "uid": str(row.get("uid", "")),
			"channel": str(row.get("channel", "")), "lines": [], "unread": 0,
		}
		order.append(name)
		var lines: Array = []
		var rows: Variant = row.get("lines", [])
		if rows is Array:
			for item in rows:
				if item is Dictionary:
					lines.append({
						"id": _next_id, "at": int(item.get("at", 0)), "nick": str(item.get("nick", "")), "text": str(item.get("text", "")),
						"mine": bool(item.get("mine", false)), "kind": str(item.get("kind", "chat")), "state": "sent", "uid": str(item.get("uid", "")),
					})
					_next_id += 1
		convs[name]["lines"] = trim_lines(lines, MAX_LINES)
		# The chat window is built before the account is known, so it learns of restored tabs here.
		opened.emit(name)
	_dirty = false


func _wipe_memory() -> void:
	var keys := order.duplicate()
	convs.clear()
	order.clear()
	_wanted_games.clear()
	viewing = ""
	_set_unread(0)
	for key in keys:
		closed.emit(str(key))


func _set_unread(total: int) -> void:
	if total == _unread_total:
		return
	_unread_total = total
	unread_changed.emit(total)


func _touch() -> void:
	_dirty = true
	if _save_timer != null and _save_timer.is_inside_tree() and _save_timer.is_stopped():
		_save_timer.start()


## One notice at most every two seconds, so a busy channel cannot bury the page.
func _announce(conv: Dictionary, nick: String, text: String, kind: String) -> void:
	var now := Time.get_ticks_msec()
	if now - _notice_ms < 2000 and _notice_ms != 0:
		return
	_notice_ms = now
	var title := str(conv.get("title", nick))
	if kind == "invite":
		notice.emit(Locale.say("{0} invited you to play", [nick]))
	elif bool(conv.get("game", false)):
		notice.emit(Locale.say("{0} mentioned you in {1}", [nick, title]))
	else:
		notice.emit(Locale.say("New message from {0}", [nick]))

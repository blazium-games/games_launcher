extends Window
## One window, one tab per friend or game channel. Sending and invites wait for confirm.

const Brand := preload("res://scripts/brand.gd")

var _tabs: TabContainer
var _pages: Dictionary = {}
var _status: Label
var _retry: Button


func _ready() -> void:
	min_size = Vector2i(480, 420)
	size = Vector2i(640, 520)
	Brand.install(self)
	title = "Chat"
	close_requested.connect(hide)
	var backdrop := ColorRect.new()
	backdrop.color = Brand.BG
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)
	_status = Brand.label("", "Muted")
	root.add_child(_status)
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_tabs)
	if not IrcClient.line.is_connected(_on_line):
		IrcClient.line.connect(_on_line)
	if not IrcClient.joined.is_connected(_on_joined):
		IrcClient.joined.connect(_on_joined)
	if not IrcClient.status.is_connected(_on_status):
		IrcClient.status.connect(_on_status)


## Forget every tab and message. Used when the account signs out.
func reset() -> void:
	if _tabs != null:
		for page in _tabs.get_children():
			_tabs.remove_child(page)
			page.queue_free()
	_pages.clear()
	if _status != null:
		_status.text = ""


func tab_count() -> int:
	return _pages.size()


func _on_status(text: String) -> void:
	if _status != null:
		_status.text = text
	if text.begins_with("Chat login failed"):
		if _retry != null and is_instance_valid(_retry):
			return
		_retry = Brand.button("Retry chat", "PrimaryButton")
		_retry.pressed.connect(func () -> void:
			IrcClient.allow_chat_retry()
			if _retry != null and is_instance_valid(_retry):
				_retry.queue_free()
			_retry = null
		)
		if _status != null and _status.get_parent() != null:
			_status.get_parent().add_child(_retry)
		return
	if _retry != null and is_instance_valid(_retry):
		_retry.queue_free()
		_retry = null


## Chat connects when a chat is opened, not before. Say so while it does.
func _connect() -> void:
	if not IrcClient.connected and _status != null and _status.text == "":
		_status.text = "Connecting to chat"
	IrcClient.connect_session()


func open_friend(username: String) -> void:
	username = username.strip_edges().to_lower()
	if username.is_empty():
		return
	_ensure("friend:" + username, username, false)
	_connect()


func open_game(game_uid: String) -> void:
	if game_uid.is_empty():
		return
	_ensure("game:" + game_uid, game_uid, true)
	_connect()
	IrcClient.join_game(game_uid)


## Local time as hh:mm. The server sends a UTC timestamp.
func _clock(unix_utc: int) -> String:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	return Time.get_time_string_from_unix_time(unix_utc + bias * 60).substr(0, 5)


func _on_joined(channel: String) -> void:
	IrcClient.bind_joined_channel(_pages, channel)


func _ensure(key: String, title: String, game: bool) -> void:
	if _pages.has(key):
		_tabs.current_tab = _pages[key]["index"]
		return
	if not IrcClient.can_open_tab(_pages.size()):
		return
	var page := VBoxContainer.new()
	page.name = Session.display_name(Session.game_title(title), title) if game else title
	var log := RichTextLabel.new()
	log.bbcode_enabled = false
	log.scroll_following = true
	log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(log)
	var row := HBoxContainer.new()
	var input := LineEdit.new()
	input.placeholder_text = "Message"
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.custom_minimum_size = Vector2(0, 40)
	var send := Brand.button("Send", "PrimaryButton")
	send.pressed.connect(func () -> void:
		var text := input.text
		input.text = ""
		if text.strip_edges().is_empty():
			return
		Confirm.ask("send", "Send this message?", text, func () -> void:
			var where := title
			if game:
				where = str(_pages[key].get("channel", ""))
			if where.is_empty():
				return
			IrcClient.send_privmsg(where, text)
		)
	)
	row.add_child(input)
	row.add_child(send)
	if not game:
		var invite := Brand.button("Invite")
		var pick := OptionButton.new()
		pick.custom_minimum_size = Vector2(160, 40)
		for owned in Session.owned_games():
			if owned is Dictionary:
				var uid_text := str(owned.get("game_uid", ""))
				pick.add_item(Session.display_name(Session.game_title(uid_text), uid_text))
				pick.set_item_metadata(pick.item_count - 1, uid_text)
		invite.disabled = pick.item_count == 0
		invite.tooltip_text = "Pick a game from your library to invite them to" if pick.item_count > 0 else "You own no games to invite them to"
		invite.pressed.connect(func () -> void:
			if pick.item_count == 0:
				return
			var uid := str(pick.get_item_metadata(pick.selected))
			if uid.is_empty():
				return
			var game_name := Session.display_name(Session.game_title(uid), uid)
			Confirm.ask("invite", "Invite %s?" % title, "Invite %s to play %s" % [title, game_name], func () -> void:
				_status.text = "Invite sent to %s" % title if IrcClient.send_invite(title, uid) else "The invite was not sent. Check that chat is connected."
			)
		)
		row.add_child(pick)
		row.add_child(invite)
	page.add_child(row)
	_tabs.add_child(page)
	var index := page.get_index()
	_pages[key] = {"index": index, "log": log, "title": title, "game": game}
	_tabs.current_tab = index
	if Session.ui_preview_active():
		var line := Session.preview_chat_line()
		if line != "":
			log.append_text(line)


func _on_line(channel: String, nick: String, text: String, at: int) -> void:
	if text.begins_with("PLAY:"):
		var uid: String = IrcClient.play_invite_uid(channel, text, Session.is_friend(nick))
		if uid == "":
			return
		var friend_key := "friend:" + nick.strip_edges().to_lower()
		if not _pages.has(friend_key):
			open_friend(nick)
		if _pages.has(friend_key):
			var invite_log: RichTextLabel = _pages[friend_key]["log"]
			var invite_when := _clock(at)
			var title := Session.game_title(uid)
			invite_log.append_text("%s %s\n" % [invite_when, IrcClient.play_invite_line(nick, title)])
			var join := Brand.button("Join %s" % IrcClient.play_invite_label(title), "PrimaryButton")
			join.pressed.connect(func () -> void:
				Shell.show_play_card(uid)
			)
			var page: VBoxContainer = invite_log.get_parent()
			if page != null:
				# One Join button per game: a repeated invite replaces the old one and cannot pile them up.
				var old := page.get_node_or_null("Join_" + uid)
				if old != null:
					page.remove_child(old)
					old.queue_free()
				join.name = "Join_" + uid
				page.add_child(join)
				page.move_child(join, invite_log.get_index() + 1)
		return
	var key := ""
	if channel.begins_with("#"):
		for existing in _pages.keys():
			if str(existing).begins_with("game:") and str(_pages[existing].get("channel", "")) == channel:
				key = existing
		if key.is_empty():
			return
	else:
		var who := channel if channel != IrcClient.nick else nick
		key = "friend:" + who.to_lower()
		if not _pages.has(key):
			open_friend(who)
	if _pages.has(key):
		var log: RichTextLabel = _pages[key]["log"]
		var when := _clock(at)
		log.append_text("%s %s: %s\n" % [when, nick, text])

extends Window
## One window, one tab per friend or game channel. It only draws what ChatStore holds: the connection
## and the history live outside this window, so closing it loses nothing and reopening shows everything.
## Sending and invites wait for confirm.

const Brand := preload("res://scripts/brand.gd")

var _tabs: TabContainer
var _pages: Dictionary = {}
var _state: Label
var _status: Label
var _retry: Button
var _empty: Label


func _ready() -> void:
	min_size = Vector2i(480, 420)
	size = Vector2i(640, 520)
	Brand.install(self)
	title = "Chat"
	close_requested.connect(hide)
	visibility_changed.connect(_sync_viewing)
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
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	root.add_child(head)
	_state = Brand.label(IrcClient.state_text(), "Muted")
	head.add_child(_state)
	_status = Brand.label("", "Muted")
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.clip_text = true
	head.add_child(_status)
	_empty = Brand.label("No chats yet. Open one from Friends, or from a game's page.", "Muted")
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_empty)
	_tabs = TabContainer.new()
	_tabs.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_tabs)
	var bar := _tabs.get_tab_bar()
	bar.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	bar.tab_close_display_policy = TabBar.CLOSE_BUTTON_SHOW_ALWAYS
	bar.tab_close_pressed.connect(_on_tab_close)
	_tabs.tab_changed.connect(func (_i: int) -> void: _sync_viewing())
	if not IrcClient.status.is_connected(_on_status):
		IrcClient.status.connect(_on_status)
	if not IrcClient.state_changed.is_connected(_on_state):
		IrcClient.state_changed.connect(_on_state)
	ChatStore.opened.connect(_on_opened)
	ChatStore.closed.connect(_on_closed)
	ChatStore.line_added.connect(_on_line_added)
	ChatStore.changed.connect(_on_changed)
	ChatStore.unread_changed.connect(func (_total: int) -> void: _refresh_titles())
	if not Locale.locale_changed.is_connected(_on_locale):
		Locale.locale_changed.connect(_on_locale)
	for key in ChatStore.order:
		_build(str(key))


## Forget every tab. Used when the account signs out; the store itself is cleared by the connection.
func reset() -> void:
	if _tabs != null:
		for page in _tabs.get_children():
			_tabs.remove_child(page)
			page.queue_free()
	_pages.clear()
	if _empty != null:
		_empty.visible = true
	_on_status("")


func tab_count() -> int:
	return _pages.size()


func _on_state(text: String) -> void:
	if _state != null:
		_state.text = text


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


func open_friend(username: String) -> void:
	username = username.strip_edges().to_lower()
	if username.is_empty():
		return
	IrcClient.sync_account()
	var key := ChatStore.key_friend(username)
	var made := ChatStore.open(key, username, false)
	if not bool(made.get("ok", false)):
		_status.text = str(made.get("error", ""))
		return
	_show(key)
	IrcClient.ensure_connected()


func open_game(game_uid: String) -> void:
	var uid := game_uid.strip_edges().to_lower()
	if uid.is_empty():
		return
	IrcClient.sync_account()
	var key := ChatStore.key_game(uid)
	var made := ChatStore.open(key, _game_title(uid), true, uid, IrcClient.game_channel(uid))
	if not bool(made.get("ok", false)):
		_status.text = str(made.get("error", ""))
		return
	_show(key)
	IrcClient.join_game(uid)


func _game_title(uid: String) -> String:
	return Session.display_name(Session.game_title(uid), uid)


func _show(key: String) -> void:
	if not _pages.has(key):
		_build(key)
	if _pages.has(key):
		_tabs.current_tab = _pages[key]["page"].get_index()
	_sync_viewing()


## Local time as hh:mm. The server sends a UTC timestamp.
func _clock(unix_utc: int) -> String:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	return Time.get_time_string_from_unix_time(unix_utc + bias * 60).substr(0, 5)


func _current_key() -> String:
	if _tabs == null or _tabs.get_tab_count() == 0:
		return ""
	var page := _tabs.get_current_tab_control()
	for key in _pages.keys():
		if _pages[key]["page"] == page:
			return str(key)
	return ""


## The conversation being looked at counts as read; while the window is hidden nothing does.
func _sync_viewing() -> void:
	ChatStore.set_viewing(_current_key() if visible else "")
	_refresh_titles()


func _refresh_titles() -> void:
	if _tabs == null:
		return
	_empty.visible = _pages.is_empty()
	_tabs.visible = not _pages.is_empty()
	for key in _pages.keys():
		var conv := ChatStore.get_conv(str(key))
		if conv.is_empty():
			continue
		var name := str(conv.get("title", key))
		if bool(conv.get("game", false)):
			var fresh := _game_title(str(conv.get("uid", "")))
			if fresh != name:
				ChatStore.set_title(str(key), fresh)
				name = fresh
		var unread := ChatStore.unread_of(str(key))
		var index: int = _pages[key]["page"].get_index()
		_tabs.set_tab_title(index, Locale.render("{0} ({1})", [name, unread]) if unread > 0 else name)


func _on_tab_close(index: int) -> void:
	var page := _tabs.get_child(index)
	for key in _pages.keys():
		if _pages[key]["page"] == page:
			var conv := ChatStore.get_conv(str(key))
			if bool(conv.get("game", false)):
				IrcClient.part_game(str(conv.get("uid", "")))
			ChatStore.close(str(key))
			return


func _on_opened(key: String) -> void:
	if not _pages.has(key):
		_build(key)


func _on_closed(key: String) -> void:
	if not _pages.has(key):
		return
	var page: Control = _pages[key]["page"]
	_pages.erase(key)
	if _tabs != null and page.get_parent() == _tabs:
		_tabs.remove_child(page)
	page.queue_free()
	_sync_viewing()


func _on_locale(_code: String) -> void:
	for key in _pages.keys():
		_render(str(key))
	_refresh_titles()


func _on_changed(key: String) -> void:
	if _pages.has(key):
		_render(key)
	_refresh_titles()


func _on_line_added(key: String, entry: Dictionary) -> void:
	if not _pages.has(key):
		return
	var log: RichTextLabel = _pages[key]["log"]
	log.append_text(_format(entry))
	if str(entry.get("kind", "")) == "invite":
		_sync_join(key)
	_refresh_titles()


func _format(entry: Dictionary) -> String:
	var kind := str(entry.get("kind", "chat"))
	var text := str(entry.get("text", ""))
	if kind == "system" or kind == "invite":
		return "%s %s\n" % [_clock(int(entry.get("at", 0))), Locale.display(text)]
	var suffix := ""
	match str(entry.get("state", "sent")):
		"sending":
			suffix = Locale.text(" (waiting to send)")
		"failed":
			suffix = Locale.text(" (not sent)")
	return "%s %s: %s%s\n" % [_clock(int(entry.get("at", 0))), str(entry.get("nick", "")), text, suffix]


func _render(key: String) -> void:
	var log: RichTextLabel = _pages[key]["log"]
	log.clear()
	for entry in ChatStore.get_conv(key).get("lines", []):
		log.append_text(_format(entry))
	_sync_join(key)


## One Join button per game: a repeated invite replaces the old one and cannot pile them up.
func _sync_join(key: String) -> void:
	var page: VBoxContainer = _pages[key]["page"]
	var log: RichTextLabel = _pages[key]["log"]
	var last_uid := ""
	for entry in ChatStore.get_conv(key).get("lines", []):
		if str(entry.get("kind", "")) == "invite":
			last_uid = str(entry.get("uid", ""))
	for child in page.get_children():
		if str(child.name).begins_with("Join_"):
			page.remove_child(child)
			child.queue_free()
	if last_uid == "":
		return
	var title := Session.game_title(last_uid)
	var invite_label := IrcClient.play_invite_label(title)
	var gloss: Array = [0] if invite_label == "a game" else []
	var join := Brand.button(Locale.say("Join {0}", [invite_label], gloss), "PrimaryButton")
	join.name = "Join_" + last_uid
	join.pressed.connect(func () -> void:
		Shell.show_play_card(last_uid)
	)
	page.add_child(join)
	page.move_child(join, log.get_index() + 1)


func _build(key: String) -> void:
	var conv := ChatStore.get_conv(key)
	if conv.is_empty() or _pages.has(key):
		return
	var game := bool(conv.get("game", false))
	var title := str(conv.get("title", ""))
	var page := VBoxContainer.new()
	page.name = title if title != "" else key
	var log := RichTextLabel.new()
	log.bbcode_enabled = false
	log.scroll_following = true
	log.selection_enabled = true
	log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(log)
	var row := HBoxContainer.new()
	var input := LineEdit.new()
	input.placeholder_text = "Message"
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.custom_minimum_size = Vector2(0, 40)
	var send := Brand.button("Send", "PrimaryButton")
	var submit := func () -> void:
		var text := input.text
		input.text = ""
		if text.strip_edges().is_empty():
			return
		Confirm.ask("send", "Send this message?", text, func () -> void:
			var where := str(ChatStore.get_conv(key).get("channel", "")) if game else title
			if where.is_empty():
				return
			var result: Dictionary = IrcClient.send_message(where, text)
			if not bool(result.get("ok", false)):
				_status.text = str(result.get("error", "The message was not sent."))
		)
	send.pressed.connect(submit)
	input.text_submitted.connect(func (_t: String) -> void: submit.call())
	row.add_child(input)
	row.add_child(send)
	if not game:
		var invite := Brand.button("Invite")
		var pick := OptionButton.new()
		pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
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
			Confirm.ask("invite", Locale.say("Invite {0}?", [title]), Locale.say("Invite {0} to play {1}", [title, game_name]), func () -> void:
				_status.text = Locale.say("Invite sent to {0}", [title]) if IrcClient.send_invite(title, uid) else "The invite was not sent. Check that chat is connected."
			)
		)
		row.add_child(pick)
		row.add_child(invite)
	page.add_child(row)
	_tabs.add_child(page)
	_pages[key] = {"page": page, "log": log, "input": input}
	_render(key)
	if Session.ui_preview_active():
		var line := Session.preview_chat_line()
		if line != "":
			log.append_text(line)
	_refresh_titles()

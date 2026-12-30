extends Window
## Friends list in its own window. Requests are confirmed before they are sent.

const Brand := preload("res://scripts/brand.gd")
const LabPolicy := preload("res://scripts/lab_policy.gd")

var _box: VBoxContainer
var _status: Label
var _username: LineEdit
var _invite_picker: OptionButton
var _invite_send: Button


func _ready() -> void:
	min_size = Vector2i(520, 480)
	size = Vector2i(560, 640)
	Brand.install(self)
	title = "Friends"
	close_requested.connect(hide)
	var backdrop := ColorRect.new()
	backdrop.color = Brand.BG
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	var root := MarginContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("margin_left", 16)
	root.add_theme_constant_override("margin_right", 16)
	root.add_theme_constant_override("margin_top", 16)
	root.add_theme_constant_override("margin_bottom", 16)
	add_child(root)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 10)
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_box)
	_status = Brand.label("", "Muted")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_child(_status)
	var row := HBoxContainer.new()
	_box.add_child(row)
	_username = LineEdit.new()
	_username.placeholder_text = "username"
	_username.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_username.size_flags_stretch_ratio = 1
	_username.custom_minimum_size = Vector2(120, 40)
	row.add_child(_username)
	var add := Brand.button("Add friend", "PrimaryButton")
	add.pressed.connect(func () -> void:
		var username := _username.text.strip_edges().to_lower()
		if username.is_empty():
			return
		Confirm.ask("friend", "Send friend request?", Locale.say("Send a friend request to {0}", [username]), func () -> void:
			var result := Session.send_friend_request(username)
			_status.text = Locale.say("Friend request sent to {0}", [username]) if Session.ok(result) else Session.error_text(result)
			refresh()
		)
	)
	row.add_child(add)
	var reload := Brand.button("Refresh")
	reload.pressed.connect(refresh)
	_box.add_child(reload)


func refresh() -> void:
	var extras: Array = []
	for i in range(3, _box.get_child_count()):
		extras.append(_box.get_child(i))
	for node in extras:
		_box.remove_child(node)
		node.free()
	if not Session.is_authenticated():
		_username.text = ""
		_status.text = "Sign in to see friends"
		return
	_clear_invite_picker()
	var friends := Session.friends()
	var playing := {"playing": Session.playing_from(friends)}
	_status.text = "" if Session.ok(friends) else _err(friends)
	var incoming := _rows(friends, ["requests", "incoming"])
	_section("Requests", incoming.size())
	for row in incoming:
		if row is Dictionary:
			_request(row)
	if incoming.is_empty():
		_empty("No one is asking to be your friend.")
	var outgoing := _rows(friends, ["outgoing"])
	_section("Sent", outgoing.size())
	for row in outgoing:
		if row is Dictionary:
			_outgoing(row)
	if outgoing.is_empty():
		_empty("You have no requests waiting.")
	var mine := _rows(friends, ["friends"])
	_section("Friends", mine.size())
	for row in mine:
		if row is Dictionary:
			_friend(row, playing)
	if mine.is_empty():
		_empty("No friends yet. Type a username above to add one.")
	var now_playing := _rows(playing, ["playing", "friends"])
	_section("Playing now", now_playing.size())
	for row in now_playing:
		if row is Dictionary:
			var who := str(row.get("username", row.get("name", "")))
			var game := str(row.get("game_name", row.get("name", "")))
			if who != "":
				_box.add_child(_wrapped(Locale.say("{0} is playing {1}", [who, game])))
	if now_playing.is_empty():
		_empty("None of your friends are playing right now.")


func _request(row: Dictionary) -> void:
	var username := str(row.get("username", ""))
	var uid := str(row.get("uid", row.get("request_uid", "")))
	var line := HBoxContainer.new()
	var request_name := _trimmed(username, "Body", 60, true)
	request_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(request_name)
	var yes := Brand.button("Accept", "PrimaryButton")
	yes.pressed.connect(func () -> void:
		var result := Session.respond_friend_request(uid, true)
		_status.text = Session.friend_action_status(result, true)
		if Session.ok(result):
			refresh()
	)
	var no := Brand.button("Decline")
	no.pressed.connect(func () -> void:
		var result := Session.respond_friend_request(uid, false)
		_status.text = Session.friend_action_status(result, false)
		if Session.ok(result):
			refresh()
	)
	line.add_child(yes)
	line.add_child(no)
	_box.add_child(line)


func _outgoing(row: Dictionary) -> void:
	var username := str(row.get("username", ""))
	if username.is_empty():
		return
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 10)
	var waiting := _trimmed(Locale.say("Waiting for {0} to answer", [username]), "Body", 60)
	waiting.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(waiting)
	var cancel := Brand.button("Cancel request")
	cancel.pressed.connect(func () -> void:
		Confirm.ask("unfriend", Locale.say("Cancel the request to {0}?", [username]), Locale.say("{0} will no longer see your friend request. You can send a new one later.", [username]), func () -> void:
			var result := Session.remove_friend(username)
			_status.text = Session.friend_removal_status(result, username, true)
			refresh()
		)
	)
	line.add_child(cancel)
	_box.add_child(line)


func _friend(row: Dictionary, _playing: Dictionary) -> void:
	var username := str(row.get("username", row.get("name", "")))
	if username.is_empty():
		return
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 10)
	var name_label := _trimmed(username, "Body", 90, true)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_stretch_ratio = 0.8
	line.add_child(name_label)
	var presence: Variant = row.get("presence", {})
	var state := ""
	var game_name := ""
	if presence is Dictionary:
		state = str(presence.get("state", ""))
		var game: Variant = presence.get("game", {})
		if game is Dictionary:
			game_name = str(game.get("name", ""))
	var where := game_name if game_name != "" else state
	var presence_label := _trimmed(where if where != "" else "offline", "Muted", 50, where != "")
	presence_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(presence_label)
	# Chat and invites both use the chat connection, so a computer with chat turned off shows neither.
	if not LabPolicy.chat_disabled():
		var chat := Brand.button("Chat")
		chat.pressed.connect(func () -> void:
			Shell.open_chat_friend(username)
		)
		line.add_child(chat)
		var invite := Brand.button("Invite")
		invite.pressed.connect(func () -> void:
			_invite(username)
		)
		line.add_child(invite)
	var remove := Brand.button("Remove")
	remove.pressed.connect(func () -> void:
		Confirm.ask("unfriend", Locale.say("Remove {0}?", [username]), Locale.say("{0} will be removed from your friends. You can send a new request later.", [username]), func () -> void:
			var result := Session.remove_friend(username)
			_status.text = Session.friend_removal_status(result, username, false)
			refresh()
		)
	)
	line.add_child(remove)
	_box.add_child(line)


func _invite(username: String) -> void:
	var games := Session.owned_games()
	if games.is_empty():
		_status.text = "You have no games to invite them to"
		return
	_clear_invite_picker()
	var pick := OptionButton.new()
	pick.clip_text = true
	pick.fit_to_longest_item = false
	pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	pick.custom_minimum_size = Vector2(120, 40)
	for row in games:
		if row is Dictionary:
			var title := str(row.get("name", "")).strip_edges()
			if title == "":
				title = Session.display_name("", str(row.get("game_uid", "")))
			pick.add_item(title)
			pick.set_item_metadata(pick.item_count - 1, str(row.get("game_uid", "")))
	var send := Brand.button("Send invite", "PrimaryButton")
	send.pressed.connect(func () -> void:
		var uid := str(pick.get_item_metadata(pick.selected))
		if uid.is_empty():
			return
		var title := Session.game_title(uid)
		Confirm.ask("invite", Locale.say("Invite {0}?", [username]), Locale.say("Invite {0} to play {1}", [username, Session.display_name(title, uid)]), func () -> void:
			_status.text = Locale.say("Invite sent to {0}", [username]) if IrcClient.send_invite(username, uid) else "The invite was not sent. Open Chat first so you are connected."
		)
	)
	_invite_picker = pick
	_invite_send = send
	_box.add_child(pick)
	_box.add_child(send)


func picker_count() -> int:
	var count := 0
	if _box == null:
		return 0
	for child in _box.get_children():
		if child is OptionButton:
			count += 1
	return count


func _clear_invite_picker() -> void:
	if _invite_picker != null and is_instance_valid(_invite_picker):
		if _invite_picker.get_parent() == _box:
			_box.remove_child(_invite_picker)
		_invite_picker.free()
	if _invite_send != null and is_instance_valid(_invite_send):
		if _invite_send.get_parent() == _box:
			_box.remove_child(_invite_send)
		_invite_send.free()
	_invite_picker = null
	_invite_send = null


func _section(title: String, count: int = -1) -> void:
	var shown := title if count < 0 else Locale.say("{0} ({1})", [title, count], [0])
	_box.add_child(_label(shown, "Section"))


func _empty(text: String) -> void:
	_box.add_child(_wrapped(text, "Muted"))


func _label(text: String, variation: String = "Body") -> Label:
	var label := Brand.label(text, variation)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return label


## A label that takes the full row width and wraps, for sentences that can be long.
func _wrapped(text: String, variation: String = "Body") -> Label:
	var label := _label(text, variation)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## A label that gives way to its row: long text is cut with an ellipsis and the full text is its tooltip.
func _trimmed(text: String, variation: String, min_width: float, data := false) -> Label:
	var label := _label(text, variation)
	if data:
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.custom_minimum_size = Vector2(min_width, 0)
	label.tooltip_text = text
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	return label


func _rows(body: Dictionary, keys: Array) -> Array:
	for key in keys:
		if body.get(key) is Array:
			return body[key]
	return []


func _err(result: Dictionary) -> String:
	var err = result.get("error", {})
	if err is Dictionary:
		return str(err.get("message", "Request failed"))
	return str(err) if str(err) != "" else "Request failed"

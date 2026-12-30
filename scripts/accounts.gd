extends CanvasLayer
## The account switcher: the accounts kept on this computer, a way to change between them and to add one.
## The host keeps the sign-ins; this only knows names. Switching and removing go through Session.

const Brand := preload("res://scripts/brand.gd")
const AVATAR := 32

var _dim := ColorRect.new()
var _panel := PanelContainer.new()
var _box := VBoxContainer.new()
var _message := ""


func _ready() -> void:
	layer = 90
	visible = false
	_dim.color = Color(0, 0, 0, 0.62)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.gui_input.connect(func (event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			close()
	)
	add_child(_dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_panel.theme = Brand.theme()
	_panel.theme_type_variation = "Dialog"
	_panel.custom_minimum_size = Vector2(480, 0)
	center.add_child(_panel)
	_box.add_theme_constant_override("separation", 12)
	_panel.add_child(_box)
	Session.signed_out.connect(close)


func open() -> void:
	if not Session.accounts_supported():
		return
	_message = ""
	_draw_list()
	visible = true


func close() -> void:
	visible = false


func _input(event: InputEvent) -> void:
	if visible and not Confirm.is_pending() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()


func _draw_list() -> void:
	for child in _box.get_children():
		_box.remove_child(child)
		child.queue_free()
	_box.add_child(Brand.label("Switch accounts", "Section"))
	_box.add_child(_wrapped("Change accounts without signing in again. Other players cannot see which accounts you use here."))
	_box.add_child(rows(func (text: String) -> void:
		_message = text
		if visible:
			_draw_list()
	))
	if _message != "":
		var note := _wrapped(_message)
		note.name = "AccountsMessage"
		_box.add_child(note)
	var full: bool = Session.accounts().size() >= Session.MAX_ACCOUNTS
	if full:
		_box.add_child(_wrapped(Locale.say("You can keep up to {0} accounts. Remove one to add another.", [Session.MAX_ACCOUNTS])))
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	var add := Brand.button("Add an account", "PrimaryButton")
	add.name = "AddAccount"
	add.disabled = full
	add.pressed.connect(func () -> void:
		var problem: String = Session.add_account()
		if problem == "":
			close()
			Shell.show_login()
		else:
			_message = problem
			_draw_list()
	)
	buttons.add_child(add)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(spacer)
	var done := Brand.button("Close")
	done.pressed.connect(close)
	buttons.add_child(done)
	_box.add_child(buttons)


## One row per account. changed(text) runs after an attempt; text says why it did not work, or is "".
static func rows(changed: Callable) -> VBoxContainer:
	var list := VBoxContainer.new()
	list.name = "AccountRows"
	list.add_theme_constant_override("separation", 8)
	for entry in Session.accounts():
		list.add_child(_row(entry, changed))
	return list


static func _row(entry: Dictionary, changed: Callable) -> Control:
	var uid := str(entry.get("uid", ""))
	var username := Session.text_of(entry.get("username", ""))
	var shown := Session.text_of(entry.get("display_name", ""))
	var title := shown if shown != "" else (username if username != "" else "Account")
	var ended := bool(entry.get("needs_sign_in", false))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.add_child(avatar(title, Session.text_of(entry.get("avatar_url", ""))))
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.add_child(_short(title, "Body", title != "Account"))
	var under := "Signed out" if ended else (username if username != title else "")
	if under != "":
		names.add_child(_short(under, "Muted", under != "Signed out"))
	row.add_child(names)
	if bool(entry.get("active", false)):
		var pill := Brand.status_pill("Active", "ok")
		pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(pill)
		return row
	var go := Brand.button("Sign in" if ended else "Switch")
	go.pressed.connect(func () -> void: changed.call(Session.switch_account(uid)))
	row.add_child(go)
	var remove := Brand.button("Remove", "QuietButton")
	remove.pressed.connect(func () -> void:
		Confirm.ask("account_remove", Locale.say("Remove {0}?", [title]), "This account is signed out on this computer. Installed games stay.", func () -> void:
			changed.call(Session.remove_account(uid))
		)
	)
	row.add_child(remove)
	return row


static func avatar(title: String, url: String) -> Control:
	var picture := Brand.cover(title, AVATAR, false, url)
	picture.custom_minimum_size = Vector2(AVATAR, AVATAR)
	picture.size = Vector2(AVATAR, AVATAR)
	(picture.material as ShaderMaterial).set_shader_parameter("size_px", picture.size)
	for letter in picture.get_children():
		if letter is Label:
			letter.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	picture.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return picture


static func _short(text: String, variation: String, data := false) -> Label:
	var label := Brand.label(text, variation)
	if data:
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.clip_text = true
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


static func _wrapped(text: String) -> Label:
	var label := Brand.label(text, "Muted")
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(320, 0)
	return label

extends Node
## In-app confirm. Purchases, top-ups, redeems, friend requests, sends, and invites wait here.

const Brand := preload("res://scripts/brand.gd")

signal confirmed(id: String)
signal cancelled(id: String)

var _layer: CanvasLayer
var _panel: PanelContainer
var _title: Label
var _body: Label
var _pending_id: String = ""
var _action: Callable = Callable()
var _nonce: int = 0


var _dim: ColorRect
var _yes: Button


func _ready() -> void:
	Session.signed_out.connect(_on_signed_out)
	_layer = CanvasLayer.new()
	_layer.layer = 100
	add_child(_layer)
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0.62)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.visible = false
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_layer.add_child(_dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(center)
	_panel = PanelContainer.new()
	_panel.theme = Brand.theme()
	_panel.theme_type_variation = "Dialog"
	_panel.visible = false
	_panel.custom_minimum_size = Vector2(420, 0)
	center.add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	_panel.add_child(box)
	_title = Brand.label("", "Section")
	_body = Brand.label("", "Body")
	_body.custom_minimum_size = Vector2(360, 0)
	box.add_child(_title)
	box.add_child(_body)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	var no := Brand.button("Cancel")
	no.pressed.connect(_cancel)
	_yes = Brand.button("Confirm", "PrimaryButton")
	_yes.pressed.connect(_accept)
	row.add_child(no)
	row.add_child(_yes)
	box.add_child(row)


func ask(id: String, title: String, body: String, action: Callable) -> Dictionary:
	if _panel.visible and _pending_id != "":
		return {"ok": false, "error": "Confirm or cancel the pending action first", "confirm_id": _pending_id}
	_nonce += 1
	_pending_id = id
	_action = action
	_title.text = title
	_body.text = body
	_body.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED if id == "send" or id == "redeem" else Node.AUTO_TRANSLATE_MODE_INHERIT
	if _yes != null:
		_yes.theme_type_variation = "DangerButton" if id == "uninstall" else "PrimaryButton"
	_panel.visible = true
	if _dim != null:
		_dim.visible = true
	return {"ok": false, "needs_confirm": true, "confirm_id": id, "nonce": _nonce}


func pending_body() -> String:
	return _body.text if _body != null else ""


func is_pending() -> bool:
	return _panel != null and _panel.visible and _pending_id != ""


func _on_signed_out() -> void:
	_title.text = ""
	_body.text = ""
	if is_pending():
		_cancel()


func _accept() -> void:
	var action := _action
	var id := _pending_id
	_panel.visible = false
	if _dim != null:
		_dim.visible = false
	_action = Callable()
	_pending_id = ""
	confirmed.emit(id)
	if action.is_valid():
		action.call()


func _cancel() -> void:
	var id := _pending_id
	_panel.visible = false
	if _dim != null:
		_dim.visible = false
	_action = Callable()
	_pending_id = ""
	cancelled.emit(id)

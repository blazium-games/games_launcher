## Visual tokens for the launcher.
## Source: blazium-games/games_nginx master @ 6b6a5e79 (app/app.css, app/css/public.css,
## app/css/layout.module.css). Accent #AF40DF, highlight text #C77DFF, surfaces
## #09090B / #111114 / #16161A, text #F4F4F5, muted #A1A1AA, Inter, pill buttons.
## Logo files are the site SVGs in assets/brand. No motion, so reduced-motion is the default.

const BG := Color("09090b")
const RAISED := Color("111114")
const FIELD := Color("16161a")
const FIELD_HOVER := Color("1c1c22")
const TEXT := Color("f4f4f5")
const MUTED := Color("a1a1aa")
const DIM := Color("85858f")
const ACCENT := Color("af40df")
const ACCENT_HI := Color("c77dff")
const ACCENT_HOVER := Color("9d33cc")
const ACCENT_PRESSED := Color("8a2bb5")
const DANGER := Color("9d2a2a")
const DANGER_HOVER := Color("b33a3a")
const DANGER_PRESSED := Color("7f2222")
const LINE := Color(1, 1, 1, 0.08)
const LINE_STRONG := Color(1, 1, 1, 0.14)
const WHITE := Color("ffffff")
const WASH := Color(0.6862745, 0.2509804, 0.8745098, 0.14)

const MARK := "res://assets/brand/blazium-mark-purple-transparent.svg"
const ICON := "res://assets/brand/blazium-app-icon-512.svg"
const FONT_REGULAR := "res://assets/fonts/Inter-Regular.ttf"
const FONT_SEMIBOLD := "res://assets/fonts/Inter-SemiBold.ttf"
const FONT_LATIN := "res://localizations/fonts/NotoSans-latin.ttf"
const FONT_JA := "res://localizations/fonts/NotoSans-ja.ttf"
const FONT_ZH_CN := "res://localizations/fonts/NotoSans-zh_CN.ttf"
const FONT_ZH_TW := "res://localizations/fonts/NotoSans-zh_TW.ttf"
const FONT_KO := "res://localizations/fonts/NotoSans-ko.ttf"

static var _theme: Theme
static var _regular: Font
static var _semibold: Font
static var _icon_set := false
static var _glow: Texture2D
static var _cover_shader: Shader
static var _image_shader: Shader


static func theme() -> Theme:
	if _theme == null:
		_theme = _build()
	return _theme


static func install(node: Node) -> void:
	var built := theme()
	if node is Control:
		(node as Control).theme = built
	var window := node.get_window()
	if window != null:
		window.theme = built
		# Only the main window carries the product name. Friends and Chat keep their own titles.
		if node.is_inside_tree() and window == node.get_tree().root:
			window.title = "Blazium Games"
	RenderingServer.set_default_clear_color(BG)
	_apply_icon()


static func wordmark() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mark := TextureRect.new()
	mark.texture = _svg(MARK, 28)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2(22, 28)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name := Label.new()
	name.text = "Blazium Games"
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.theme_type_variation = "Wordmark"
	name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(mark)
	row.add_child(name)
	return row


static func button(text: String, variation: String = "Button", data := false) -> Button:
	var control := Button.new()
	control.text = text
	if data:
		control.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	control.theme_type_variation = variation
	control.focus_mode = Control.FOCUS_ALL
	control.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	control.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if variation == "CardButton":
		control.alignment = HORIZONTAL_ALIGNMENT_LEFT
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		control.custom_minimum_size = Vector2(260, 72)
	else:
		control.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var width := maxi(96, text.length() * 8 + 28)
		control.custom_minimum_size = Vector2(width, 40)
	return control


static func panel() -> PanelContainer:
	var control := PanelContainer.new()
	control.theme_type_variation = "Card"
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return control


static func hover_card() -> PanelContainer:
	var control := panel()
	var normal := _flat(FIELD, 16, LINE, 0, 0)
	var hover := _flat(FIELD_HOVER, 16, Color(0.6862745, 0.2509804, 0.8745098, 0.7), 0, 0)
	hover.shadow_color = Color(0.6862745, 0.2509804, 0.8745098, 0.28)
	hover.shadow_size = 18
	hover.shadow_offset = Vector2(0, 8)
	control.add_theme_stylebox_override("panel", normal)
	control.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	control.focus_mode = Control.FOCUS_ALL
	control.mouse_entered.connect(func () -> void:
		control.add_theme_stylebox_override("panel", hover)
	)
	control.mouse_exited.connect(func () -> void:
		control.add_theme_stylebox_override("panel", normal)
	)
	control.focus_entered.connect(func () -> void:
		control.add_theme_stylebox_override("panel", hover)
	)
	control.focus_exited.connect(func () -> void:
		if not control.is_hovered():
			control.add_theme_stylebox_override("panel", normal)
	)
	return control


## A game cover: a branded gradient with the title letter, replaced by the real picture once it loads.
## A picture that is missing or fails to load leaves the gradient, so a card never looks broken.
static func cover(title: String, height: int, square_bottom: bool = false, image_url: String = "") -> Control:
	var root := ColorRect.new()
	root.color = Color(1, 1, 1, 1)
	root.custom_minimum_size = Vector2(0, height)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shift := absi(title.hash()) % 16
	var hue := 0.74 + float(shift) / 200.0
	var mat := ShaderMaterial.new()
	mat.shader = _shader()
	mat.set_shader_parameter("bright", Color.from_hsv(hue, 0.62, 0.55))
	mat.set_shader_parameter("dark", Color.from_hsv(hue, 0.45, 0.10))
	mat.set_shader_parameter("glow_tint", Color.from_hsv(hue, 0.35, 0.82))
	mat.set_shader_parameter("radius_px", 16.0)
	mat.set_shader_parameter("square_bottom", 1.0 if square_bottom else 0.0)
	mat.set_shader_parameter("size_px", Vector2(480, height))
	root.material = mat
	root.resized.connect(func () -> void:
		if root.size.x > 1.0 and root.size.y > 1.0:
			mat.set_shader_parameter("size_px", root.size)
	)
	var letter := Label.new()
	letter.text = _initial(title)
	letter.set_anchors_preset(Control.PRESET_CENTER)
	letter.offset_left = -40
	letter.offset_top = -36
	letter.offset_right = 40
	letter.offset_bottom = 28
	letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	letter.add_theme_font_override("font", _semibold if _semibold != null else _regular)
	letter.add_theme_font_size_override("font_size", mini(64, int(height * 0.42)))
	letter.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	letter.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	letter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(letter)
	root.set_meta("square_bottom", square_bottom)
	if image_url != "":
		apply_cover_image(root, image_url)
	return root


## Asks for the picture and, when it arrives and the cover is still on screen, paints it over the gradient.
static func apply_cover_image(root: Control, image_url: String) -> void:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree) or image_url.strip_edges() == "":
		return
	var images: Node = (loop as SceneTree).root.get_node_or_null("Images")
	if images == null:
		return
	var target: WeakRef = weakref(root)
	images.fetch(image_url, func (texture: Texture2D) -> void:
		var cover_node := target.get_ref() as Control
		if texture == null or cover_node == null or cover_node.get_node_or_null("CoverImage") != null:
			return
		show_cover_image(cover_node, texture)
	)


static func show_cover_image(root: Control, texture: Texture2D) -> void:
	var shown := TextureRect.new()
	shown.name = "CoverImage"
	shown.texture = texture
	shown.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shown.stretch_mode = TextureRect.STRETCH_SCALE
	shown.set_anchors_preset(Control.PRESET_FULL_RECT)
	shown.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = _image_cover_shader()
	mat.set_shader_parameter("radius_px", 16.0)
	mat.set_shader_parameter("square_bottom", 1.0 if bool(root.get_meta("square_bottom", false)) else 0.0)
	mat.set_shader_parameter("tex_px", Vector2(texture.get_width(), texture.get_height()))
	mat.set_shader_parameter("size_px", Vector2(maxf(root.size.x, 1.0), maxf(root.size.y, 1.0)))
	shown.material = mat
	shown.resized.connect(func () -> void:
		if shown.size.x > 1.0 and shown.size.y > 1.0:
			mat.set_shader_parameter("size_px", shown.size)
	)
	root.add_child(shown)
	for child in root.get_children():
		if child is Label:
			(child as Label).visible = false


static func _image_cover_shader() -> Shader:
	if _image_shader == null:
		_image_shader = load("res://assets/brand/image_cover.gdshader")
	return _image_shader


static func _shader() -> Shader:
	if _cover_shader == null:
		_cover_shader = load("res://assets/brand/cover.gdshader")
	return _cover_shader


static func status_pill(text: String, tone: String, data := false) -> PanelContainer:
	var pill := PanelContainer.new()
	pill.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var bg := Color(1, 1, 1, 0.06)
	var fg := MUTED
	if tone == "accent":
		bg = Color(0.6862745, 0.2509804, 0.8745098, 0.18)
		fg = ACCENT_HI
	elif tone == "ok":
		bg = Color(0.35, 0.72, 0.48, 0.16)
		fg = Color("b7ebc8")
	var box := _flat(bg, 999, Color(0, 0, 0, 0), 10, 3)
	pill.add_theme_stylebox_override("panel", box)
	var label := Label.new()
	label.text = text
	if data:
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", fg)
	if _semibold != null:
		label.add_theme_font_override("font", _semibold)
	pill.add_child(label)
	return pill


static func glow_texture() -> Texture2D:
	if _glow != null:
		return _glow
	var size := 512
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var mid := float(size) * 0.5
	for y in size:
		for x in size:
			var dist := Vector2(float(x) + 0.5, float(y) + 0.5).distance_to(Vector2(mid, mid)) / mid
			var alpha := clampf(1.0 - dist, 0.0, 1.0)
			alpha = alpha * alpha
			image.set_pixel(x, y, Color(0.6862745, 0.2509804, 0.8745098, alpha * 0.62))
	_glow = ImageTexture.create_from_image(image)
	return _glow


static func label(text: String, variation: String = "Body") -> Label:
	var control := Label.new()
	control.text = text
	control.theme_type_variation = variation
	# A wrap width has to exist before the minimum height is measured, or a
	# 0-wide label becomes one glyph per line and thousands of pixels tall.
	control.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return control


## A title, username, tag, or other value that must not be looked up in the catalog.
static func literal(text: String, variation: String = "Body") -> Label:
	var control := label(text, variation)
	control.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return control


static func _build() -> Theme:
	_regular = _with_fallbacks(FONT_REGULAR)
	_semibold = _with_fallbacks(FONT_SEMIBOLD)
	var built := Theme.new()
	built.default_font = _regular
	built.default_font_size = 15
	_label(built, "Label", _regular, 15, TEXT)
	_label(built, "PageTitle", _semibold, 28, TEXT)
	_label(built, "Section", _semibold, 18, TEXT)
	_label(built, "Wordmark", _semibold, 18, TEXT)
	_label(built, "Body", _regular, 15, TEXT)
	_label(built, "Muted", _regular, 14, MUTED)
	built.set_constant("line_spacing", "PageTitle", 2)
	built.set_constant("line_spacing", "Body", 2)
	_buttons(built)
	_fields(built)
	_surfaces(built)
	built.set_constant("separation", "VBoxContainer", 12)
	built.set_constant("separation", "HBoxContainer", 8)
	built.set_constant("h_separation", "HFlowContainer", 12)
	built.set_constant("v_separation", "HFlowContainer", 12)
	built.set_color("default_color", "RichTextLabel", TEXT)
	built.set_font("normal_font", "RichTextLabel", _regular)
	built.set_font_size("normal_font_size", "RichTextLabel", 15)
	return built


static func _label(built: Theme, kind: String, font: Font, size: int, color: Color) -> void:
	if kind != "Label":
		built.set_type_variation(kind, "Label")
	built.set_font("font", kind, font)
	built.set_font_size("font_size", kind, size)
	built.set_color("font_color", kind, color)


static func _buttons(built: Theme) -> void:
	_button_kind(built, "Button", Color(0, 0, 0, 0), WASH, Color(0.6862745, 0.2509804, 0.8745098, 0.22), LINE_STRONG, TEXT, MUTED)
	_button_kind(built, "PrimaryButton", ACCENT, ACCENT_HOVER, ACCENT_PRESSED, Color(0, 0, 0, 0), WHITE, Color(1, 1, 1, 0.72))
	_button_kind(built, "DangerButton", DANGER, DANGER_HOVER, DANGER_PRESSED, Color(0, 0, 0, 0), WHITE, Color(1, 1, 1, 0.72))
	_button_kind(built, "QuietButton", Color(0, 0, 0, 0), Color(1, 1, 1, 0.06), Color(1, 1, 1, 0.1), Color(0, 0, 0, 0), MUTED, MUTED)
	var nav := _flat(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0), 12, 8)
	var nav_hover := _flat(Color(1, 1, 1, 0.04), 8, Color(0, 0, 0, 0), 12, 8)
	var nav_on := _flat(Color(0, 0, 0, 0), 0, ACCENT_HI, 12, 8)
	nav_on.border_width_left = 0
	nav_on.border_width_right = 0
	nav_on.border_width_top = 0
	nav_on.border_width_bottom = 3
	built.set_type_variation("NavLink", "Button")
	built.set_type_variation("NavCurrent", "Button")
	for kind in ["NavLink", "NavCurrent"]:
		built.set_font("font", kind, _semibold)
		built.set_font_size("font_size", kind, 14)
		built.set_color("font_hover_color", kind, TEXT)
		built.set_color("font_pressed_color", kind, TEXT)
		built.set_color("font_focus_color", kind, TEXT)
		built.set_color("font_disabled_color", kind, MUTED)
		built.set_stylebox("hover", kind, nav_hover)
		built.set_stylebox("focus", kind, _focus_copy(nav))
	built.set_color("font_color", "NavLink", MUTED)
	built.set_stylebox("normal", "NavLink", nav)
	built.set_stylebox("pressed", "NavLink", nav_hover)
	built.set_stylebox("disabled", "NavLink", nav)
	built.set_color("font_color", "NavCurrent", TEXT)
	built.set_stylebox("normal", "NavCurrent", nav_on)
	built.set_stylebox("pressed", "NavCurrent", nav_on)
	built.set_stylebox("disabled", "NavCurrent", nav_on)
	var card := _flat(FIELD, 16, LINE, 16, 16)
	var card_hover := _flat(FIELD_HOVER, 16, Color(1, 1, 1, 0.16), 16, 16)
	built.set_type_variation("CardButton", "Button")
	built.set_font("font", "CardButton", _semibold)
	built.set_font_size("font_size", "CardButton", 16)
	built.set_color("font_color", "CardButton", TEXT)
	built.set_color("font_hover_color", "CardButton", TEXT)
	built.set_color("font_pressed_color", "CardButton", TEXT)
	built.set_color("font_focus_color", "CardButton", TEXT)
	built.set_color("font_disabled_color", "CardButton", MUTED)
	built.set_stylebox("normal", "CardButton", card)
	built.set_stylebox("hover", "CardButton", card_hover)
	built.set_stylebox("pressed", "CardButton", card_hover)
	built.set_stylebox("disabled", "CardButton", card)
	built.set_stylebox("focus", "CardButton", _focus_copy(card))
	for kind in ["Button", "PrimaryButton", "DangerButton", "NavLink", "NavCurrent", "CardButton"]:
		built.set_constant("outline_size", kind, 0)


static func _button_kind(built: Theme, kind: String, bg: Color, hover: Color, pressed: Color, border: Color, font: Color, disabled: Color) -> void:
	if kind != "Button":
		built.set_type_variation(kind, "Button")
	built.set_font("font", kind, _semibold)
	built.set_font_size("font_size", kind, 14)
	built.set_color("font_color", kind, font)
	built.set_color("font_hover_color", kind, font)
	built.set_color("font_pressed_color", kind, font)
	built.set_color("font_focus_color", kind, font)
	built.set_color("font_disabled_color", kind, disabled)
	var normal := _flat(bg, 24, border, 16, 8)
	var over := _flat(hover, 24, border, 16, 8)
	var down := _flat(pressed, 24, border, 16, 8)
	var off := normal.duplicate()
	off.bg_color.a = minf(off.bg_color.a, 0.45) if off.bg_color.a > 0.0 else 0.0
	built.set_stylebox("normal", kind, normal)
	built.set_stylebox("hover", kind, over)
	built.set_stylebox("pressed", kind, down)
	built.set_stylebox("disabled", kind, off)
	built.set_stylebox("focus", kind, _focus_copy(normal))


static func _fields(built: Theme) -> void:
	var field := _flat(BG, 8, LINE_STRONG, 12, 10)
	var focus := _flat(BG, 8, ACCENT, 12, 10)
	focus.shadow_color = WASH
	focus.shadow_size = 3
	for kind in ["LineEdit", "TextEdit"]:
		built.set_font("font", kind, _regular)
		built.set_font_size("font_size", kind, 15)
		built.set_color("font_color", kind, TEXT)
		built.set_color("font_placeholder_color", kind, MUTED)
		built.set_color("caret_color", kind, ACCENT_HI)
		built.set_color("font_selected_color", kind, WHITE)
		built.set_color("selection_color", kind, Color(0.6862745, 0.2509804, 0.8745098, 0.45))
		built.set_stylebox("normal", kind, field)
		built.set_stylebox("focus", kind, focus)
		built.set_stylebox("read_only", kind, field)
	built.set_stylebox("normal", "SpinBox", field)
	built.set_stylebox("focus", "SpinBox", focus)
	built.set_color("font_color", "SpinBox", TEXT)
	built.set_font("font", "SpinBox", _regular)
	built.set_color("font_color", "CheckBox", TEXT)
	built.set_color("font_hover_color", "CheckBox", TEXT)
	built.set_color("font_pressed_color", "CheckBox", TEXT)
	built.set_color("font_focus_color", "CheckBox", TEXT)
	built.set_font("font", "CheckBox", _regular)
	built.set_font_size("font_size", "CheckBox", 15)
	for on: bool in [true, false]:
		var icon := "checked" if on else "unchecked"
		built.set_icon(icon, "CheckButton", _switch(on))
		built.set_icon(icon + "_mirrored", "CheckButton", _switch(on, true))
		built.set_color("button_%s_color" % icon, "CheckButton", WHITE) # no tint over the picture
		built.set_icon(icon, "CheckBox", _check(on))
		built.set_icon(icon + "_disabled", "CheckBox", _check(on, true))
		built.set_color("checkbox_%s_color" % icon, "CheckBox", WHITE)
	var option := _flat(BG, 8, LINE_STRONG, 12, 8)
	built.set_stylebox("normal", "OptionButton", option)
	built.set_stylebox("hover", "OptionButton", _flat(FIELD, 8, LINE_STRONG, 12, 8))
	built.set_stylebox("pressed", "OptionButton", option)
	built.set_stylebox("focus", "OptionButton", focus)
	built.set_color("font_color", "OptionButton", TEXT)
	built.set_color("font_hover_color", "OptionButton", TEXT)
	built.set_font("font", "OptionButton", _regular)
	var menu := _flat(FIELD, 8, LINE_STRONG, 8, 6)
	built.set_stylebox("panel", "PopupMenu", menu)
	built.set_stylebox("hover", "PopupMenu", _flat(WASH, 6, Color(0, 0, 0, 0), 8, 4))
	built.set_color("font_color", "PopupMenu", TEXT)
	built.set_color("font_hover_color", "PopupMenu", TEXT)
	built.set_color("font_accelerator_color", "PopupMenu", MUTED)
	built.set_font("font", "PopupMenu", _regular)
	var tab := _flat(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0), 12, 8)
	var tab_on := _flat(Color(0, 0, 0, 0), 0, ACCENT_HI, 12, 8)
	tab_on.border_width_left = 0
	tab_on.border_width_right = 0
	tab_on.border_width_top = 0
	tab_on.border_width_bottom = 3
	built.set_stylebox("tab_unselected", "TabContainer", tab)
	built.set_stylebox("tab_hovered", "TabContainer", tab)
	built.set_stylebox("tab_selected", "TabContainer", tab_on)
	built.set_stylebox("tab_focus", "TabContainer", _focus_copy(tab))
	built.set_stylebox("panel", "TabContainer", _flat(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0), 0, 0))
	built.set_color("font_selected_color", "TabContainer", TEXT)
	built.set_color("font_unselected_color", "TabContainer", MUTED)
	built.set_color("font_hovered_color", "TabContainer", TEXT)
	built.set_font("font", "TabContainer", _semibold)
	var border := _flat(BG, 10, LINE, 0, 0)
	built.set_stylebox("embedded_border", "Window", border)
	built.set_stylebox("embedded_unfocused_border", "Window", border)
	built.set_color("title_color", "Window", TEXT)
	built.set_font("title_font", "Window", _semibold)
	built.set_font_size("title_font_size", "Window", 13)
	built.set_constant("title_height", "Window", 32)


static func _surfaces(built: Theme) -> void:
	var card := _flat(FIELD, 16, LINE, 16, 16)
	built.set_type_variation("Card", "PanelContainer")
	built.set_stylebox("panel", "Card", card)
	var dialog := _flat(RAISED, 16, LINE_STRONG, 20, 20)
	dialog.shadow_color = Color(0, 0, 0, 0.45)
	dialog.shadow_size = 18
	dialog.shadow_offset = Vector2(0, 8)
	built.set_type_variation("Dialog", "PanelContainer")
	built.set_stylebox("panel", "Dialog", dialog)
	var notice := _flat(RAISED, 8, ACCENT, 14, 10)
	notice.corner_radius_top_left = 2
	notice.corner_radius_bottom_left = 2
	notice.border_width_top = 0
	notice.border_width_right = 0
	notice.border_width_bottom = 0
	notice.border_width_left = 3
	built.set_type_variation("Notice", "PanelContainer")
	built.set_stylebox("panel", "Notice", notice)
	built.set_stylebox("panel", "Panel", _flat(FIELD, 16, LINE, 16, 16))
	built.set_stylebox("panel", "PanelContainer", card)


static func _flat(bg: Color, radius: int, border: Color, pad_x: int, pad_y: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(radius)
	box.border_color = border
	box.set_border_width_all(1 if border.a > 0.0 else 0)
	box.content_margin_left = pad_x
	box.content_margin_right = pad_x
	box.content_margin_top = pad_y
	box.content_margin_bottom = pad_y
	box.anti_aliasing = true
	return box


static func _focus_copy(base: StyleBoxFlat) -> StyleBoxFlat:
	var box := base.duplicate() as StyleBoxFlat
	box.border_color = ACCENT
	box.set_border_width_all(2)
	box.expand_margin_left = 1
	box.expand_margin_right = 1
	box.expand_margin_top = 1
	box.expand_margin_bottom = 1
	return box


static func _initial(title: String) -> String:
	var trimmed := title.strip_edges()
	if trimmed.is_empty():
		return ""
	return trimmed.substr(0, 1).to_upper()


static func _with_fallbacks(path: String) -> FontFile:
	var font := _font(path)
	var chain: Array[Font] = []
	chain.append(_font(FONT_LATIN))
	chain.append(_font(FONT_JA))
	chain.append(_font(FONT_ZH_CN))
	chain.append(_font(FONT_ZH_TW))
	chain.append(_font(FONT_KO))
	font.fallbacks = chain
	return font


static func _font(path: String) -> FontFile:
	var font := FontFile.new()
	font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	font.hinting = TextServer.HINTING_LIGHT
	font.data = FileAccess.get_file_as_bytes(path)
	return font


## The engine's own switch has no visible frame on a dark row when it is off.
static func _switch(on: bool, mirrored := false) -> Texture2D:
	var fill := "#" + ACCENT.to_html(false) if on else "none"
	var frame := "#" + (ACCENT_HI if on else MUTED).to_html(false)
	var knob := "#" + (WHITE if on else MUTED).to_html(false)
	var image := Image.new()
	image.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="44" height="24"><rect x="1" y="1" width="42" height="22" rx="11" fill="%s" stroke="%s" stroke-width="2"/><circle cx="%d" cy="12" r="7" fill="%s"/></svg>' % [fill, frame, 32 if on != mirrored else 12, knob])
	return ImageTexture.create_from_image(image)


## The box of Blazium 4.8 is almost black. Every frame and tick here has a contrast of 3:1 or more on our cards.
static func _check(on: bool, disabled := false) -> Texture2D:
	var fill := "#" + (DIM if disabled else ACCENT).to_html(false) if on else "none"
	var frame := "#" + (DIM if disabled else ACCENT_HI if on else MUTED).to_html(false)
	var tick := '<path d="M5 9.5l3 3 5.5-6.5" fill="none" stroke="#%s" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>' % (BG if disabled else WHITE).to_html(false) if on else ""
	var image := Image.new()
	image.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18"><rect x="1" y="1" width="16" height="16" rx="4" fill="%s" stroke="%s" stroke-width="2"/>%s</svg>' % [fill, frame, tick])
	return ImageTexture.create_from_image(image)


static func _svg(path: String, height: int) -> Texture2D:
	var bytes := FileAccess.get_file_as_bytes(path)
	var image := Image.new()
	var scale := 1.0
	if height > 0 and bytes.size() > 0:
		var text := bytes.get_string_from_utf8()
		var marker := "height=\""
		var at := text.find(marker)
		if at >= 0:
			var end := text.find("\"", at + marker.length())
			var raw := text.substr(at + marker.length(), end - at - marker.length())
			var svg_h := float(raw)
			if svg_h > 0.0:
				scale = float(height) / svg_h
	image.load_svg_from_buffer(bytes, scale)
	return ImageTexture.create_from_image(image)


static func _apply_icon() -> void:
	if _icon_set:
		return
	var bytes := FileAccess.get_file_as_bytes(ICON)
	if bytes.is_empty():
		return
	var image := Image.new()
	if image.load_svg_from_buffer(bytes, 1.0) != OK:
		return
	DisplayServer.set_icon(image)
	_icon_set = true

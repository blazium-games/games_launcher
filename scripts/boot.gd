extends Control
## Hands off to the player shell. Login is the live browser flow, not a local password form.

const Brand := preload("res://scripts/brand.gd")


func _ready() -> void:
	Brand.install(self)
	var backdrop := ColorRect.new()
	backdrop.color = Brand.BG
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 16)
	var mark := TextureRect.new()
	mark.texture = Brand._svg(Brand.MARK, 72)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2(54, 72)
	mark.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(mark)
	var label := Brand.label("Blazium Games", "PageTitle")
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(label)
	center.add_child(box)
	call_deferred("_open")


func _open() -> void:
	# The quiet start of the installer only writes the remote file, so no window and no update check.
	if OS.get_cmdline_user_args().has("--hold-boot") or LauncherRemote.ensure_only:
		return
	get_tree().change_scene_to_file("res://scenes/main.tscn")

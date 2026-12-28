extends SceneTree
## Dev-only screenshots. Run with the official Godot 4.3 editor:
## godot --path . --script res://scripts/ui_shots.gd -- --hold-boot --ui-preview --shots /tmp/shots


var _dir := "/tmp/shots"
var _size := Vector2i(1100, 720)
var _audit_on := false
var _audit_tag := ""
var _audit_problems: Array = []
var _audit_keep_shots := false


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_parse_args()
	OS.low_processor_usage_mode = false
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	_apply_size()
	DirAccess.make_dir_recursive_absolute(_dir)
	var session: Node = root.get_node("Session")
	var shell: Node = root.get_node("Shell")
	var confirm: Node = root.get_node("Confirm")
	var installs: Node = root.get_node("Installs")
	if not OS.get_cmdline_user_args().has("--ui-preview"):
		await _run_plain(shell)
		return
	if OS.get_cmdline_user_args().has("--audit"):
		await _audit(session, shell, confirm, installs)
		return
	await _flow(session, shell, confirm, installs)
	print("shots written to %s" % _dir)
	quit(0)


func _flow(session: Node, shell: Node, confirm: Node, installs: Node) -> void:
	session.enable_ui_preview()
	session.preview_signed_in = false
	session.login_error = ""
	change_scene_to_file("res://scenes/boot.tscn")
	await _settle()
	_save("boot")
	change_scene_to_file("res://scenes/main.tscn")
	await _settle()
	_save("login")
	session.login_error = "Sign-in did not finish. Try again."
	shell.show_page("login")
	await _settle()
	_save("login-error")
	session.login_error = ""
	session.start_login()
	await _settle()
	_save("login-link")
	session.preview_signed_in = true
	session.use_preview_profile()
	session.preview_library_mode = "empty"
	session.invalidate_library()
	shell.show_page("library")
	await _settle()
	_save("library-empty")
	session.preview_library_mode = "error"
	session.invalidate_library()
	shell.show_page("library")
	await _settle()
	_save("library-error")
	_seed_installs(installs)
	session.preview_library_mode = "full"
	session.invalidate_library()
	shell.show_page("home")
	_offer_updates()
	await _settle()
	_save("home")
	shell.show_page("library")
	await _settle()
	_save("library")
	session.preview_library_mode = "offline"
	session.invalidate_library()
	shell.show_page("library")
	await _settle()
	_save("library-offline")
	session.preview_library_mode = "full"
	session.invalidate_library()
	shell.show_search("harbor")
	await _settle()
	_save("search")
	shell.show_search("zzzz-no-match")
	await _settle()
	_save("search-empty")
	shell.show_listing(session.preview_id("harbor"), false)
	await _settle()
	_save("game")
	shell.show_listing(session.preview_id("kit"), false)
	await _settle()
	_save("game-buy")
	shell.show_play_card(session.preview_id("harbor"))
	await _settle()
	_save("play")
	shell.show_checkout(session.preview_id("kit"))
	await _settle()
	_save("checkout")
	shell.show_checkout(session.preview_id("lane"))
	await _settle()
	_save("checkout-free")
	shell.show_checkout(session.preview_id("missing"))
	await _settle()
	_save("checkout-error")
	shell.show_page("wallet")
	await _settle()
	_save("wallet")
	shell.show_page("profile")
	await _settle()
	_save("profile")
	var switcher: Node = root.get_node_or_null("Main/Accounts")
	if switcher != null:
		switcher.open()
		await _settle()
		_save("accounts")
		switcher.close()
	shell.install_game(session.preview_id("harbor"), "stable")
	await _settle()
	_save("install")
	shell.confirm_install(session.preview_id("harbor"), "stable")
	await _settle()
	_save("install-prompt")
	shell.confirm_install(session.preview_id("mod"), "stable")
	await _settle()
	_save("install-mod")
	shell.show_review(session.preview_id("harbor"))
	await _settle()
	_save("review")
	shell.show_bug(session.preview_id("harbor"))
	await _settle()
	_save("bug")
	shell.show_redeem(session.preview_id("redeem"))
	await _settle()
	_save("redeem")
	shell.show_user(session.preview_id("studio"))
	await _settle()
	_save("user")
	shell.poll_top_up(session.preview_id("payment"))
	await _settle()
	_save("topup")
	shell.show_page("library")
	await _settle()
	confirm.ask("uninstall", "Uninstall?", session.preview_uninstall_detail(), func () -> void:
		pass)
	await _settle()
	_save("confirm")
	confirm._cancel()
	shell._friends.hide()
	shell._chats.hide()
	shell.open_friends()
	_place(shell._friends)
	await _settle()
	_save_window(shell._friends, "friends")
	shell._friends.hide()
	shell.open_chat_friend(session.preview_id("friend"))
	_place(shell._chats)
	await _settle()
	_save_window(shell._chats, "chat")
	shell._chats.hide()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var arg := str(args[i])
		if arg == "--shots" and i + 1 < args.size():
			_dir = str(args[i + 1])
			i += 2
			continue
		if arg == "--size" and i + 1 < args.size():
			var parts := str(args[i + 1]).split("x")
			if parts.size() == 2:
				_size = Vector2i(int(parts[0]), int(parts[1]))
			i += 2
			continue
		i += 1


func _apply_size() -> void:
	DisplayServer.window_set_size(_size)
	var screen := DisplayServer.screen_get_size()
	var origin := Vector2i(maxi(0, (screen.x - _size.x) / 2), maxi(0, (screen.y - _size.y) / 2))
	DisplayServer.window_set_position(origin)


func _offer_updates() -> void:
	var main := root.get_node_or_null("Main")
	if main != null and main.has_method("_offer_game_updates"):
		main.call("_offer_game_updates")


func _place(win: Window) -> void:
	win.size = Vector2i(mini(520, _size.x - 40), mini(640, _size.y - 40))
	win.position = Vector2i(48, 48)


func _run_plain(shell: Node) -> void:
	change_scene_to_file("res://scenes/boot.tscn")
	await _settle()
	_save("boot")
	change_scene_to_file("res://scenes/main.tscn")
	await _settle()
	_save("login")
	shell.show_page("home")
	await _settle()
	_save("home")
	shell.show_page("library")
	await _settle()
	_save("library-empty")
	shell.show_search("zzzz-no-match")
	await _settle()
	_save("search-empty")
	shell.show_checkout("unknown")
	await _settle()
	_save("checkout-error")
	print("shots written to %s" % _dir)
	quit(0)


func _seed_installs(installs: Node) -> void:
	var session: Node = root.get_node("Session")
	_write_install(installs, session.preview_id("harbor"), session.preview_title("harbor"), session.preview_installed_build())
	_write_install(installs, session.preview_id("revoked"), session.preview_title("revoked"), session.preview_installed_build())
	_write_mod(installs, "sample-lanterns", "Paper Lanterns")
	_write_mod(installs, "sample-fog", "Morning Fog")
	installs.set_mod_on(session.preview_id("harbor"), "sample-fog", false)


## A mod of the first sample game.
func _write_mod(installs: Node, uid: String, title: String) -> void:
	_write_install(installs, uid, title, "")
	var target: String = installs.mods_dir(root.get_node("Session").preview_id("harbor")).path_join(uid)
	DirAccess.make_dir_recursive_absolute(target)
	FileAccess.open(target.path_join("mod.pck"), FileAccess.WRITE).close()
	installs._write_text(installs.game_dir(uid).path_join("installed.overlay"), target)
	installs._write_manifest(uid, PackedStringArray(["mod.pck"]))


func _write_install(installs: Node, uid: String, title: String, build_id: String) -> void:
	var dir: String = installs.game_dir(uid)
	DirAccess.make_dir_recursive_absolute(dir)
	var launch := dir.path_join("game.x86_64")
	var marker := FileAccess.open(dir.path_join("installed.path"), FileAccess.WRITE)
	marker.store_string(launch)
	marker.close()
	var record := {
		"file_uid": "file-old",
		"build_id": build_id,
		"channel": "stable",
		"path": launch,
		"title": title,
	}
	var file := FileAccess.open(dir.path_join("installed.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(record))
	file.close()


func _settle() -> void:
	for _i in 4:
		await process_frame
	RenderingServer.force_draw(false)


func _save(name: String) -> void:
	if _audit_on:
		_audit_lint(name, root, Rect2(Vector2.ZERO, Vector2(root.size) / maxf(root.content_scale_factor, 0.01)))
		if not _audit_keep_shots:
			return
	var image := root.get_viewport().get_texture().get_image()
	var path := _dir.path_join("%s.png" % name)
	var err := image.save_png(path)
	print("shot %s %dx%d err=%s" % [name, image.get_width(), image.get_height(), err])


func _save_window(win: Window, name: String) -> void:
	if _audit_on:
		_audit_lint(name, win, Rect2(Vector2.ZERO, Vector2(win.size)))
		if win.size.x < win.min_size.x or win.size.y < win.min_size.y:
			_audit_problems.append("%s %s: window %s is smaller than its minimum %s" % [_audit_tag, name, win.size, win.min_size])
		if not _audit_keep_shots:
			return
	var image := win.get_viewport().get_texture().get_image()
	var path := _dir.path_join("%s.png" % name)
	var err := image.save_png(path)
	print("shot %s %dx%d err=%s" % [name, image.get_width(), image.get_height(), err])

## `--audit` runs the whole preview tour at each window size and scale and lints every page for layout
## defects: a control past the window edge, a label or button wider than its box, wrapped text with lines
## cut off, and a sideways scrollbar. It prints one line per defect and exits 1 if there are any.
## `--sizes 800x520,1100x720,1920x1080 --scales 1,1.5,2 --keep-shots` narrow it or keep the screenshots.
func _audit(session: Node, shell: Node, confirm: Node, installs: Node) -> void:
	_audit_on = true
	var sizes: Array = [Vector2i(800, 520), Vector2i(1100, 720), Vector2i(1920, 1080)]
	var scales: Array = [1.0, 1.5, 2.0]
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if str(args[i]) == "--sizes" and i + 1 < args.size():
			sizes = []
			for part in str(args[i + 1]).split(","):
				var xy := part.split("x")
				if xy.size() == 2:
					sizes.append(Vector2i(int(xy[0]), int(xy[1])))
		if str(args[i]) == "--scales" and i + 1 < args.size():
			scales = []
			for part in str(args[i + 1]).split(","):
				scales.append(float(part))
	_audit_keep_shots = args.has("--keep-shots")
	for size in sizes:
		for factor in scales:
			# 200% of 800x520 is a 400x260 layout, which is not a supported window; skip what is too small to use.
			if float(size.x) / factor < 800.0 or float(size.y) / factor < 520.0:
				continue
			_size = size
			_apply_size()
			root.content_scale_factor = factor
			_audit_tag = "%dx%d@%d%%" % [size.x, size.y, int(factor * 100.0)]
			var shot_dir := _dir
			_dir = shot_dir.path_join(_audit_tag.replace("@", "_"))
			DirAccess.make_dir_recursive_absolute(_dir)
			await _flow(session, shell, confirm, installs)
			_dir = shot_dir
			print("audited %s, %d problems so far" % [_audit_tag, _audit_problems.size()])
	var unique := {}
	for line in _audit_problems:
		unique[str(line)] = true
	for line in unique.keys():
		print("LAYOUT %s" % line)
	print("audit finished: %d problems" % unique.size())
	quit(1 if unique.size() > 0 else 0)


func _audit_lint(page: String, window: Node, bounds: Rect2) -> void:
	_lint_node(window, window, page, bounds, false)


func _lint_node(node: Node, window: Node, page: String, bounds: Rect2, in_scroll: bool) -> void:
	for child in node.get_children():
		if child is Window:
			continue
		if not (child is Control):
			_lint_node(child, window, page, bounds, in_scroll)
			continue
		var c: Control = child
		if not c.is_visible_in_tree():
			continue
		var scrolled := in_scroll or c is ScrollContainer
		var rect := c.get_global_rect()
		var where := "%s %s %s" % [_audit_tag, page, _describe(c)]
		if c.size.x > 0.0 and c.size.y > 0.0:
			if not in_scroll and (rect.position.x < bounds.position.x - 1.0 or rect.end.x > bounds.end.x + 1.0 or rect.end.y > bounds.end.y + 1.0 or rect.position.y < bounds.position.y - 1.0):
				if not (c is ColorRect):
					_audit_problems.append("%s runs past the window edge (%s in %s)" % [where, rect, bounds])
			_lint_text(c, where)
		if c is ScrollContainer:
			var sc: ScrollContainer = c
			if sc.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
				var bar := sc.get_h_scroll_bar()
				if bar != null and bar.visible and bar.max_value > bar.page + 1.0:
					_audit_problems.append("%s scrolls sideways" % where)
		_lint_node(c, window, page, bounds, scrolled)


func _describe(c: Control) -> String:
	var text := ""
	if c is Label:
		text = (c as Label).text
	elif c is Button:
		text = (c as Button).text
	text = text.replace("\n", " ").substr(0, 28)
	return "%s '%s'" % [c.get_class(), text if text != "" else str(c.name)]


func _lint_text(c: Control, where: String) -> void:
	if c is Label:
		var label := c as Label
		if label.text.is_empty():
			return
		if label.autowrap_mode != TextServer.AUTOWRAP_OFF:
			if label.get_line_count() > label.get_visible_line_count() and label.clip_text == false and label.max_lines_visible < 0:
				_audit_problems.append("%s has wrapped lines cut off" % where)
			return
		if label.clip_text or label.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
			return
		if c.get_combined_minimum_size().x > c.size.x + 1.0:
			_audit_problems.append("%s text is wider than its box (%d > %d)" % [where, int(c.get_combined_minimum_size().x), int(c.size.x)])
	elif c is Button and not (c is OptionButton):
		var button := c as Button
		if button.text.is_empty() or button.clip_text:
			return
		if c.get_combined_minimum_size().x > c.size.x + 1.0:
			_audit_problems.append("%s label is wider than the button (%d > %d)" % [where, int(c.get_combined_minimum_size().x), int(c.size.x)])

extends SceneTree
## Dev-only screenshots. Run with the official Godot 4.3 editor:
## godot --path . --script res://scripts/ui_shots.gd -- --hold-boot --ui-preview --shots /tmp/shots


var _dir := "/tmp/shots"
var _size := Vector2i(1100, 720)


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
	print("shots written to %s" % _dir)
	quit(0)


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
	var image := root.get_viewport().get_texture().get_image()
	var path := _dir.path_join("%s.png" % name)
	var err := image.save_png(path)
	print("shot %s %dx%d err=%s" % [name, image.get_width(), image.get_height(), err])


func _save_window(win: Window, name: String) -> void:
	var image := win.get_viewport().get_texture().get_image()
	var path := _dir.path_join("%s.png" % name)
	var err := image.save_png(path)
	print("shot %s %dx%d err=%s" % [name, image.get_width(), image.get_height(), err])

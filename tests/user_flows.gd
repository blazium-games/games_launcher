extends SceneTree
## End-to-end launcher flow verification: URI routing & deferred replay, instantiated Main UI
## pages (library, install prompt, wallet, profile, review/bug/redeem, error surfacing),
## friend agreement + instant PLAY invite acceptance, and chat PART-on-close vs hide-on-X + unread/notices.

var _failed := false


class FlowHost:
	extends Object

	var signed_in := true

	func is_authenticated() -> bool:
		return signed_in


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _collect_buttons(node: Node, out: Array) -> void:
	if node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_collect_buttons(child, out)


func _collect_labels(node: Node, out: Array) -> void:
	if node is Label:
		out.append((node as Label).text)
	for child in node.get_children():
		_collect_labels(child, out)


func _run() -> void:
	var session: Node = root.get_node("Session")
	var router: Node = root.get_node("UriRouter")
	var shell: Node = root.get_node("Shell")
	var installs: Node = root.get_node("Installs")
	var confirm: Node = root.get_node("Confirm")
	var chat_store: Node = root.get_node("ChatStore")
	var irc: Node = root.get_node("IrcClient")

	var uid_a := "11111111-2222-4333-8444-555555555555"
	var uid_free := "22222222-3333-4444-8555-666666666666"
	var uid_revoked := "33333333-4444-4555-8666-777777777777"
	var uid_mod := "44444444-5555-4666-8777-888888888888"

	# 1. Hub-required links & signed-out URI deferral + replay on authentication.
	for bad_link in [
		"blazium://hub/open",
		"blazium://open/proj",
		"blazium://load/1",
		"blazium://project/x",
		"blazium://register",
		"blazium://install/%s?version=4.3" % uid_a,
	]:
		router.hub_required = ""
		router.open_uri(bad_link)
		check(router.hub_required.find("Hub is required") >= 0, "hub-only link sets hub_required: %s" % bad_link)
		check(shell.pending_page == "notice", "hub-only link opens notice page: %s" % bad_link)

	session.pending_uri = ""
	router.open_uri("blazium://launcher")
	check(session.pending_uri == "" and shell.pending_page == "home", "blazium://launcher focuses without queuing pending_uri")

	router.open_uri("blazium://install/%s?channel=beta" % uid_a)
	check(session.pending_uri == "blazium://install/%s?channel=beta" % uid_a, "signed-out consumer URI queues pending_uri")
	check(shell.pending_page == "login", "signed-out consumer URI shows login")

	# Instantiate the real main scene and attach it so every UI page renders cleanly.
	var host := FlowHost.new()
	session.use_host_for_tests(host)
	var os_name: String = installs.os_name()
	session._scripted = {
		"get_profile": {"success": true, "data": {"username": "gobbler", "display_name": "Gobbler", "uid": "u-gobbler", "jwt": "secret-jwt"}},
		"get_library": {"success": true, "data": {"library": [{"game_uid": uid_a, "name": "Harbor", "play_seconds": 120}]}},
		"get_game_overview": {"success": true, "data": {"name": "Freebie", "price_cents": 0, "donations_enabled": false, "username": "studio"}},
		"get_game_changelog": {"success": true, "data": {}},
		"list_game_files": {"success": true, "data": {"channel": "stable", "files": [{"file_uid": "f-new", "os": os_name, "channel": "stable", "downloadable": true, "latest": true, "build_id": "b-new"}, {"file_uid": "f-beta", "os": os_name, "channel": "beta", "downloadable": true, "latest": true, "build_id": "b-beta"}]}},
		"get_wallet": {"success": true, "data": {"balance_cents": 1500, "available_cents": 1500}},
		"get_payment_options": {"success": true, "data": {"min_cents": 500, "max_cents": 10000}},
		"get_public_games": {"success": true, "data": {"games": []}},
		"get_shelf": {"success": true, "data": {"games": []}},
		"get_public_user": {"success": true, "data": {"username": "puck", "jwt": "never-render"}},
		"list_friends": {"success": true, "data": {"friends": [], "requests": [], "outgoing": []}},
	}

	var main_scene: PackedScene = load("res://scenes/main.tscn")
	var main: Control = main_scene.instantiate()
	root.add_child(main)
	await process_frame

	# Replaying pending_uri after login completes opens install_prompt automatically.
	session._on_login_state(4, "")
	await process_frame
	check(session.pending_uri == "", "pending_uri cleared after login replay")
	check(shell.pending_page == "install_prompt", "replayed install URI opens install_prompt")
	var btns: Array = []
	_collect_buttons(main, btns)
	check(btns.has("Install"), "fresh install prompt offers Install button")

	# 2. Free game may_play + broken launch binary surfaced through main._listing -> _launch -> _note.
	check(session.may_play(uid_free), "free overview satisfies may_play without library row")
	var free_dir: String = installs.game_dir(uid_free)
	DirAccess.make_dir_recursive_absolute(free_dir)
	var bad_exe := free_dir.path_join("missing_game.exe")
	DirAccess.remove_absolute(bad_exe)
	var f_path := FileAccess.open(free_dir.path_join("installed.path"), FileAccess.WRITE)
	f_path.store_string(bad_exe)
	f_path.close()
	router.open_uri("blazium://game/%s" % uid_free)
	await process_frame
	check(main._notice.visible and main._status.text != "", "blazium://game launch error surfaces on notice banner")
	installs.uninstall(uid_free, true)

	# 3. _install_prompt across update / installed / switch / revoked / buy / mod parent+target.
	var dir_a: String = installs.game_dir(uid_a)
	DirAccess.make_dir_recursive_absolute(dir_a)
	var rec_file := FileAccess.open(dir_a.path_join("installed.json"), FileAccess.WRITE)
	rec_file.store_string(JSON.stringify({"file_uid": "f-old", "build_id": "b-old", "channel": "stable", "path": dir_a.path_join("game.exe"), "title": "Harbor"}))
	rec_file.close()
	var path_file := FileAccess.open(dir_a.path_join("installed.path"), FileAccess.WRITE)
	path_file.store_string(dir_a.path_join("game.exe"))
	path_file.close()

	shell.confirm_install(uid_a, "stable")
	await process_frame
	btns = []
	_collect_buttons(main, btns)
	check(btns.has("Update") and btns.has("Play current version"), "install_prompt shows Update when newer build exists")

	session._scripted["list_game_files"] = {"success": true, "data": {"channel": "stable", "files": [{"file_uid": "f-old", "os": os_name, "channel": "stable", "downloadable": true, "latest": true, "build_id": "b-old"}]}}
	shell.confirm_install(uid_a, "stable")
	await process_frame
	btns = []
	_collect_buttons(main, btns)
	check(btns.has("Play") and btns.has("Reinstall"), "install_prompt shows Play & Reinstall when already current")

	shell.confirm_install(uid_a, "beta")
	await process_frame
	btns = []
	_collect_buttons(main, btns)
	check(btns.has("Switch to beta"), "install_prompt shows channel switch when different channel asked")

	# Paid unowned game shows buy prompt & installed unowned paid game shows revoked/Uninstall.
	session._free_games.clear()
	session._scripted["get_library"] = {"success": true, "data": {"library": []}}
	session._scripted["get_game_overview"] = {"success": true, "data": {"name": "Paid Game", "price_cents": 999}}
	session.invalidate_library()
	session.library()

	var dir_rev: String = installs.game_dir(uid_revoked)
	DirAccess.make_dir_recursive_absolute(dir_rev)
	var rev_path := FileAccess.open(dir_rev.path_join("installed.path"), FileAccess.WRITE)
	rev_path.store_string(dir_rev.path_join("game.exe"))
	rev_path.close()
	shell.confirm_install(uid_revoked, "")
	await process_frame
	btns = []
	_collect_buttons(main, btns)
	check(btns.has("Uninstall"), "install_prompt offers Uninstall for revoked build")

	var uid_paid := "66666666-7777-4888-8999-000000000000"
	shell.confirm_install(uid_paid, "stable")
	await process_frame
	btns = []
	_collect_buttons(main, btns)
	check(btns.has("View store page"), "install_prompt sends unowned paid game to store page")

	# Mod plan display on install_prompt.
	session._scripted["get_library"] = {"success": true, "data": {"library": [{"game_uid": uid_a, "name": "Harbor"}, {"game_uid": uid_mod, "name": "ShaderMod"}]}}
	session._scripted["list_game_files"] = {"success": true, "data": {"channel": "stable", "parent": {"uid": uid_a}, "mod_settings": {"loader": "bepinex", "install_path": "mods/plugins"}, "files": [{"file_uid": "f-mod", "os": os_name, "channel": "stable", "downloadable": true, "latest": true, "build_id": "b-mod"}]}}
	session.invalidate_library()
	session.library()
	shell.confirm_install(uid_mod, "stable")
	await process_frame
	var mod_labels: Array = []
	_collect_labels(main, mod_labels)
	check(JSON.stringify(mod_labels).contains("mods/plugins"), "install_prompt displays mod install target")
	check(JSON.stringify(mod_labels).contains("A mod can run code."), "install_prompt warns about the code of a mod")

	# Library, Wallet, Profile, User pages render cleanly and User never prints jwt.
	shell.show_page("library")
	shell.show_page("wallet")
	shell.show_page("profile")
	shell.show_user("puck")
	await process_frame
	var user_labels: Array = []
	_collect_labels(main, user_labels)
	check(not JSON.stringify(user_labels).contains("never-render"), "user page never renders jwt")

	# 4. Friend agreement refresh & instant PLAY invite + case-insensitive IRC + PART-on-close vs closed-window notices.
	session._scripted["list_friends"] = {"success": true, "data": {"friends": []}}
	session.friends()
	check(session._friends_loaded and not session.is_friend("puck"), "puck is initially not a friend")
	irc.nick = "gobbler"
	irc.connected = true
	irc.registered = true
	irc.login_refused = false
	irc._on_line(":puck!p@h PRIVMSG gobbler :PLAY:%s" % uid_a)
	check(not chat_store.has(chat_store.key_friend("puck")), "non-friend PLAY invite is dropped")

	# Now puck accepts on server and immediately sends PLAY invite with mixed case:
	# may_refresh_friends handles 0ms race if cooldown permits, or invalidate_friends after cooldown.
	session._friends_fetched_ms = 0
	session._scripted["list_friends"] = {"success": true, "data": {"friends": [{"username": "puck"}]}}
	var got_invite := {"uid": ""}
	irc.invite.connect(func (_from: String, invited_uid: String) -> void:
		got_invite["uid"] = invited_uid
	)
	var flashes: Array = []
	shell.flash.connect(func (text: String) -> void:
		flashes.append(text)
	)
	irc._on_line(":Puck!p@h PRIVMSG Gobbler :PLAY:%s" % uid_a)
	check(str(got_invite["uid"]) == uid_a, "accepted friend PLAY invite arrives with case-insensitive target and refreshed friend list")
	check(chat_store.total_unread() == 1, "closed-window invite increments unread count")
	check(main._chat_button.text == "Chat (1)", "main bar Chat button reflects unread count")
	check(flashes.size() >= 1 and str(flashes[0]).contains("invited you to play"), "closed-window invite raises flash notice")

	# Game channel join -> bind case-insensitive -> window close (hide) keeps wanted_games & unread notices -> tab close sends PART.
	var chat: Window = shell.chat_window()
	chat.show()
	chat.open_game(uid_a)
	var chan: String = irc.game_channel(uid_a)
	irc._on_line(":gobbler!u@h JOIN :%s" % chan.to_upper())
	check(chat_store.key_for_channel(chan.to_upper()) == chat_store.key_game(uid_a), "JOIN binds channel case-insensitively")
	check(chat_store.wanted_games().has(uid_a.to_lower()), "opening game chat adds to wanted_games")

	# Simulate clicking window close (X): hides window, clears viewing, NEVER parts game channel!
	chat.close_requested.emit()
	await process_frame
	check(not chat.visible and chat_store.viewing == "", "closing chat window hides it and clears viewing")
	check(chat_store.has(chat_store.key_game(uid_a)) and chat_store.wanted_games().has(uid_a.to_lower()), "closing chat window does NOT leave/PART game channels")

	# While window is hidden, incoming DM + game mention increment unread & emit closed-window notices.
	chat_store._notice_ms = 0
	irc._on_line(":Puck!p@h PRIVMSG Gobbler :hello while closed")
	check(chat_store.unread_of(chat_store.key_friend("puck")) == 1, "DM while closed increments friend unread")
	chat_store._notice_ms = 0
	irc._on_line(":Puck!p@h PRIVMSG Gobbler :hello again while closed")
	check(chat_store.unread_of(chat_store.key_friend("puck")) == 2, "second DM while closed increments friend unread to 2")
	chat_store._notice_ms = 0
	irc._on_line(":ada!a@h PRIVMSG %s :hey gobbler check this" % chan)
	check(chat_store.unread_of(chat_store.key_game(uid_a)) == 1, "game message while closed increments game unread")
	check(flashes.size() >= 3 and str(flashes[flashes.size() - 1]).contains("mentioned you"), "mention in hidden game tab fires closed-window notice")

	# Re-open chat and close ONLY the game tab: must remove from wanted_games and invoke part_game!
	chat.show()
	await process_frame
	var tab_idx := -1
	for i in chat._tabs.get_tab_count():
		var ctrl: Variant = chat._tabs.get_child(i)
		if chat._pages.get(chat_store.key_game(uid_a), {}).get("page") == ctrl:
			tab_idx = i
			break
	check(tab_idx >= 0, "game tab exists before closing")
	chat._on_tab_close(tab_idx)
	await process_frame
	check(not chat_store.has(chat_store.key_game(uid_a)), "closing game tab removes conversation")
	check(not chat_store.wanted_games().has(uid_a.to_lower()), "closing game tab removes uid from wanted_games (PART)")

	# Cleanup.
	confirm._cancel()
	installs.uninstall(uid_a, true)
	installs.uninstall(uid_revoked, true)
	session.signed_out.emit()
	main.queue_free()
	session._scripted = {}
	session.use_host_for_tests(null)
	if _failed:
		quit(1)
		return
	print("user flows ok")
	quit(0)

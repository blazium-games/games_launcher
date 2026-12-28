extends SceneTree
## Managed shared-computer policy. Offline: fixture files live under user://lab_policy_test (a temporary
## folder when run through ci/run_godot_tests.py), the host is a stub, and the real policy path is never read.

const LabPolicy := preload("res://scripts/lab_policy.gd")
const FIXTURES := "user://lab_policy_test"

var _failed := false


class PolicyHost:
	extends Object

	var signed_in := true
	var kept := false
	var restores := 0
	var logouts := 0

	func is_authenticated() -> bool:
		return signed_in

	func restore_session() -> bool:
		restores += 1
		if kept:
			signed_in = true
		return kept

	func logout() -> void:
		logouts += 1
		kept = false
		signed_in = false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _visible_buttons(node: Node, out: Array) -> void:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return
	if node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_visible_buttons(child, out)


func _visible_labels(node: Node, out: Array) -> void:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return
	if node is Label:
		out.append((node as Label).text)
	for child in node.get_children():
		_visible_labels(child, out)


func _buttons(node: Node) -> Array:
	var out: Array = []
	_visible_buttons(node, out)
	return out


func _labels(node: Node) -> String:
	var out: Array = []
	_visible_labels(node, out)
	return JSON.stringify(out)


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FIXTURES.path_join("chats")))
	_reader()
	await _shared_packages()
	_decisions()
	_kept_session()
	_library_cache()
	_chat_store()
	_uri_sign_in()
	_chat_off()
	_store_and_wallet_off()
	await _updates_off()
	await _main_pages()
	LabPolicy.reset_for_tests()
	for leftover in ["all_on.cfg", "mixed.cfg", "broken.cfg", "no_section.cfg", "library_cache.json", "chats/chat_0123456789abcdef.json", "chats/notes.json"]:
		var path := FIXTURES.path_join(leftover)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if _failed:
		quit(1)
		return
	print("lab_policy ok")
	quit(0)


## The pure reader: fixed paths, no file, typed booleans, and files an administrator got wrong.
func _reader() -> void:
	check(LabPolicy.policy_path("Windows") == "C:/ProgramData/Blazium Games/Launcher/lab.cfg", "the Windows policy path is fixed")
	check(LabPolicy.policy_path("Linux") == "/etc/blazium-games/launcher/lab.cfg", "the Linux policy path is fixed")
	check(LabPolicy.policy_path("macOS") == "", "no policy path where the launcher reads none")

	var missing: Dictionary = LabPolicy.read_file(FIXTURES.path_join("does_not_exist.cfg"))
	check(not bool(missing["found"]), "no file is not found")
	check(missing["options"] == LabPolicy.defaults(), "no file means every option is off")
	check((missing["problems"] as Array).is_empty(), "no file is not a problem")
	check(LabPolicy.read_file("")["options"] == LabPolicy.defaults(), "an empty path reads as no policy")

	var all_on := FIXTURES.path_join("all_on.cfg")
	_write(all_on, "[lab]\nshared_computer=true\ndisable_updates=true\nhide_store=true\nhide_wallet=true\ndisable_chat=true\n")
	var read_all: Dictionary = LabPolicy.read_file(all_on)
	check(bool(read_all["found"]), "a written policy is found")
	for key in LabPolicy.KEYS:
		check(bool(read_all["options"][key]), "%s=true turns the option on" % key)
	check((read_all["problems"] as Array).is_empty(), "a clean policy has no problems")

	var mixed := FIXTURES.path_join("mixed.cfg")
	_write(mixed, "[lab]\nshared_computer=true\nhide_store=\"true\"\ndisable_chat=1\nhide_wallet=false\nhide_shop=true\n[other]\nx=true\n")
	var read_mixed: Dictionary = LabPolicy.read_file(mixed)
	check(bool(read_mixed["options"]["shared_computer"]), "a real boolean is read")
	check(not bool(read_mixed["options"]["hide_store"]), "a quoted \"true\" is not a boolean and stays off")
	check(not bool(read_mixed["options"]["disable_chat"]), "1 is not a boolean and stays off")
	check(not bool(read_mixed["options"]["hide_wallet"]), "false is off")
	check(not bool(read_mixed["options"]["disable_updates"]), "a missing key is off")
	check(not read_mixed["options"].has("hide_shop"), "an unknown key is not an option")
	check((read_mixed["problems"] as Array).size() == 4, "the quoted value, the number, the unknown key and the extra section are named")

	var broken := FIXTURES.path_join("broken.cfg")
	_write(broken, "[lab\nshared_computer=true\n")
	var read_broken: Dictionary = LabPolicy.read_file(broken)
	check(bool(read_broken["found"]) and read_broken["options"] == LabPolicy.defaults(), "an unreadable file turns nothing on")
	check(not (read_broken["problems"] as Array).is_empty(), "an unreadable file is named as a problem")

	var no_section := FIXTURES.path_join("no_section.cfg")
	_write(no_section, "[launcher]\nshared_computer=true\n")
	var read_none: Dictionary = LabPolicy.read_file(no_section)
	check(read_none["options"] == LabPolicy.defaults(), "options outside [lab] are not read")


## What each option opens and closes, from options alone.
func _decisions() -> void:
	var off := LabPolicy.defaults()
	check(LabPolicy.nav_items(off).size() == 6 and ["Browse", "search"] in LabPolicy.nav_items(off), "default navigation keeps every entry")
	check(LabPolicy.home_page(off) == "home", "default Home is the store front")
	check(LabPolicy.may_buy(off), "default allows buying")
	for page in ["home", "library", "wallet", "search", "checkout", "redeem", "topup", "profile"]:
		check(LabPolicy.page_block(off, page) == "", "default opens %s" % page)
	for host in ["search", "buy", "redeem", "wallet", "chat_friend", "chat_game", "library", "install"]:
		check(LabPolicy.route_block(off, host) == "", "default opens %s links" % host)
	for tool_name in ["search", "quote", "purchase", "redeem", "top_up_link", "open_chat", "send_message", "invite", "join_channel", "library"]:
		check(LabPolicy.tool_block(off, tool_name) == "", "default allows %s" % tool_name)

	var store := {"hide_store": true}
	check(LabPolicy.home_page(store) == "library", "hidden store sends Home to the library")
	check(not JSON.stringify(LabPolicy.nav_items(store)).contains("\"home\""), "hidden store removes Home from the navigation")
	check(LabPolicy.page_block(store, "search") == LabPolicy.STORE_OFF and LabPolicy.page_block(store, "redeem") == LabPolicy.STORE_OFF, "hidden store closes search and redeem")
	check(LabPolicy.page_block(store, "library") == "" and LabPolicy.page_block(store, "wallet") == "", "hidden store leaves library and wallet")
	check(LabPolicy.tool_block(store, "quote") == LabPolicy.STORE_OFF and LabPolicy.tool_block(store, "top_up_link") == "", "hidden store refuses store tools only")
	check(not LabPolicy.may_buy(store), "hidden store stops buying")

	var wallet := {"hide_wallet": true}
	check(not JSON.stringify(LabPolicy.nav_items(wallet)).contains("\"wallet\""), "hidden wallet removes Wallet from the navigation")
	check(LabPolicy.page_block(wallet, "topup") == LabPolicy.WALLET_OFF and LabPolicy.page_block(wallet, "checkout") == LabPolicy.WALLET_OFF, "hidden wallet closes top-ups and checkout")
	check(LabPolicy.route_block(wallet, "buy") == LabPolicy.WALLET_OFF and LabPolicy.route_block(wallet, "search") == "", "hidden wallet closes buy links, not search")
	check(LabPolicy.tool_block(wallet, "purchase") == LabPolicy.WALLET_OFF and LabPolicy.tool_block(wallet, "quote") == "", "hidden wallet refuses spending, not quotes")
	check(not LabPolicy.may_buy(wallet), "hidden wallet stops buying")

	var chat := {"disable_chat": true}
	check(LabPolicy.route_block(chat, "chat_game") == LabPolicy.CHAT_OFF, "chat off closes chat links")
	for tool_name in LabPolicy.CHAT_TOOLS:
		check(LabPolicy.tool_block(chat, tool_name) == LabPolicy.CHAT_OFF, "chat off refuses %s" % tool_name)
	check(LabPolicy.tool_block(chat, "friends") == "", "chat off leaves the friends list")

	LabPolicy.use_for_tests({"hide_store": true, "not_an_option": true})
	check(LabPolicy.store_hidden() and not LabPolicy.shared_computer(), "the test seam sets only known options")
	check(not LabPolicy.active().has("not_an_option"), "the test seam drops unknown options")
	check(LabPolicy.summary(LabPolicy.active()).size() == LabPolicy.KEYS.size(), "the summary names every option and nothing else")


## A session kept by an earlier run: restored normally, ended on a shared computer.
func _kept_session() -> void:
	var session: Node = root.get_node("Session")
	var normal := PolicyHost.new()
	normal.signed_in = false
	normal.kept = true
	check(session.resume_kept_session(normal, false) == "restored", "normally a kept session signs the person back in")
	check(normal.logouts == 0 and normal.signed_in, "normally the kept session is not ended")

	var shared := PolicyHost.new()
	shared.signed_in = false
	shared.kept = true
	check(session.resume_kept_session(shared, true) == "ended", "a shared computer ends a kept session")
	check(shared.logouts == 1 and not shared.signed_in and not shared.kept, "the kept session is logged out and deleted")
	check(session.profile.is_empty(), "no profile is left from the ended session")

	var empty := PolicyHost.new()
	empty.signed_in = false
	check(session.resume_kept_session(empty, true) == "none" and empty.logouts == 0, "nothing kept means nothing to end")
	check(session.resume_kept_session(null, true) == "none", "no host means no kept session")
	var marker := OS.get_user_data_dir().path_join("local-choice-%d" % Time.get_ticks_usec())
	LabPolicy.use_for_tests({}, marker)
	check(LabPolicy.set_shared_choice(true), "player can choose shared mode")
	session.use_host_for_tests(normal)
	session._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check(normal.logouts == 1 and not normal.signed_in, "the player's choice signs out on close")
	normal.kept = true
	LabPolicy.use_for_tests({}, marker)
	check(session.resume_kept_session(normal, LabPolicy.shared_computer()) == "ended", "restart ends a session left by a forced quit")
	check(normal.logouts == 2 and not normal.kept, "no session remains after restart")
	check(LabPolicy.set_shared_choice(false), "the player can turn sharing off when signed out")
	session.use_host_for_tests(null)
	LabPolicy.use_for_tests({})
	normal.free()
	shared.free()
	empty.free()


## The library is never written to disk on a shared computer, and signing out leaves nothing behind.
func _library_cache() -> void:
	var session: Node = root.get_node("Session")
	var host := PolicyHost.new()
	session.use_host_for_tests(host)
	var cache := FIXTURES.path_join("library_cache.json")
	session.use_library_cache_for_tests(cache)
	var uid := "11111111-2222-4333-8444-555555555555"
	var body := {"library": [{"game_uid": uid, "name": "Harbor"}]}
	session._scripted = {"get_library": {"success": true, "data": body}}

	LabPolicy.use_for_tests({"shared_computer": true})
	session.forget_library_cache()
	session.invalidate_library()
	session.library()
	check(not FileAccess.file_exists(cache), "a shared computer does not save the library")

	session.write_library_cache(body, int(Time.get_unix_time_from_system()))
	session._scripted = {"get_library": {"success": false, "error": "offline"}}
	session.invalidate_library()
	session._library = {}
	session.library()
	check(session.owned_games().is_empty(), "a shared computer never shows a saved library while offline")

	LabPolicy.use_for_tests({})
	session.invalidate_library()
	session.library()
	check(session.owned_games().size() == 1, "with no policy the saved library still shows while offline")

	LabPolicy.use_for_tests({"shared_computer": true})
	session.pending_uri = "blazium://library"
	session.sign_out()
	check(host.logouts == 1, "signing out ends the session in the host")
	check(not FileAccess.file_exists(cache), "signing out on a shared computer deletes the saved library")
	check(session._library.is_empty() and session.pending_uri == "", "signing out on a shared computer forgets the library and any held link")
	host.signed_in = true
	session._scripted = {}


## Chat lives in memory only on a shared computer, and old chat files are removed.
func _chat_store() -> void:
	var store: Node = root.get_node("ChatStore")
	LabPolicy.use_for_tests({"shared_computer": true})
	store.clear()
	store.set_account("lab_policy_chat")
	var friend: String = store.key_friend("ada")
	store.open(friend, "ada", false)
	store.add_line(friend, "ada", "hello", 100)
	store.flush()
	check(not FileAccess.file_exists(store.file_for("lab_policy_chat")), "a shared computer does not save chat")
	store.set_account("lab_policy_other")
	store.set_account("lab_policy_chat")
	check(store.order.is_empty(), "a shared computer does not bring chat back for the same account")

	var dir := FIXTURES.path_join("chats")
	_write(dir.path_join("chat_0123456789abcdef.json"), "{}")
	_write(dir.path_join("notes.json"), "{}")
	check(store.forget_saved_chats(dir) == 1, "one saved chat file is removed")
	check(not FileAccess.file_exists(dir.path_join("chat_0123456789abcdef.json")), "the saved chat file is gone")
	check(FileAccess.file_exists(dir.path_join("notes.json")), "files that are not chat stay")
	store.clear()


## A blazium:// link still signs in on a shared computer and opens after sign-in.
func _uri_sign_in() -> void:
	var session: Node = root.get_node("Session")
	var router: Node = root.get_node("UriRouter")
	var shell: Node = root.get_node("Shell")
	var host := PolicyHost.new()
	host.signed_in = false
	session.use_host_for_tests(host)
	LabPolicy.use_for_tests({"shared_computer": true})
	var uid := "11111111-2222-4333-8444-555555555555"
	session.pending_uri = ""
	router.open_uri("blazium://install/%s?channel=beta" % uid)
	check(session.pending_uri == "blazium://install/%s?channel=beta" % uid, "a signed-out link is held for sign-in on a shared computer")
	check(shell.pending_page == "login", "a signed-out link shows sign-in on a shared computer")
	host.signed_in = true
	session._scripted = {"get_profile": {"success": true, "data": {"username": "labuser", "uid": "u-lab"}}}
	session._on_login_state(4, "")
	check(session.pending_uri == "" and shell.pending_page == "install_prompt", "the held link opens once the person signs in")
	session._scripted = {}


func _chat_off() -> void:
	var irc: Node = root.get_node("IrcClient")
	var store: Node = root.get_node("ChatStore")
	var shell: Node = root.get_node("Shell")
	var router: Node = root.get_node("UriRouter")
	var mcp: Node = root.get_node("PlayerMcp")
	var uid := "11111111-2222-4333-8444-555555555555"
	irc.sign_out()
	store.clear()
	LabPolicy.use_for_tests({"disable_chat": true})
	irc.login_refused = false
	irc.begin_session()
	check(not irc.is_busy(), "chat off opens no connection")
	irc.join_game(uid)
	check(store.wanted_games().is_empty() and irc._pending_joins.is_empty(), "chat off joins no game chat")
	var sent: Dictionary = irc.send_message("puck", "hi")
	check(not bool(sent["ok"]) and str(sent["error"]) == LabPolicy.CHAT_OFF, "chat off sends nothing and says why")
	check(store.order.is_empty(), "chat off opens no conversation")
	shell.open_chat()
	shell.open_chat_game(uid)
	shell.open_chat_friend("puck")
	check(not shell.chat_window().visible, "chat off never shows the chat window")
	router.open_uri("blazium://chat/friend/puck")
	check(shell.pending_page == "notice" and shell.notice == LabPolicy.CHAT_OFF, "a chat link says chat is off")
	var refused: Dictionary = mcp.refusal({"target": "puck", "text": "hi"}, "send_message")
	check(bool(refused.get("blocked_by_policy", false)) and str(refused.get("error", "")) == LabPolicy.CHAT_OFF, "the send_message tool is refused")
	check(mcp.refusal({}, "friends").is_empty(), "the friends tool still runs")
	irc.sign_out()


func _store_and_wallet_off() -> void:
	var session: Node = root.get_node("Session")
	var router: Node = root.get_node("UriRouter")
	var shell: Node = root.get_node("Shell")
	var mcp: Node = root.get_node("PlayerMcp")
	var host := PolicyHost.new()
	host.signed_in = false
	session.use_host_for_tests(host)
	var uid := "11111111-2222-4333-8444-555555555555"

	LabPolicy.use_for_tests({"hide_store": true})
	session.pending_uri = ""
	router.open_uri("blazium://search?q=harbor")
	check(shell.pending_page == "notice" and shell.notice == LabPolicy.STORE_OFF, "a search link says the store is off")
	check(session.pending_uri == "", "a closed link is not held for after sign-in")
	host.signed_in = true
	router.open_uri("blazium://buy/%s" % uid)
	check(shell.notice == LabPolicy.STORE_OFF, "a buy link says the store is off")
	router.open_uri("blazium://redeem?code=abc")
	check(shell.notice == LabPolicy.STORE_OFF, "a redeem link says the store is off")
	router.open_uri("blazium://library")
	check(shell.pending_page == "library", "the library link still opens with the store hidden")
	check(bool(mcp.refusal({"q": "x"}, "search").get("blocked_by_policy", false)), "the search tool is refused")
	check(bool(mcp.refusal({"code": "c"}, "redeem").get("blocked_by_policy", false)), "the redeem tool is refused")
	var checked: Dictionary = mcp.uri_check_snapshot("blazium://search?q=x")
	check(str(checked.get("blocked_by_policy", "")) == LabPolicy.STORE_OFF, "uri_check says the link is closed")
	var state: Dictionary = mcp.launcher_state_snapshot()
	check(bool(state["policy"]["hide_store"]) and not bool(state["policy"]["hide_wallet"]), "launcher_state reports the policy")

	LabPolicy.use_for_tests({"hide_wallet": true})
	router.open_uri("blazium://wallet")
	check(shell.pending_page == "notice" and shell.notice == LabPolicy.WALLET_OFF, "a wallet link says the wallet is off")
	check(bool(mcp.refusal({"game_uid": uid}, "purchase").get("blocked_by_policy", false)), "the purchase tool is refused")
	check(bool(mcp.refusal({"amount_cents": 500}, "top_up_link").get("blocked_by_policy", false)), "the top_up_link tool is refused")
	check(not mcp.refusal({"game_uid": uid}, "quote").has("blocked_by_policy"), "a quote is still allowed with only the wallet hidden")

	LabPolicy.use_for_tests({})
	router.open_uri("blazium://search?q=harbor")
	check(shell.pending_page == "search", "with no policy a search link opens search")
	check(mcp.uri_check_snapshot("blazium://wallet").get("blocked_by_policy", "x") == "", "with no policy nothing is closed")


func _updates_off() -> void:
	var updates: Node = root.get_node("LauncherUpdates")
	LabPolicy.use_for_tests({"disable_updates": true})
	await updates.check_and_prompt(true)
	check(updates.get_last_summary() == LabPolicy.UPDATES_OFF and not updates._busy, "updates off checks nothing")
	var installed: Dictionary = await updates.install_cli()
	check(not bool(installed["ok"]) and str(installed["error"]) == LabPolicy.UPDATES_OFF, "updates off installs no blazium-cli")
	var updated: Dictionary = await updates.update_cli()
	check(not bool(updated["ok"]) and str(updated["error"]) == LabPolicy.UPDATES_OFF, "updates off updates no blazium-cli")


## The real main scene hides what the policy turns off, and shows it all again with no policy.
func _main_pages() -> void:
	var session: Node = root.get_node("Session")
	var shell: Node = root.get_node("Shell")
	var installs: Node = root.get_node("Installs")
	var host := PolicyHost.new()
	session.use_host_for_tests(host)
	var uid_owned := "11111111-2222-4333-8444-555555555555"
	var uid_paid := "66666666-7777-4888-8999-000000000000"
	var images: Node = root.get_node("Images")
	for game in [uid_paid, uid_owned]:
		var path: String = "/api/v1/public/games/" + game
		images._json_memory[path] = {}
		images._json_memory[path + "/press"] = {}
	var os_name: String = installs.os_name()
	session._free_games.clear()
	session._scripted = {
		"get_profile": {"success": true, "data": {"username": "labuser", "uid": "u-lab"}},
		"get_library": {"success": true, "data": {"library": [{"game_uid": uid_owned, "name": "Harbor"}]}},
		"get_game_overview": {"success": true, "data": {"name": "Paid Game", "price_cents": 999, "username": "studio"}},
		"get_game_changelog": {"success": true, "data": {}},
		"list_game_files": {"success": true, "data": {"channel": "stable", "files": [{"file_uid": "f1", "os": os_name, "channel": "stable", "downloadable": true, "latest": true, "build_id": "b1"}]}},
		"get_wallet": {"success": true, "data": {"balance_cents": 1500, "available_cents": 1500}},
		"get_shelf": {"success": true, "data": {"games": []}},
		"get_public_games": {"success": true, "data": {"games": []}},
		"list_friends": {"success": true, "data": {"friends": [{"username": "puck"}], "requests": [], "outgoing": []}},
	}
	session.invalidate_library()
	LabPolicy.use_for_tests({"shared_computer": true, "disable_updates": true, "hide_store": true, "hide_wallet": true, "disable_chat": true})
	var main: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame

	check(not main._nav.has("home") and not main._nav.has("search") and not main._nav.has("wallet"), "the navigation hides Home, Browse and Wallet")
	check(main._nav.has("library") and main._nav.has("profile"), "the navigation keeps Library and Profile")
	check(not main._chat_button.visible and not main._chat_state.visible, "the Chat button and chat state are hidden")
	shell.show_page("home")
	check(main._page == "library", "Home opens the library")
	shell.show_page("wallet")
	check(main._page == "notice" and main._status.text == LabPolicy.WALLET_OFF, "the wallet page says it is off")
	var web_only := {"files": [{"file_uid": "web", "os": "web", "channel": "stable", "downloadable": true}]}
	check(not installs.plays_in_browser(web_only) and installs.browser_url(uid_paid).is_empty(), "a hidden store cannot be opened through a web build")
	check(installs.no_download_text(web_only) == LabPolicy.STORE_OFF, "a web-only title explains the lab restriction")
	shell.show_search("harbor")
	check(main._page == "notice" and main._status.text == LabPolicy.STORE_OFF, "the search page says the store is off")
	shell.show_checkout(uid_paid)
	check(main._page == "notice", "checkout does not open")
	shell.show_redeem("")
	check(main._page == "notice", "redeem does not open")

	shell.show_page("profile")
	var profile_buttons := _buttons(main)
	check(not profile_buttons.has("Check for updates"), "Profile has no Check for updates")
	check(not profile_buttons.has("Install or repair") and not profile_buttons.has("Update"), "Profile cannot install or update blazium-cli")
	check(not profile_buttons.has("Add to PATH") and profile_buttons.has("Sign out"), "managed profile allows sign-out without changing PATH")
	check(not " ".join(root.get_node("LauncherUpdates").cli_lines({"state":"missing"})).contains("Choose Install"), "managed profile does not suggest disabled commands")
	check(_labels(main).contains(LabPolicy.UPDATES_OFF), "Profile says who manages updates")

	shell.show_listing(uid_paid, false)
	var listing_buttons := _buttons(main)
	check(not listing_buttons.has("Buy"), "an unowned game has no Buy")
	check(not _labels(main).contains("$9.99"), "an unowned game shows no price")
	shell.show_play_card(uid_paid)
	var pay_buttons := _buttons(main)
	check(not pay_buttons.has("Pay with balance") and not pay_buttons.has("Pay by card") and not pay_buttons.has("Quote donation"), "no payment buttons")
	check(_labels(main).contains("not in your library"), "an unowned game says it is not in the library")
	shell.confirm_install(uid_paid, "")
	check(not _buttons(main).has("View store page"), "the install prompt does not send the person to the store")
	shell.show_play_card(uid_owned)
	var play_buttons := _buttons(main)
	check(not play_buttons.has("Chat") and play_buttons.has("Report a bug"), "the play card has no Chat")

	var friends: Window = shell._friends
	friends.refresh()
	var friend_buttons := _buttons(friends)
	check(not friend_buttons.has("Chat") and not friend_buttons.has("Invite"), "friends have no Chat or Invite")
	check(friend_buttons.has("Remove"), "friends can still be removed")

	# The first page stays in the tree, hidden and no longer following navigation, so nothing it connected to
	# the autoloads points at a freed object.
	shell.navigate.disconnect(Callable(main, "_show"))
	main.visible = false

	LabPolicy.use_for_tests({})
	var plain: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(plain)
	await process_frame
	check(plain._nav.has("home") and plain._nav.has("wallet"), "with no policy Home and Wallet are in the navigation")
	check(plain._chat_button.visible, "with no policy the Chat button shows")
	shell.show_page("home")
	check(plain._page == "home", "with no policy Home is the store front")
	shell.show_page("profile")
	var plain_profile := _buttons(plain)
	check(plain_profile.has("Check for updates") and plain_profile.has("Install or repair"), "with no policy Profile offers updates")
	shell.show_listing(uid_paid, false)
	check(_buttons(plain).has("Buy"), "with no policy an unowned game has Buy")
	friends.refresh()
	var plain_friends := _buttons(friends)
	check(plain_friends.has("Chat") and plain_friends.has("Invite"), "with no policy friends have Chat and Invite")

	_store_limits(session, shell, plain, uid_paid)

	# The windows and status timer outlive the sign-in page. Switch accounts without
	# restarting the launcher, with the wallet available on a shared computer.
	LabPolicy.use_for_tests({"shared_computer": true, "disable_updates": true, "disable_chat": true})
	var confirm: Node = root.get_node("Confirm")
	var field: LineEdit = friends.find_children("*", "LineEdit", true, false)[0]
	session._titles[uid_owned] = "First term"
	session.remember_owner(uid_owned, "alder")
	field.text = "fern-study"
	friends.refresh()
	check(field.text == "fern-study", "an ordinary refresh preserves the draft")
	session._scripted["get_top_up"] = {"success": true, "data": {"status": "pending"}}
	shell.show_notice("First user's notice")
	shell.poll_top_up("first-payment")
	plain._after_pay = {"game": uid_paid}
	plain._install_uid = uid_owned
	check(not plain._poll.is_stopped() and plain._polls == 1, "the first user is watching a payment")
	confirm.ask("friend", "Send friend request?", "Send a friend request to fern-study", func () -> void:
		check(false, "a previous user's request cannot be confirmed")
	)
	check(confirm.is_pending(), "first user has an open confirmation")
	var irc: Node = root.get_node("IrcClient")
	var chats: Node = shell.chat_window()
	irc.nick = "alder"
	irc._token = "local-fixture"
	chats._on_status("Chat login failed")
	check(is_instance_valid(chats._retry), "first user can retry chat")
	session.sign_out()
	check(plain._page == "login" and not host.signed_in, "the first user signed out")
	check(irc.nick.is_empty() and irc._token.is_empty() and chats._retry == null, "forget the previous chat sign-in and retry")
	check(session._titles.is_empty() and session._owners.is_empty(), "forget library title and owner hints")
	check(shell.notice.is_empty() and shell.pending_extra.is_empty() and shell.pending_page == "login", "forget the previous page and its arguments")
	check(not confirm.is_pending() and not confirm._action.is_valid() and confirm.pending_body().is_empty(), "forget the confirmation and its callback")
	check(plain._poll.is_stopped() and plain._poll_uid.is_empty() and plain._after_pay.is_empty() and plain._polls == 0, "forget checkout and stop watching for payment")
	var previous_calls: int = session._host_log.size()
	plain._tick_top_up()
	plain._on_install_progress(uid_owned, 256, 1024)
	check(session._host_log.size() == previous_calls and plain._status.text.is_empty(), "late events leave the sign-in screen untouched")
	host.signed_in = true
	session.profile = {"username": "second"}
	session._scripted["list_friends"] = {"success": true, "data": {"friends": [], "requests": [], "outgoing": []}}
	shell.show_page("profile")
	friends.refresh()
	check(field.text.is_empty() and not _labels(friends).contains("puck"), "the second user sees neither the first user's draft nor friends")
	check(_labels(plain).contains("second") and not plain._notice.visible, "the second user starts with their own profile")
	confirm.ask("friend", "New request", "Second user", func () -> void: pass)
	check(confirm.pending_body() == "Second user", "a new confirmation can open normally")
	confirm._cancel()
	shell.navigate.disconnect(Callable(plain, "_show"))
	session._scripted = {}
	session.use_host_for_tests(null)
	host.free()


## A stale price, donation or edition must never override the service's disabled capability.
func _store_limits(session: Node, shell: Node, page: Control, uid: String) -> void:
	var original: Dictionary = session._scripted["get_game_overview"]
	var quote := {"price_cents": 999, "total_cents": 999}
	session._scripted["quote_purchase"] = {"success": true, "data": quote}
	var game := {"name": "Paid Game", "username": "studio", "price_cents": 999, "donations_enabled": true, "skus": [{"name": "Special", "price_cents": 1500}]}
	var body := {"asset": game, "payments_disabled": false}
	session._scripted["get_game_overview"] = {"success": true, "data": body}
	var mcp: Node = root.get_node("PlayerMcp")
	var confirm: Node = root.get_node("Confirm")
	shell.show_checkout(uid)
	check(_buttons(page).has("Pay by card") and _buttons(page).has("Pay with balance") and _buttons(page).has("Quote donation"), "ordinary payment choices remain available")
	# A restriction arriving between quote and local confirmation must win.
	var pay: Button
	for candidate in page.find_children("*", "Button", true, false):
		if candidate.text == "Pay with balance":
			pay = candidate
	if pay != null:
		pay.pressed.emit()
	check(confirm.is_pending(), "the original quote requires confirmation")
	game["payments_disabled"] = true
	session._host_log.clear()
	if confirm.is_pending():
		confirm._accept()
	check(not session._host_log.has("purchase_game"), "changed capability blocks a previous quote before payment")
	check(session.price_is_free({"price_cents": 0.0}) and not session.price_is_free({"price_cents": "unknown"}), "accept numeric zero but never infer free from invalid text")
	session._free_games[uid] = true
	shell.show_listing(uid, false)
	check(not _buttons(page).has("Buy") and not _labels(page).contains("Special") and not _labels(page).contains("$9.99"), "restricted listing omits price, sale and paid editions")
	check(not _buttons(page).has("Play"), "an unowned restricted game is not automatically playable")
	shell.show_checkout(uid)
	check(not _buttons(page).has("Pay with balance") and not _buttons(page).has("Pay by card") and not _buttons(page).has("Quote donation"), "direct checkout never offers disabled payments")
	session._free_games[uid] = true
	shell.confirm_install(uid, "")
	check(not _buttons(page).has("View store page") and not _buttons(page).has("Install"), "restricted install prompt does not use an earlier free result")
	shell.show_play_card(uid)
	check(not _buttons(page).has("Pay by card") and not _buttons(page).has("Install"), "play link cannot open stale checkout")
	for method in ["quote", "purchase"]:
		for kind in ["donation", "purchase"]:
			var result: Dictionary = mcp._run({"game_uid": uid, "kind": kind, "amount_cents": 999}, method)
			check(result.has("error") and not confirm.is_pending(), "unavailable %s via local %s" % [kind, method])
			if confirm.is_pending():
				confirm._cancel()
	check(not session._host_log.has("quote_purchase") and not session._host_log.has("purchase_game") and not session._host_log.has("create_top_up"), "blocked before any payment calls")
	body["price_cents"] = 0
	check(not session.price_is_free(body), "stale zero does not override a restricted paid asset")
	body["price_cents"] = 999
	game["price_cents"] = 0
	check(not session.price_is_free(body), "conflicting prices in reverse order stay unavailable")
	body.erase("price_cents")
	shell.show_listing(uid, false)
	check(_buttons(page).has("Play") and not _buttons(page).has("Buy"), "genuinely free restricted game remains playable")
	body["payments_disabled"] = true
	game["payments_disabled"] = false
	check(not session.can_show_purchase(body), "restricted envelope beats a stale nested flag")
	session._scripted["get_game_overview"] = original
	session._scripted.erase("quote_purchase")
	session._free_games.erase(uid)


func _shared_packages() -> void:
	var installs: Node = root.get_node("Installs")
	var folder := ProjectSettings.globalize_path(FIXTURES).replace("\\", "/")
	check(LabPolicy.valid_folder("D:/Managed/Games", "Windows"), "absolute drive path allowed")
	check(LabPolicy.valid_folder("/var/cache/blazium", "Linux"), "absolute local directory allowed")
	for invalid in ["", "/", "C:/", "res://games", "user://cache", "//share/games", "a/../game", "C:/Folder/../Games", "C:/bad:stream", "C:/folder/.. "]:
		check(not LabPolicy.valid_folder(invalid, "Windows"), "refuse invalid Windows cache path: " + invalid)
	var cfg := ConfigFile.new()
	cfg.set_value("lab", "games_folder", folder)
	var policy := LabPolicy.from_config(cfg)
	check(policy.options.games_folder == folder, "administrator package path is read")
	LabPolicy.use_for_tests(policy.options)
	var body := "a local package, not executable"
	var digest := body.sha256_text()
	var package := folder.path_join(digest + ".pkg")
	_write(package, body)
	# Exercise the complete installation path, not just the staging helper.
	var session: Node = root.get_node("Session")
	var host := PolicyHost.new()
	session.use_host_for_tests(host)
	var owned := "11111111-2222-4333-8444-555555555555"
	var other := "66666666-7777-4888-8999-000000000000"
	var approval := {"success":true, "data":{"url":"https://example.invalid/lab.bin", "game_uid":owned, "checksum":digest, "filename":"lab.bin"}}
	session._scripted = {
		"get_library":{"success":true,"data":{"library":[{"game_uid":owned,"name":"Harbor"}]}},
		"get_game_overview":{"success":true,"data":{"price_cents":999}},
		"list_game_files":{"success":true,"data":{"files":[{"file_uid":"fresh", "downloadable":true, "build_id":"clean"}]}},
		"get_download":approval,
	}
	session.invalidate_library()
	host.signed_in = false
	check(not installs._prepare(owned, "fresh").get("ok"), "a package never signs anyone in")
	host.signed_in = true
	check(not installs._prepare(other, "fresh").get("ok"), "a package never grants a license")
	check(not installs._prepare(owned, "gone").get("ok"), "a package cannot restore a removed listing")
	var original_listing = session._scripted["list_game_files"]
	session._scripted["list_game_files"] = {"success":false, "error":{"message":"proxy https://example.invalid/?private"}}
	var issue := str(installs._prepare(owned, "fresh").get("error", ""))
	check(issue.contains("proxy") and not issue.contains("private"), "failed listing explains the network problem without the private URL")
	check(installs.listing_failure_text({"files":[]}) == "", "successful empty listing stays distinct")
	check(installs.listing_failure_text({}).contains("connection"), "missing response is not an empty game")
	check(installs.listing_failure_text({"files":null}).contains("connection"), "malformed response cannot supply a game")
	session._scripted["list_game_files"] = original_listing
	session._scripted["get_download"] = {"success":false, "error":{"message":"tls error https://example.invalid/?private"}}
	issue = str(installs._prepare(owned, "fresh").get("error", ""))
	check(issue.contains("certificate") and not issue.contains("private"), "failed authorization cannot expose its URL or open a staged copy")
	session._scripted["get_download"] = {"success":false, "error":{"message":"Still scanning"}}
	check(str(installs._prepare(owned, "fresh").get("error", "")).contains("scan to finish"), "pending scan cannot use a local package")
	session._scripted["get_download"] = approval
	# Run the real install loop with deterministic transport failures and no staged file.
	LabPolicy.use_for_tests({"shared_computer":true})
	# Load after the autoloads are ready. The parent script uses Session.
	var transfer: Node = load("res://tests/fixtures/queued_download.gd").new()
	root.add_child(transfer)
	transfer.replies = [408, 503, 403]
	var failed: Dictionary = await transfer.install_file(owned, "fresh")
	check(transfer.attempts == 3 and str(failed.get("error", "")).contains("403"), "retry two transient failures and show the final status")
	check(not transfer.had_stale_file and not FileAccess.file_exists(transfer.partial), "clean up partial files between retries and on failure")
	check(not transfer.install_in_progress(), "release the install slot after failure")
	transfer.replies = [407]
	failed = await transfer.install_file(owned, "fresh")
	check(transfer.attempts == 4 and str(failed.get("error", "")).contains("proxy"), "do not replay a blocked proxy request")
	transfer.replies = [503, 503, 503, 503]
	failed = await transfer.install_file(owned, "fresh")
	check(transfer.attempts == 7 and transfer.replies.size() == 1, "at most three attempts during an outage")
	create_timer(0.05).timeout.connect(transfer.cancel_download.bind(owned))
	failed = await transfer.install_file(owned, "fresh")
	check(transfer.attempts == 8 and bool(failed.get("cancelled", false)), "cancelling during the backoff stops the next attempt")
	check(not transfer.install_in_progress() and not FileAccess.file_exists(transfer.partial), "cancel clears the claim and partial file")
	# The payment capability does not revoke ownership or block free downloads.
	# Feed inert bytes through the ordinary download and checksum path.
	var restricted := {"payments_disabled": true, "price_cents": 999}
	session._scripted["get_game_overview"] = {"success": true, "data": {"asset": restricted}}
	session._host_log.clear()
	transfer.content = body
	transfer.replies = [200, 200]
	var paid: Dictionary = await transfer.install_file(other, "fresh")
	check(not paid.get("ok") and transfer.replies.size() == 2 and not session._host_log.has("get_download"), "unowned paid build cannot start a transfer")
	var entitled: Dictionary = await transfer.install_file(owned, "fresh")
	check(entitled.get("ok") and FileAccess.get_file_as_string(entitled.path) == body, "existing library access survives a payment restriction")
	transfer.uninstall(owned)
	restricted["price_cents"] = 0
	approval.data.game_uid = other
	var free: Dictionary = await transfer.install_file(other, "fresh")
	check(free.get("ok") and FileAccess.get_file_as_string(free.path) == body, "a free class build downloads without a library entitlement")
	check(transfer.replies.is_empty() and session._host_log.count("get_download") == 2, "both permitted files need fresh download approval")
	print("Verified two authorised fixture downloads and one denied transfer")
	transfer.uninstall(other)
	session._free_games.erase(other)
	approval.data.game_uid = owned
	transfer.free()
	LabPolicy.use_for_tests(policy.options)
	var installed: Dictionary = await installs.install_file(owned, "fresh")
	check(bool(installed.get("ok")) and FileAccess.get_file_as_string(str(installed.get("path", ""))) == body, "signed-in account installs the authorized package without a network transfer")
	installs.uninstall(owned)
	session._scripted.clear()
	session.invalidate_library()
	session.use_host_for_tests(null)
	host.free()
	for game in ["lab-a", "lab-b"]:
		var dest: String = installs.game_dir(game).path_join("example.bin")
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		var part := dest + ".part"
		var prepared := {"game_uid":game, "dest":dest, "checksum":"sha256:" + digest}
		var fetched: Dictionary = await installs._lab_package(prepared, part)
		check(fetched.is_empty() and not FileAccess.file_exists(part), "no fresh authorization means no cache")
		prepared["lab_eligible"] = true
		prepared["overlay"] = true
		fetched = await installs._lab_package(prepared, part)
		check(fetched.is_empty(), "overlays use the normal download")
		prepared.erase("overlay")
		fetched = await installs._lab_package(prepared, part)
		check(fetched.get("sha256") == digest and fetched.get("part") == part, "verified private staging copy")
		var result: Dictionary = installs._store(prepared, fetched)
		check(result.get("ok", false) and FileAccess.get_file_as_string(dest) == body, "install the verified local copy")
		installs.uninstall(game)
		check(FileAccess.get_file_as_string(package) == body, "a student's uninstall cannot remove the shared source")
	var game := "lab-c"
	var dest: String = installs.game_dir(game).path_join("example.bin")
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var part := dest + ".part"
	var prepared := {"game_uid":game, "dest":dest, "checksum":digest, "lab_eligible":true}
	_write(package, "changed")
	var bad: Dictionary = await installs._lab_package(prepared, part)
	check(bad.is_empty() and not FileAccess.file_exists(part), "corrupt package never installs")
	installs._free_override = 1
	var space: Dictionary = await installs._lab_package(prepared, part)
	check("Not enough" in str(space.get("error", "")), "free space check is preserved")
	installs._free_override = -1
	installs.cancel_download(game)
	var cancelled: Dictionary = await installs._lab_package(prepared, part)
	check(cancelled.get("cancelled", false) and not FileAccess.file_exists(part), "local staging can be cancelled")
	installs._release_install(game)
	DirAccess.remove_absolute(package)
	bad = await installs._lab_package(prepared, part)
	check(bad.is_empty(), "missing package uses the normal download")
	installs.uninstall(game)
	LabPolicy.reset_for_tests()

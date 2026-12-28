extends SceneTree
## The account switcher against a stand-in host: switching, adding, removing and the shared computer.
## No account of this computer is read and nothing reaches the network.

const LabPolicy := preload("res://scripts/lab_policy.gd")

var failed := false
var checks := 0
var session: Node
var main: Control
var host: Host


class Host:
	extends RefCounted
	signal login_url_ready(url: String)
	signal login_state_changed(state: int, error: String)
	var kept := {}
	var active := ""
	var keep := true
	var logins := 0
	var cancels := 0
	var all_out := 0

	func put(uid: String, username: String, ended := false) -> void:
		kept[uid] = {"uid": uid, "username": username, "display_name": "", "avatar_url": "", "needs_sign_in": ended}

	func is_authenticated() -> bool:
		return active != ""

	func get_profile() -> Dictionary:
		return kept[active] if active != "" else {}

	func get_user_settings() -> Dictionary:
		return {"success": true, "data": {}}

	func set_keep_accounts(on: bool) -> void:
		keep = on

	func get_accounts() -> Array:
		var out := []
		for uid in kept:
			var row: Dictionary = kept[uid].duplicate()
			row["active"] = uid == active
			if uid == active:
				out.push_front(row)
			elif keep:
				out.append(row)
		return out

	func switch_account(uid: String) -> Dictionary:
		if not kept.has(uid):
			return {"ok": false, "code": "unknown_account", "error": "This account is no longer on this computer. Add it again."}
		if kept[uid]["needs_sign_in"]:
			return {"ok": false, "code": "needs_sign_in", "error": "Sign in to this account again."}
		active = uid
		return {"ok": true}

	func remove_account(uid: String) -> Dictionary:
		kept.erase(uid)
		return {"ok": true}

	func logout() -> void:
		kept.erase(active)
		active = ""

	func logout_all() -> void:
		all_out += 1
		kept.clear()
		active = ""

	func start_login() -> void:
		logins += 1

	func cancel_login() -> void:
		cancels += 1

	func get_login_info() -> Dictionary:
		return {}

	func finish(uid: String, username: String) -> void:
		put(uid, username)
		active = uid
		login_state_changed.emit(4, "")


func _init() -> void:
	call_deferred("_run")


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failed = true
		push_error(message)


func settle() -> void:
	for i in 4:
		await process_frame


func _button(node: Node, text: String, nth := 0) -> Button:
	var found := node.find_children("*", "Button", true, false).filter(func (b: Button) -> bool: return b.text == text)
	return found[nth] if nth < found.size() else null


func _text(node: Node) -> String:
	var out := ""
	for label in node.find_children("*", "Label", true, false):
		out += (label as Label).text + "\n"
	return out


func _run() -> void:
	session = root.get_node("Session")
	var installs: Node = root.get_node("Installs")
	var confirm: Node = root.get_node("Confirm")
	var chats: Node = root.get_node("ChatStore")
	var data := OS.get_user_data_dir()
	LabPolicy.use_for_tests({"disable_chat": true}, data.path_join("accounts-choice"))
	session.use_library_cache_for_tests(data.path_join("accounts-library.json"))
	host = Host.new()
	host.put("a", "anna")
	host.put("b", "ben")
	host.put("c", "carl", true)
	host.active = "a"
	session.use_host_for_tests(host)
	host.login_state_changed.connect(session._on_login_state)
	host.login_url_ready.connect(session._on_login_url)
	session.profile = host.get_profile()
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()

	# The dialog lists everybody, marks the active one and offers the right action.
	check(main._account_button.visible and main._account_button.tooltip_text.begins_with("anna"), "the account picture names the active account")
	main._account_button.pressed.emit()
	var dialog: CanvasLayer = main._accounts
	check(dialog.visible and _text(dialog).contains("anna") and _text(dialog).contains("ben") and _text(dialog).contains("Signed out"), "every kept account is listed")
	check(_button(dialog, "Switch") != null and _button(dialog, "Switch", 1) == null and _button(dialog, "Sign in") != null, "an ended session asks to sign in")

	# Switching: nothing of the old account is left, and its saved chats stay on disk.
	session._titles = {"secret": "Private game"}
	session._purchase_keys = {"game": "key"}
	session._managed = {"game": true}
	session.write_library_cache({"library": [{"game_uid": "x", "name": "Anna's game"}]}, int(Time.get_unix_time_from_system()))
	chats.set_account("anna")
	chats.want_game("11111111-2222-4333-8444-555555555555")
	chats.flush()
	var chat_file: String = chats.file_for("anna")
	check(FileAccess.file_exists(chat_file), "the chat of the first account is saved")
	_button(dialog, "Switch").pressed.emit()
	await settle()
	check(host.active == "b" and session.profile["username"] == "ben", "the second account is active")
	check(main._page == "home" and not dialog.visible, "switching opens Home")
	check(main._account_button.tooltip_text.begins_with("ben"), "the picture follows the account")
	check(session._titles.is_empty() and session._purchase_keys.is_empty() and session._managed.is_empty() and not FileAccess.file_exists(session.library_cache_path()), "nothing of the first account is reused")
	check(chats.account() != "anna" and chats.wanted_games().is_empty() and FileAccess.file_exists(chat_file), "the first account's chat is closed and kept")

	# A running game keeps its account.
	installs._installing["g"] = true
	check(session.switch_account("a").contains("installation") and host.active == "b", "no switch during an installation")
	check(session.add_account() != "" and host.logins == 0, "no new sign-in during an installation")
	installs._installing.erase("g")
	installs._procs["g"] = OS.get_process_id()
	check(session.switch_account("a").contains("running game") and host.active == "b", "no switch while a game runs")
	installs._procs.erase("g")
	dialog.open()
	host.kept.erase("a")
	_button(dialog, "Switch").pressed.emit()
	await settle()
	check(dialog.visible and _text(dialog).contains("no longer on this computer") and host.active == "b", "a refused switch says why and changes nothing")

	# Adding: cancel goes back, the same person is told, and a new one takes over.
	_button(dialog, "Add an account").pressed.emit()
	await settle()
	check(host.logins == 1 and main._page == "login" and _text(main).contains("Add another account"), "adding opens the sign-in page")
	check(main._chrome_box.visible, "the navigation stays while adding")
	session.login_state = 3
	# The link would open in the browser of whoever runs this test.
	session._open_browser = false
	host.login_url_ready.emit("https://blazium.games/connect/test")
	await settle()
	check(_text(main).contains("Use another account"), "the page says what to choose in the browser")
	_button(main, "Cancel").pressed.emit()
	await settle()
	check(host.cancels == 1 and host.active == "b" and main._page == "home", "cancelling keeps the account and goes back")
	session.add_account()
	host.finish("b", "ben")
	await settle()
	check(host.active == "b" and main._status.text.contains("already signed in"), "the same account again is named")
	session.add_account()
	main._show("library", {})
	host.login_state_changed.emit(5, "The sign-in link expired. Try again.")
	await settle()
	check(main._page == "library" and session.is_authenticated(), "a link that ran out does not interrupt")
	session._titles = {"secret": "Private game"}
	session.add_account()
	host.finish("d", "dora")
	await settle()
	check(session.profile["username"] == "dora" and main._page == "home" and session._titles.is_empty(), "a new account takes over cleanly")
	check(session.accounts().size() == 3, "the one before stays in the list")

	# An ended session signs in again by name.
	check(session.switch_account("c") == "" and main._page == "login" and _text(main).contains("Sign in to carl again"), "an ended session opens its sign-in")
	session.cancel_login()
	await settle()

	# Five is the limit.
	host.put("e", "eve")
	host.put("f", "finn")
	dialog.open()
	check(_button(dialog, "Add an account").disabled and _text(dialog).contains("up to 5"), "a sixth account is refused")

	# Removing asks first.
	_button(dialog, "Remove").pressed.emit()
	check(confirm.is_pending() and session.accounts().size() == 5, "removing waits for a yes")
	confirm._accept()
	await settle()
	check(session.accounts().size() == 4 and not _button(dialog, "Add an account").disabled, "the account is gone and there is room")
	dialog.close()

	# Signing out leaves the others one press away.
	session.sign_out()
	await settle()
	check(main._page == "login" and not main._chrome_box.visible and _button(main, "Switch") != null, "the sign-in page offers the other accounts")
	_button(main, "Switch").pressed.emit()
	await settle()
	check(session.is_authenticated() and main._page == "home", "one press signs in to a kept account")

	# A shared computer keeps nobody.
	session.sign_out()
	await settle()
	var shared := main.find_child("SharedComputer", true, false) as CheckBox
	shared.button_pressed = true
	await settle()
	check(host.all_out == 1 and not host.keep and session.accounts().is_empty(), "choosing a shared computer signs everybody out")
	check(not session.accounts_supported() and not main._account_button.visible, "a shared computer has no switcher")
	LabPolicy.set_shared_choice(false)

	# A host without the switcher hides it.
	session.use_host_for_tests(RefCounted.new())
	check(not session.accounts_supported() and session.accounts().is_empty(), "an older host shows no switcher")
	session.use_host_for_tests(null)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(chat_file))
	main.queue_free()
	await process_frame
	print("Accounts: %d checks, %s" % [checks, "FAILED" if failed else "ok"])
	quit(1 if failed else 0)

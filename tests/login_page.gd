extends SceneTree
## The sign-in page draws what Session says, whatever the browser did. These checks build the real
## page and read the controls the person would see: the link in a field they can copy from, the
## short code, and the buttons for each moment of a sign-in.

const LINK := "https://blazium.games/connect/0b3a2c5e-1111-4222-8333-444455556666"
const LabPolicy := preload("res://scripts/lab_policy.gd")

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	var script: Script = load("res://scripts/main.gd")
	if script == null:
		push_error("main.gd does not load")
		quit(1)
		return
	var main: Control = script.new()
	root.add_child(main)
	await process_frame
	var session: Node = root.get_node("Session")
	session.use_host_for_tests(null)
	var marker := OS.get_user_data_dir().path_join("choice-test-%d" % Time.get_ticks_usec())
	LabPolicy.use_for_tests({}, marker)

	# No browser opened: the page says so and still holds the whole link.
	session.login_state = 3
	session.login_url = LINK
	session.login_code = "ABCD-EFGH"
	session.login_verification_url = "https://blazium.games/connect"
	session.login_expires_in = 600
	session.browser_opened = false
	session.login_error = ""
	main._show("login", {})
	var field := _find(main, "SignInLink") as LineEdit
	check(field != null and field.text == LINK and not field.editable, "the link sits in a read-only field the person can copy from")
	var code := _find(main, "SignInCode") as Label
	check(code != null and code.text == "ABCD-EFGH", "the short code is shown large")
	check(_has_text(main, "could not open your browser"), "the page says the browser did not open")
	check(_has_text(main, "https://blazium.games/connect and enter the code ABCD-EFGH"), "the page says where to type the code")
	check(_has_button(main, "Copy link") and _has_button(main, "Open again"), "copy and open-again are offered")
	check(_find(main, "SignInButton") != null and (_find(main, "SignInButton") as Button).text == "Get a new link", "a waiting sign-in offers a new link")
	check(_find(main, "SignInCancel") != null, "a waiting sign-in can be cancelled")
	check(_find(main, "SharedComputer") == null, "sharing cannot change while a link is in flight")

	# The browser opened: the same link is still there as a fallback.
	session.browser_opened = true
	main._show("login", {})
	check(_has_text(main, "Finish signing in in your browser"), "an opened browser says to finish there")
	check(_find(main, "SignInLink") != null, "the link stays on the page when the browser opened")

	# A failure shows the reason and Try again, and no stale link.
	session.login_state = 5
	session.login_url = ""
	session.login_code = ""
	session.login_error = "The sign-in link expired. Try again."
	main._show("login", {})
	check(_find(main, "SignInLink") == null and _find(main, "SignInCode") == null, "a failed sign-in shows no stale link or code")
	check(_has_text(main, "The sign-in link expired. Try again."), "a failed sign-in shows its reason")
	check((_find(main, "SignInButton") as Button).text == "Try again", "a failed sign-in offers Try again")
	check(_find(main, "SharedComputer") != null, "the choice is available before retrying")

	# Nothing yet: the idle page has the Sign in button.
	session.login_state = 0
	session.login_error = ""
	main._show("login", {})
	check((_find(main, "SignInButton") as Button).text == "Sign in" and _find(main, "SignInCancel") == null, "the idle page offers Sign in only")
	_check_shared_choice(main, session, marker)

	# The profile page offers Sign out.
	main._show("profile", {})
	check(_find(main, "SignOutButton") != null, "the profile page offers Sign out")

	if _failed:
		quit(1)
		return
	print("login page ok")
	quit(0)


func _check_shared_choice(main: Control, session: Node, marker: String) -> void:
	var option := _find(main, "SharedComputer") as CheckBox
	check(option != null and not option.disabled and not option.button_pressed, "personal mode is the default")
	if option == null:
		return
	var cache := marker + ".json"
	session.use_library_cache_for_tests(cache)
	session.write_library_cache({"library": []}, int(Time.get_unix_time_from_system()))
	check(FileAccess.file_exists(cache), "an offline library exists before opting in")
	session._titles["hidden"] = "Other account"
	session.pending_uri = "a game"
	option.button_pressed = true
	check(LabPolicy.shared_computer() and not LabPolicy.shared_by_admin(), "the player can opt in")
	check(not FileAccess.file_exists(cache), "opting in removes the old library cache")
	check(session._titles.is_empty() and session.pending_uri == "a game", "opting in clears old account data but keeps the new link")
	check(_has_text(main, "browser separately"), "the browser has its own session")
	# Reload the policy as a fresh process would, without changing the computer policy.
	LabPolicy.use_for_tests({"hide_store": true}, marker)
	check(LabPolicy.shared_computer() and LabPolicy.store_hidden(), "the choice survives restart alongside other IT options")
	main._show("login", {})
	option = _find(main, "SharedComputer") as CheckBox
	check(option != null and option.button_pressed, "a link retains the choice")
	if option != null:
		var extra := marker.path_join("unrelated")
		check(DirAccess.make_dir_absolute(extra) == OK, "simulate an unexpected folder inside the setting")
		option.button_pressed = false
		check(option.button_pressed and LabPolicy.shared_computer() and _has_text(main, "Could not turn off"), "a failed opt-out stays protected")
		check(DirAccess.dir_exists_absolute(extra), "turning off sharing never deletes unrelated files")
		DirAccess.remove_absolute(extra)
		option.button_pressed = false
	check(not LabPolicy.shared_computer() and not DirAccess.dir_exists_absolute(marker), "a player can turn their own choice off")
	check(LabPolicy.store_hidden() and session.pending_uri == "a game", "other settings and the pending link survive")
	session.pending_uri = ""
	LabPolicy.use_for_tests({"shared_computer": true}, marker)
	main._show("login", {})
	option = _find(main, "SharedComputer") as CheckBox
	check(option != null and option.button_pressed and option.disabled, "IT sharing is visible and locked")
	check(not LabPolicy.set_shared_choice(false) and LabPolicy.shared_computer(), "a local choice cannot defeat IT sharing")
	check(_has_text(main, "administrator"), "the player can see why the setting is locked")
	LabPolicy.use_for_tests({}, marker.path_join("missing-parent"))
	main._show("login", {})
	option = _find(main, "SharedComputer") as CheckBox
	if option != null:
		option.button_pressed = true
		check(not option.button_pressed and not LabPolicy.shared_computer(), "a failed write never claims success")
		check((_find(main, "SignInButton") as Button).disabled and _has_text(main, "Could not save"), "do not start an unprotected sign-in")
		main._show("login", {})
		check((_find(main, "SignInButton") as Button).disabled and _has_text(main, "Could not save"), "redrawing cannot lose the warning")
		session.start_login(false)
		check(session.login_state == 0, "a failed opt-in blocks other sign-in paths")
		DirAccess.make_dir_absolute(marker)
		option = _find(main, "SharedComputer") as CheckBox
		option.button_pressed = true
		check(not (_find(main, "SignInButton") as Button).disabled and LabPolicy.shared_computer(), "a successful retry restores sign-in")
		option.button_pressed = false
		DirAccess.remove_absolute(marker)
	session.forget_library_cache()
	LabPolicy.use_for_tests({})


func _find(node: Node, node_name: String) -> Node:
	return node.find_child(node_name, true, false)


func _has_button(node: Node, text: String) -> bool:
	for child in node.find_children("*", "Button", true, false):
		if (child as Button).text == text:
			return true
	return false


func _has_text(node: Node, needle: String) -> bool:
	for child in node.find_children("*", "Label", true, false):
		if (child as Label).text.find(needle) >= 0:
			return true
	return false

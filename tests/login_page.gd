extends SceneTree
## The sign-in page draws what Session says, whatever the browser did. These checks build the real
## page and read the controls the person would see: the link in a field they can copy from, the
## short code, and the buttons for each moment of a sign-in.

const LINK := "https://blazium.games/connect/0b3a2c5e-1111-4222-8333-444455556666"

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

	# Nothing yet: the idle page has the Sign in button.
	session.login_state = 0
	session.login_error = ""
	main._show("login", {})
	check((_find(main, "SignInButton") as Button).text == "Sign in" and _find(main, "SignInCancel") == null, "the idle page offers Sign in only")

	# The profile page offers Sign out.
	main._show("profile", {})
	check(_find(main, "SignOutButton") != null, "the profile page offers Sign out")

	if _failed:
		quit(1)
		return
	print("login page ok")
	quit(0)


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

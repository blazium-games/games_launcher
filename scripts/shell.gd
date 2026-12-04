extends Node
## Player windows. Links and tools call these methods; none of them spend money or send chat on their own.

signal navigate(page: String, extra: Dictionary)
signal flash(text: String)

var notice: String = ""
var pending_page: String = ""
var pending_extra: Dictionary = {}

var _friends: Window
var _chats: Window


func _ready() -> void:
	_friends = load("res://scenes/friends_window.tscn").instantiate()
	_chats = load("res://scenes/chat_window.tscn").instantiate()
	add_child(_friends)
	add_child(_chats)
	_friends.hide()
	_chats.hide()
	LauncherRemote.register_user_scheme()
	Session.signed_out.connect(_on_signed_out)


## Signing out closes Friends and Chat and forgets their contents. The next account starts clean.
func _on_signed_out() -> void:
	for win in [_friends, _chats]:
		if win != null:
			win.hide()
	if _friends != null and _friends.has_method("refresh"):
		_friends.refresh()
	if _chats != null and _chats.has_method("reset"):
		_chats.reset()


func chat_window() -> Node:
	return _chats


func show_notice(text: String) -> void:
	notice = text
	_go("notice", {"text": text})


## A short message above the page that is open. The page stays; the message clears on the next page.
func show_flash(text: String) -> void:
	flash.emit(text)


func show_login() -> void:
	_go("login", {})


func focus_window() -> void:
	var win := get_tree().root.get_window()
	if win != null:
		win.grab_focus()
	_go("home", {})


func show_page(name: String) -> void:
	_go(name, {})


func show_user(username: String) -> void:
	_go("user", {"username": username})


func show_search(query: String) -> void:
	_go("search", {"q": query})


func show_listing(uid: String, launch_if_owned: bool) -> void:
	_go("listing", {"uid": uid, "launch": launch_if_owned})


func install_game(uid: String, channel: String) -> void:
	_go("install", {"uid": uid, "channel": channel})


func confirm_install(uid: String, channel: String) -> void:
	_go("install_prompt", {"uid": uid, "channel": channel})


func show_checkout(uid: String) -> void:
	_go("checkout", {"uid": uid})


func show_play_card(uid: String) -> void:
	_go("play", {"uid": uid})


func show_review(uid: String) -> void:
	_go("review", {"uid": uid})


func show_bug(uid: String) -> void:
	_go("bug", {"uid": uid})


func show_redeem(code: String) -> void:
	_go("redeem", {"code": code})


## Where a helper window opens: beside the launcher on the same screen, never on another monitor and
## never off the usable area. Right of the launcher if it fits, else left, else centred on the screen.
static func window_spot(main_rect: Rect2i, size: Vector2i, usable: Rect2i) -> Vector2i:
	var gap := 12
	var x := main_rect.end.x + gap
	if x + size.x > usable.end.x:
		x = main_rect.position.x - size.x - gap
	if x < usable.position.x:
		x = usable.position.x + maxi(0, (usable.size.x - size.x) / 2)
	var y := clampi(main_rect.position.y, usable.position.y, maxi(usable.position.y, usable.end.y - size.y))
	return Vector2i(x, y)


## Shows a helper window. The first time it also puts it next to the launcher, and an open one is
## raised, un-minimised and focused.
func _reveal(win: Window) -> void:
	if not win.visible:
		var main := get_tree().root.get_window()
		var screen := main.current_screen
		var usable := DisplayServer.screen_get_usable_rect(screen)
		win.current_screen = screen
		win.size = Vector2i(mini(win.size.x, usable.size.x), mini(win.size.y, usable.size.y))
		win.position = window_spot(Rect2i(main.position, main.size), win.size, usable)
	win.show()
	if win.mode == Window.MODE_MINIMIZED:
		win.mode = Window.MODE_WINDOWED
	win.grab_focus()


func open_friends() -> void:
	_reveal(_friends)
	if _friends.has_method("refresh"):
		_friends.refresh()


func open_chat_friend(username: String) -> void:
	_reveal(_chats)
	if _chats.has_method("open_friend"):
		_chats.open_friend(username)


func open_chat_game(game_uid: String) -> void:
	_reveal(_chats)
	if _chats.has_method("open_game"):
		_chats.open_game(game_uid)


func poll_top_up(uid: String) -> void:
	_go("topup", {"uid": uid})


func _go(page: String, extra: Dictionary) -> void:
	pending_page = page
	pending_extra = extra
	navigate.emit(page, extra)

extends Control
## Player pages. A link opens a page; buying, topping up, and redeeming wait for confirm.

const Brand := preload("res://scripts/brand.gd")

var _status: Label
var _title: Label
var _notice: PanelContainer
var _scroll: ScrollContainer
var _body: VBoxContainer
var _nav: Dictionary = {}
var _actions: HFlowContainer
var _cards: Container
var _poll: Timer
var _poll_uid: String = ""
var _polls: int = 0
var _after_pay: Dictionary = {}
var _install_uid: String = ""
var _game_update_timer: Timer


func _ready() -> void:
	Brand.install(self)
	var backdrop := ColorRect.new()
	backdrop.color = Brand.BG
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 16)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(root)
	var chrome := _chrome()
	chrome.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	root.add_child(chrome)
	if Session.ui_preview_active():
		var sample := PanelContainer.new()
		sample.name = "PreviewBanner"
		sample.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		sample.theme_type_variation = "Notice"
		var sample_text := Brand.label("Sample data for layout preview. Not a signed-in account.", "Muted")
		sample.add_child(sample_text)
		root.add_child(sample)
	_title = Brand.label("", "PageTitle")
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title.custom_minimum_size = Vector2(0, 0)
	_title.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_title.visible = false
	root.add_child(_title)
	_notice = PanelContainer.new()
	_notice.theme_type_variation = "Notice"
	_notice.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_notice.visible = false
	_status = Brand.label("", "Body")
	_notice.add_child(_status)
	root.add_child(_notice)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.resized.connect(_fit_body)
	root.add_child(_scroll)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 14)
	_scroll.add_child(_body)
	_poll = Timer.new()
	_poll.wait_time = 3.0
	_poll.timeout.connect(_tick_top_up)
	add_child(_poll)
	Shell.navigate.connect(_show)
	Session.login_url_ready.connect(_on_login_url)
	Session.login_state_changed.connect(_on_login_state)
	IrcClient.status.connect(func (text: String) -> void:
		_note(text)
	)
	Installs.progress.connect(_on_install_progress)
	Session.authenticated.connect(func () -> void:
		_show("home", {})
		_offer_game_updates()
	)
	if Shell.pending_page != "":
		_show(Shell.pending_page, Shell.pending_extra)
	elif Session.is_authenticated():
		_show("home", {})
	else:
		_show("login", {})
	if LauncherUpdates:
		LauncherUpdates.status_changed.connect(func (message: String) -> void:
			_note(message)
		)
		if not Session.ui_preview_active():
			LauncherUpdates.check_and_prompt(false)
	_game_update_timer = Timer.new()
	_game_update_timer.wait_time = 1800.0
	_game_update_timer.timeout.connect(_offer_game_updates)
	add_child(_game_update_timer)
	_game_update_timer.start()
	call_deferred("_offer_game_updates")


func _chrome() -> Control:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 8)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.add_child(Brand.wordmark())
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 2)
	nav.alignment = BoxContainer.ALIGNMENT_CENTER
	for item in [["Home", "home"], ["Library", "library"], ["Wallet", "wallet"], ["Friends", "friends"], ["Profile", "profile"]]:
		var page := str(item[1])
		var button := Brand.button(str(item[0]), "NavLink")
		button.custom_minimum_size = Vector2(0, 36)
		button.pressed.connect(func () -> void:
			if page == "friends":
				Shell.open_friends()
			else:
				Shell.show_page(page)
		)
		button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		button.custom_minimum_size = Vector2(72, 36)
		button.add_theme_color_override("font_hover_color", Brand.TEXT)
		button.add_theme_color_override("font_pressed_color", Brand.TEXT)
		button.add_theme_color_override("font_focus_color", Brand.TEXT)
		button.add_theme_font_size_override("font_size", 14)
		_paint_nav(button, false)
		_nav[page] = button
		nav.add_child(button)
	bar.add_child(nav)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_child(spacer)
	wrap.add_child(bar)
	var rule := ColorRect.new()
	rule.color = Brand.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(rule)
	return wrap


func _fit_body() -> void:
	if _scroll == null or _body == null:
		return
	var width := _scroll.size.x
	if width > 0.0:
		_body.custom_minimum_size.x = width


func _set_title(text: String) -> void:
	if _title == null:
		return
	_title.text = text
	_title.visible = text.strip_edges() != ""


func _note(text: String) -> void:
	if _status == null:
		return
	_status.text = text
	if _notice != null:
		_notice.visible = text.strip_edges() != ""


func _paint_nav(button: Button, current: bool) -> void:
	button.add_theme_color_override("font_color", Brand.TEXT if current else Brand.MUTED)
	var chip := StyleBoxFlat.new()
	chip.bg_color = Color(0, 0, 0, 0)
	chip.content_margin_left = 10
	chip.content_margin_right = 10
	chip.content_margin_top = 8
	chip.content_margin_bottom = 6
	if current:
		chip.border_color = Brand.ACCENT_HI
		chip.border_width_bottom = 2
	button.add_theme_stylebox_override("normal", chip)
	button.add_theme_stylebox_override("hover", chip)
	button.add_theme_stylebox_override("pressed", chip)
	button.add_theme_stylebox_override("focus", chip)


func _mark_nav(page: String) -> void:
	for key in _nav.keys():
		_paint_nav(_nav[key], str(key) == page)


func _show(page: String, extra: Dictionary) -> void:
	_clear()
	_set_title("")
	_note("")
	_mark_nav(page)
	if _scroll != null:
		_scroll.scroll_vertical = 0
	call_deferred("_fit_body")
	match page:
		"notice":
			_note(str(extra.get("text", "")))
		"login":
			_login()
		"home":
			_home()
		"library":
			_library()
		"wallet":
			_wallet()
		"profile":
			_profile()
		"search":
			_search(str(extra.get("q", "")))
		"listing":
			_listing(str(extra.get("uid", "")), bool(extra.get("launch", false)))
		"user":
			_user(str(extra.get("username", "")))
		"install":
			_install(str(extra.get("uid", "")), str(extra.get("channel", "")))
		"install_prompt":
			_install_prompt(str(extra.get("uid", "")), str(extra.get("channel", "")))
		"checkout":
			_checkout(str(extra.get("uid", "")))
		"play":
			_play(str(extra.get("uid", "")))
		"review":
			_review(str(extra.get("uid", "")))
		"bug":
			_bug(str(extra.get("uid", "")))
		"redeem":
			_redeem(str(extra.get("code", "")))
		"topup":
			_watch_top_up(str(extra.get("uid", "")))
		_:
			_note(page)


func _on_login_url(url: String) -> void:
	if url.is_empty():
		return
	_show("login", {})
	_note("Continue in the browser")


func _on_login_state(state: int, error: String) -> void:
	if state == 4:
		return
	var text := Session.login_failure_text(state, error)
	if text == "":
		text = Session.login_error
	_show("login", {})
	if text != "":
		_note(text)


func _login() -> void:
	var heading := Session.login_heading()
	if heading == "Sign in with your Blazium account":
		heading = "Sign in\nwith your Blazium account"
	_set_title(heading)
	if Session.login_error != "":
		_note(Session.login_error)
	if Session.login_url != "":
		_body.add_child(_line(Session.login_url))
		_action("Copy link", func () -> void:
			DisplayServer.clipboard_set(Session.login_url)
			_note("Sign-in link copied")
		)
		_action("Open again", func () -> void:
			if not External.open(Session.login_url):
				_note("No browser opened. Copy the link and open it yourself.")
		)
	var label := "Try again" if Session.login_error != "" else "Sign in"
	_action(label, func () -> void:
		Session.login_error = ""
		Session.start_login()
		_note("Continue in the browser" if Session.login_url != "" else "Waiting for the browser")
	)


func _home() -> void:
	if not Session.is_authenticated():
		_login()
		return
	var shelves := [
		["featured", "Featured"],
		["new", "New"],
		["recently_updated", "Recently updated"],
		["made_with_blazium", "Made with Blazium"],
		["in_development", "In development"],
		["browser_playable", "Play in your browser"],
		["community", "From the community"],
		["tools_and_assets", "Tools, mods and assets"],
		["tonight", "Something for tonight"],
		["unheard_of", "Unheard of"],
	]
	for item in shelves:
		var shelf := Session.shelf(str(item[0]))
		var rows := _rows(shelf, ["games", "items"])
		if rows.is_empty():
			continue
		var block := VBoxContainer.new()
		block.add_theme_constant_override("separation", 8)
		block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		block.add_child(_heading(str(item[1])))
		var flow := VBoxContainer.new()
		flow.add_theme_constant_override("separation", 8)
		flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		block.add_child(flow)
		_cards = flow
		for row in rows:
			if row is Dictionary:
				Session.remember_owner(str(row.get("uid", row.get("game_uid", ""))), str(row.get("username", "")))
				_game_row(row)
		_cards = null
		_body.add_child(block)
	if _body.get_child_count() == 0:
		_body.add_child(Brand.label("Nothing to show right now.", "Muted"))


func _offer_game_updates() -> void:
	if _status == null or not Session.is_authenticated():
		return
	var count := Installs.pending_update_count()
	if count > 0:
		_note("%d game update(s) available" % count)


func _library() -> void:
	var count := 0
	if Session.is_authenticated():
		count = Installs.pending_update_count()
	_set_title("Library")
	if count > 0:
		_note("%d game update(s) available" % count)
	Session.invalidate_library()
	var body := Session.library()
	var offline := Session.offline_notice()
	if offline != "":
		_note(offline)
		_action("Retry", func () -> void:
			Session.invalidate_library()
			Shell.show_page("library")
		)
	if not Session.ok(body) and body.has("error"):
		_note(_err(body))
		_action("Retry", func () -> void:
			Session.invalidate_library()
			Shell.show_page("library")
		)
		return
	var seen := {}
	var any := false
	for row in _rows(body, ["library", "games"]):
		if row is Dictionary:
			seen[str(row.get("game_uid", ""))] = true
			any = true
			_owned_row(row)
	if Session.library_is_live():
		var revoked := false
		for uid in Installs.installed_game_uids():
			if bool(seen.get(uid, false)):
				continue
			if not revoked:
				_body.add_child(_heading("Installed, not owned"))
				revoked = true
			_revoked_row(uid)
			any = true
	if seen.is_empty() and not any:
		_body.add_child(Brand.label("No games in your library.", "Muted"))


func _wallet() -> void:
	Session.load_payment_options()
	_set_title("Wallet")
	var body := Session.wallet()
	var card := Brand.panel()
	var summary := VBoxContainer.new()
	summary.add_theme_constant_override("separation", 4)
	for row in Session.wallet_summary(body):
		summary.add_child(_line(row))
	card.add_child(summary)
	_body.add_child(card)
	var amount := SpinBox.new()
	amount.min_value = Session.top_up_min_cents()
	amount.max_value = Session.top_up_max_cents()
	amount.step = 100
	amount.value = mini(maxi(1000, Session.top_up_min_cents()), Session.top_up_max_cents())
	amount.custom_minimum_size = Vector2(180, 40)
	amount.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_body.add_child(amount)
	_action("Add funds", func () -> void:
		var cents := int(amount.value)
		if cents < Session.top_up_min_cents() or cents > Session.top_up_max_cents():
			_note(Session.top_up_refusal())
			return
		Confirm.ask("top_up", "Add funds?", Session.card_checkout_text(cents), func () -> void:
			_after_pay = {}
			var created := Session.create_top_up(cents)
			var url := str(created.get("checkout_url", ""))
			if url.is_empty():
				_note(_err(created))
				return
			External.open(url)
			_watch_top_up(str(created.get("top_up_uid", "")))
		)
	)


func _profile() -> void:
	var name := str(Session.profile.get("username", ""))
	_set_title(name if name != "" else "Profile")
	var card := Brand.panel()
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	for key in Session.profile.keys():
		if str(key).to_lower().find("jwt") >= 0 or str(key).to_lower().find("token") >= 0:
			continue
		rows.add_child(_line("%s: %s" % [key, Session.profile[key]]))
	if rows.get_child_count() > 0:
		card.add_child(rows)
		_body.add_child(card)
	_action("Check for updates", func () -> void:
		if LauncherUpdates:
			LauncherUpdates.check_and_prompt(true)
	)


func _search(query: String) -> void:
	_set_title("Search")
	var field := LineEdit.new()
	field.text = query
	field.placeholder_text = "Search"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.custom_minimum_size = Vector2(0, 40)
	_body.add_child(field)
	_action("Search", func () -> void:
		Shell.show_search(field.text)
	)
	var body := Session.search_games(query)
	var results := _rows(body, ["games", "items", "results"])
	if query.strip_edges() != "" and results.is_empty():
		_body.add_child(Brand.label("No results.", "Muted"))
		return
	var flow := VBoxContainer.new()
	flow.add_theme_constant_override("separation", 8)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(flow)
	_cards = flow
	for item in results:
		if item is Dictionary:
			_game_row(item)
	_cards = null


func _listing(uid: String, launch_if_owned: bool) -> void:
	var snap := Session.listing(uid)
	var body: Dictionary = snap.get("overview", {})
	Session.remember_owner(uid, str(_field(body, ["username", "developer"])))
	var name := str(_field(body, ["name"]))
	if name.is_empty():
		name = uid
	_set_title(name)
	var summary := str(_field(body, ["summary", "description", "tagline"]))
	if summary != "":
		_body.add_child(_line(summary))
	_body.add_child(_line("Price %s" % _money(_int_field(body, ["price_cents"]))))
	if bool(snap.get("owned", false)):
		_body.add_child(Brand.label("in your library", "Muted"))
	_editions(body)
	_changelog(uid, body, snap.get("changelog", {}))
	if bool(snap.get("owned", false)):
		if launch_if_owned and Installs.is_installed(uid):
			Installs.launch(uid)
		_action("Play", func () -> void:
			Shell.show_play_card(uid)
		)
		_action("Chat", func () -> void:
			Shell.open_chat_game(uid)
		)
	else:
		_action("Buy", func () -> void:
			Shell.show_checkout(uid)
		)
	if bool(snap.get("may_write", false)):
		_action("Review", func () -> void:
			Shell.show_review(uid)
		)
		_action("Report a bug", func () -> void:
			Shell.show_bug(uid)
		)


func _user(username: String) -> void:
	var body := Session.public_user(username)
	_set_title(username)
	var card := Brand.panel()
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 6)
	for key in body.keys():
		if key != "jwt":
			rows.add_child(_line("%s: %s" % [key, body[key]]))
	if rows.get_child_count() > 0:
		card.add_child(rows)
		_body.add_child(card)


func _install(uid: String, channel: String) -> void:
	_set_title("Installing")
	_install_uid = uid
	if not Session.owns(uid):
		_note("Buy this game before installing")
		_action("Buy", func () -> void:
			Shell.show_checkout(uid)
		)
		return
	if Session.ui_preview_active():
		_note("Downloading %s / %s" % [_bytes(4 * 1024 * 1024), _bytes(80 * 1024 * 1024)])
		return
	var file_uid := Installs.pick_file(uid, channel)
	if file_uid.is_empty():
		var listing := Session.files(uid)
		_note(Installs.channel_missing_text(channel, listing.get("files", []), Installs.os_name()))
		return
	var result: Dictionary = await Installs.install_file_with_progress(uid, file_uid)
	if result.has("error"):
		_note(_err(result))
	else:
		_note(str(result.get("status", "Install failed")))


func _install_prompt(uid: String, channel: String) -> void:
	var title := Session.display_name(Session.game_title(uid), uid)
	var chosen := channel.strip_edges().to_lower()
	if chosen == "":
		chosen = "stable"
	_set_title("Install %s (%s)?" % [title, chosen])
	_body.add_child(_line("This downloads %s on the %s channel." % [title, chosen]))
	var mod := Installs.mod_plan(Session.files(uid))
	if bool(mod.get("mod", false)):
		var parent_uid := str(mod.get("parent_uid", ""))
		var parent_title := Session.display_name(Session.game_title(parent_uid), parent_uid)
		_body.add_child(_line("This is a mod for %s (%s)." % [parent_title, parent_uid]))
		if mod.has("error"):
			_body.add_child(_line(str(mod["error"])))
			return
		_body.add_child(_line("It adds files to %s" % str(mod.get("target", ""))))
	_action("Install", func () -> void:
		Shell.install_game(uid, channel)
	)


func _on_install_progress(game_uid: String, received: int, total: int) -> void:
	if game_uid != _install_uid:
		return
	if total > 0:
		_note("Downloading %s / %s" % [_bytes(received), _bytes(total)])
	else:
		_note("Downloading %s" % _bytes(received))


func _checkout(uid: String) -> void:
	_set_title("Checkout")
	_pay_panel(uid)


func _play(uid: String) -> void:
	_set_title("Play")
	if Session.owns(uid):
		_body.add_child(_line("Status: %s" % Installs.status(uid)))
		var offer := Installs.offer_for(uid)
		if not offer.is_empty():
			_action("Update", func () -> void:
				Shell.install_game(uid, str(offer.get("channel", "stable")))
			)
		_action("Install", func () -> void:
			Shell.install_game(uid, "")
		)
		_action("Launch", func () -> void:
			var result := Installs.launch(uid)
			if result.has("error"):
				_note(_err(result))
			else:
				_note(str(result.get("status", "")))
		)
		_action("Chat", func () -> void:
			Shell.open_chat_game(uid)
		)
	else:
		_pay_panel(uid)


func _review(uid: String) -> void:
	_set_title("Review")
	var enjoyed := CheckBox.new()
	enjoyed.text = "I enjoyed it"
	var friends := CheckBox.new()
	friends.text = "I would play with friends"
	var quality := SpinBox.new()
	quality.min_value = 1
	quality.max_value = 5
	quality.value = 5
	quality.custom_minimum_size = Vector2(120, 40)
	quality.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var text := TextEdit.new()
	text.placeholder_text = "Review"
	text.custom_minimum_size = Vector2(0, 120)
	_body.add_child(enjoyed)
	_body.add_child(friends)
	_body.add_child(quality)
	_body.add_child(text)
	_action("Publish review", func () -> void:
		var result := Session.write_review(uid, enjoyed.button_pressed, int(quality.value), friends.button_pressed, text.text)
		_note("Review saved" if Session.ok(result) else _err(result))
	)


func _bug(uid: String) -> void:
	_set_title("Bug report")
	var text := TextEdit.new()
	text.placeholder_text = "What happened?"
	text.custom_minimum_size = Vector2(0, 120)
	_body.add_child(text)
	_action("Send report", func () -> void:
		var result := Session.report_bug(uid, text.text)
		_note("Report sent" if Session.ok(result) else _err(result))
	)


func _redeem(code: String) -> void:
	_set_title("Redeem a key")
	var field := LineEdit.new()
	field.text = code
	field.placeholder_text = "Code"
	_body.add_child(field)
	_action("Redeem", func () -> void:
		var value := field.text.strip_edges()
		Confirm.ask("redeem", "Redeem this key?", value, func () -> void:
			var result := Session.redeem(value)
			_note("Redeemed" if Session.ok(result) else _err(result))
		)
	)


func _watch_top_up(uid: String) -> void:
	_poll_uid = uid
	_polls = 0
	_set_title("Waiting for the payment")
	if uid.is_empty():
		_note("No payment to watch")
		return
	_poll.start()
	_tick_top_up()


func _tick_top_up() -> void:
	if _poll_uid.is_empty():
		_poll.stop()
		return
	_polls += 1
	var body := Session.top_up(_poll_uid)
	var state := str(body.get("status", ""))
	_note("Payment %s" % state)
	if state == "paid" and not _after_pay.is_empty() and not bool(_after_pay.get("bought", false)):
		var game := str(_after_pay.get("game", ""))
		if str(_after_pay.get("idem", "")).is_empty():
			_after_pay["idem"] = Session.purchase_key(game, str(_after_pay.get("kind", "purchase")), int(_after_pay.get("total", 0)))
		var result := Session.purchase(game, str(_after_pay.get("kind", "purchase")), int(_after_pay.get("amount", 0)), int(_after_pay.get("total", 0)), str(_after_pay.get("idem", "")))
		if Session.ok(result):
			_after_pay["bought"] = true
			Session.clear_purchase_key(game, str(_after_pay.get("kind", "purchase")), int(_after_pay.get("total", 0)))
		else:
			_note(_err(result))
			_poll.stop()
			_poll_uid = ""
			return
	var game_uid := str(_after_pay.get("game", ""))
	var bought := bool(_after_pay.get("bought", false))
	var settled := state == "paid" and (_after_pay.is_empty() or Session.owns(game_uid) or (str(_after_pay.get("kind", "")) == "donation" and bought))
	if Session.top_up_poll_action(_polls, settled) == "wait":
		_note("Still waiting for payment")
		return
	if settled:
		_poll.stop()
		_poll_uid = ""
		if game_uid != "":
			Session.invalidate_library()
			Session.library()
		if game_uid != "" and Session.owns(game_uid):
			_after_pay = {}
			Shell.show_page("library")
		elif state == "paid":
			_after_pay = {}


func _pay_panel(uid: String) -> void:
	var body := Session.overview(uid)
	if not Session.can_show_purchase(body):
		_body.add_child(_line("Could not load this game."))
		return
	var price := _int_field(body, ["price_cents"])
	var donations := _bool_field(body, ["donations_enabled"])
	if price > 0:
		_quote_actions(uid, "purchase", 0, "Buy this game?", "This spends wallet balance.")
	elif not donations:
		_body.add_child(_line("This game is free."))
	if donations:
		var amount := SpinBox.new()
		amount.min_value = 100
		amount.max_value = 50000
		amount.step = 100
		amount.value = 500
		amount.custom_minimum_size = Vector2(180, 40)
		amount.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_body.add_child(amount)
		_action("Quote donation", func () -> void:
			_quote_actions(uid, "donation", int(amount.value), "Donate?", "This spends wallet balance and is not refundable.")
		)


func _quote_actions(uid: String, kind: String, amount: int, title: String, detail: String) -> void:
	var quoted := Session.quote(uid, kind, amount)
	if quoted.has("error"):
		_body.add_child(_line(_err(quoted)))
		return
	var price := int(quoted.get("price_cents", amount))
	var total := int(quoted.get("total_cents", price))
	var key := Session.purchase_key(uid, kind, total)
	var scope := Session.purchase_scope(uid, kind, total)
	_body.add_child(_line("Total %s" % _money(total)))
	_action("Pay with balance", func () -> void:
		var named := "%s. %s" % [Session.display_name(Session.game_title(uid), uid), detail]
		Confirm.ask(kind, named, Session.purchase_confirm_text(total, named), func () -> void:
			if not Session.begin_purchase(scope):
				_note("Payment already in progress")
				return
			var result := Session.purchase(uid, kind, price, total, key)
			Session.end_purchase(scope)
			if Session.ok(result):
				Session.clear_purchase_key(uid, kind, total)
				Session.invalidate_library()
				if kind == "purchase" and Session.owns(uid):
					Shell.show_page("library")
				else:
					_note("Donation sent" if kind == "donation" else "Purchased")
			else:
				_note(_err(result))
		)
	)
	_action("Pay by card", func () -> void:
		Session.load_payment_options()
		var wallet := Session.wallet()
		var balance := int(wallet.get("available_cents", wallet.get("balance_cents", 0)))
		var cents := Session.card_top_up_cents(total, balance, Session.top_up_max_cents(), Session.top_up_min_cents())
		if cents < 0:
			_note(Session.top_up_refusal())
			return
		if cents == 0:
			_note("Wallet balance already covers this total")
			return
		var charge := "%s %s" % [Session.purchase_confirm_text(total, "This opens the live Checkout page."), Session.card_checkout_text(cents)]
		Confirm.ask("top_up", title, charge, func () -> void:
			var created := Session.create_top_up(cents)
			var url := str(created.get("checkout_url", ""))
			if url.is_empty():
				_note(_err(created))
				return
			_after_pay = {"game": uid, "kind": kind, "amount": price, "total": total, "bought": false, "idem": key}
			External.open(url)
			_watch_top_up(str(created.get("top_up_uid", "")))
		)
	)


func _editions(body: Dictionary) -> void:
	var skus = _field(body, ["skus", "editions"])
	if not (skus is Array) or (skus as Array).is_empty():
		return
	_body.add_child(_heading("Editions"))
	for sku in skus:
		if sku is Dictionary:
			_body.add_child(_line("%s — %s" % [str(sku.get("name", "")), _money(int(sku.get("price_cents", 0)))]))


func _changelog(uid: String, body: Dictionary, log: Dictionary = {}) -> void:
	if log.is_empty():
		log = Session.changelog(uid)
	var rows = log.get("changelogs", [])
	if not (rows is Array) or (rows as Array).is_empty():
		var latest = _field(body, ["latest_changelog", "changelog"])
		if latest is Dictionary:
			rows = [latest]
		elif latest is Array:
			rows = latest
	if not (rows is Array) or (rows as Array).is_empty():
		return
	_body.add_child(_heading("Changelog"))
	for entry in rows:
		if entry is Dictionary:
			_body.add_child(_line("%s — %s" % [str(entry.get("title", "")), str(entry.get("description", entry.get("created_at", "")))]))


func _int_field(body: Dictionary, keys: Array) -> int:
	var value: Variant = _field(body, keys)
	if value == null or str(value).is_empty():
		return 0
	return int(value)


func _bool_field(body: Dictionary, keys: Array) -> bool:
	var value: Variant = _field(body, keys)
	if value == null:
		return false
	return bool(value)


func _field(body: Dictionary, keys: Array) -> Variant:
	return _find_field(body, keys)


func _find_field(node: Variant, keys: Array) -> Variant:
	if node is Dictionary:
		for key in keys:
			if node.has(key) and node[key] != null:
				return node[key]
		for nest in ["asset", "game", "overview", "data"]:
			if node.get(nest) is Dictionary:
				var inner: Variant = _find_field(node[nest], keys)
				if inner != null:
					return inner
	return null


func _money(cents: int) -> String:
	return Session.format_cents(cents)


func _bytes(n: int) -> String:
	if n < 1024:
		return "%s B" % n
	return "%s KB" % (n / 1024)


func _game_row(row: Dictionary) -> void:
	var uid := str(row.get("game_uid", row.get("uid", row.get("id", ""))))
	var name := str(row.get("name", uid))
	var button := Brand.button(name, "CardButton")
	button.pressed.connect(func () -> void:
		Shell.show_listing(uid, false)
	)
	var parent: Node = _cards if _cards != null else _body
	parent.add_child(button)


func _owned_row(row: Dictionary) -> void:
	var uid := str(row.get("game_uid", ""))
	var name := str(row.get("name", uid))
	var card := Brand.panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var title := Brand.label("%s — %s" % [name, Installs.status(uid)], "Section")
	title.add_theme_font_size_override("font_size", 16)
	box.add_child(title)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	actions.add_child(_press("Play", "PrimaryButton", func () -> void:
		Shell.show_play_card(uid)
	))
	var offer := Installs.offer_for(uid)
	if not offer.is_empty():
		var update_channel := str(offer.get("channel", "stable"))
		actions.add_child(_press("Update", "Button", func () -> void:
			Shell.install_game(uid, update_channel)
		))
	actions.add_child(_press("Uninstall", "DangerButton", func () -> void:
		_confirm_uninstall(uid, name)
	))
	box.add_child(actions)
	card.add_child(box)
	_body.add_child(card)


func _confirm_uninstall(uid: String, name: String) -> void:
	if Installs.install_in_progress(uid):
		_note("Wait for the install to finish")
		return
	var running := Installs.is_running(uid)
	Confirm.ask("uninstall", "Uninstall?", Installs.uninstall_prompt(name, running), func () -> void:
		var result := Installs.uninstall(uid, true)
		if not bool(result.get("ok", false)):
			_note(_err(result))
			return
		Shell.show_page("library")
	)


func _revoked_row(uid: String) -> void:
	var title := str(Installs.read_record(uid).get("title", ""))
	if title == "":
		title = Session.game_title(uid)
	var name := Session.display_name(title, uid)
	var card := Brand.panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.add_child(Brand.label("%s — installed, license revoked" % name, "Body"))
	box.add_child(_press("Uninstall", "DangerButton", func () -> void:
		_confirm_uninstall(uid, name)
	))
	card.add_child(box)
	_body.add_child(card)


func _heading(text: String) -> Label:
	return Brand.label(text, "Section")


func _kind(text: String) -> String:
	match text:
		"Uninstall":
			return "DangerButton"
		"Play", "Buy", "Install", "Launch", "Add funds", "Search", "Sign in", "Try again", "Publish review", "Send report", "Redeem", "Pay with balance", "Pay by card":
			return "PrimaryButton"
		_:
			return "Button"


func _press(text: String, variation: String, action: Callable) -> Button:
	var button := Brand.button(text, variation)
	button.pressed.connect(action)
	return button


func _action(text: String, action: Callable) -> void:
	if _actions == null or not is_instance_valid(_actions):
		_actions = HFlowContainer.new()
		_actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_body.add_child(_actions)
	_actions.add_child(_press(text, _kind(text), action))


func _line(text: String) -> Label:
	return Brand.label(text, "Body")


func _clear() -> void:
	_actions = null
	_cards = null
	for child in _body.get_children():
		_body.remove_child(child)
		child.free()


func _rows(body: Dictionary, keys: Array) -> Array:
	for key in keys:
		if body.get(key) is Array:
			return body[key]
	return []


func _err(result: Dictionary) -> String:
	var err = result.get("error", {})
	if err is Dictionary:
		return str(err.get("message", "Request failed"))
	return str(result.get("error", "Request failed"))

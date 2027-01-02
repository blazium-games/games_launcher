extends Control
## Player pages. A link opens a page; buying, topping up, and redeeming wait for confirm.

const JamRoster := preload("res://scripts/jam_roster.gd")
const Brand := preload("res://scripts/brand.gd")
const StoreInfo := preload("res://scripts/store_info.gd")
const Browse := preload("res://scripts/browse.gd")
const Accounts := preload("res://scripts/accounts.gd")
const LabPolicy := preload("res://scripts/lab_policy.gd")
const CrashChoice := preload("res://scripts/crash_choice.gd")
const MOD_RISK := "A mod can run code. It can do everything that the game can do on this computer, such as reading and deleting files. Use only mods from people you trust."

var _jam_card: Dictionary = {}
var _jam_checked_until := 0
var _status: Label
var _title: Label
var _notice: PanelContainer
var _step_notice: PanelContainer
var _step_text: Label
var _scroll: ScrollContainer
var _pad: MarginContainer
var _body: VBoxContainer
var _chrome_box: Control
var _chat_button: Button
var _chat_state: Label
var _sample: Label
var _nav: Dictionary = {}
var _actions: HFlowContainer
var _action_host: Node
var _grids: Array = []
var _browse: Browse
var _accounts: Accounts
var _account_button: Button
var _return_to_browse := {}
var _compact := false
var _page: String = ""
var _poll: Timer
var _poll_uid: String = ""
var _polls: int = 0
var _after_pay: Dictionary = {}
var _install_uid: String = ""
var _game_update_timer: Timer


func _ready() -> void:
	if not Session.ui_preview_active():
		CrashChoice.at_start()
	Brand.install(self)
	var backdrop := ColorRect.new()
	backdrop.color = Brand.BG
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 14)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(root)
	_chrome_box = _chrome()
	_chrome_box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	root.add_child(_chrome_box)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.resized.connect(_fit_body)
	root.add_child(_scroll)
	_pad = MarginContainer.new()
	_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_pad)
	var stack := VBoxContainer.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.add_theme_constant_override("separation", 12)
	_pad.add_child(stack)
	_sample = Label.new()
	_sample.name = "PreviewBanner"
	_sample.text = ""
	_sample.theme_type_variation = "Muted"
	_sample.add_theme_font_size_override("font_size", 12)
	_sample.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_sample.visible = false
	stack.add_child(_sample)
	_title = Brand.label("", "PageTitle")
	_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title.custom_minimum_size = Vector2(0, 0)
	_title.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_title.visible = false
	stack.add_child(_title)
	_notice = PanelContainer.new()
	_notice.theme_type_variation = "Notice"
	_notice.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_notice.visible = false
	_status = Brand.label("", "Body")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.add_child(_status)
	stack.add_child(_notice)
	stack.add_child(_account_step_notice())
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 20)
	stack.add_child(_body)
	_poll = Timer.new()
	_poll.wait_time = 3.0
	_poll.timeout.connect(_tick_top_up)
	add_child(_poll)
	_accounts = Accounts.new()
	_accounts.name = "Accounts"
	add_child(_accounts)
	Shell.navigate.connect(_show)
	Shell.flash.connect(_note)
	Session.login_url_ready.connect(_on_login_url)
	Session.login_state_changed.connect(_on_login_state)
	Session.signed_out.connect(_on_signed_out)
	Session.account_step_changed.connect(_on_account_step)
	# Chat status (connected, reconnecting, login failed) belongs to the Chat window, not to the store pages.
	Installs.progress.connect(_on_install_progress)
	Installs.unpacking.connect(_on_unpacking)
	Session.authenticated.connect(func () -> void:
		_paint_account()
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
			# The sign-in page keeps its own heading; only a routine update-check message is held back.
			if _page == "login" and Session.is_routine_update_status(message):
				return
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
	# The computer can hide Home and Browse (the store), or Wallet.
	for item in LabPolicy.nav_items(LabPolicy.active()):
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
	_chat_state = Brand.label(IrcClient.state_text(), "Muted")
	_chat_state.add_theme_font_size_override("font_size", 12)
	_chat_state.clip_text = true
	_chat_state.custom_minimum_size = Vector2(0, 0)
	_chat_state.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_state.size_flags_stretch_ratio = 3.0
	_chat_state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bar.add_child(_chat_state)
	_chat_button = Brand.button("Chat", "NavLink")
	_chat_button.custom_minimum_size = Vector2(72, 36)
	_chat_button.add_theme_font_size_override("font_size", 14)
	_chat_button.pressed.connect(func () -> void:
		Shell.open_chat()
	)
	bar.add_child(_chat_button)
	_account_button = Brand.button("", "NavLink")
	_account_button.name = "AccountButton"
	_account_button.custom_minimum_size = Vector2(40, 40)
	_account_button.pressed.connect(func () -> void: _accounts.open())
	bar.add_child(_account_button)
	_paint_account()
	# With chat turned off there is no Chat button and no connection state to show.
	_chat_state.visible = not LabPolicy.chat_disabled()
	_chat_button.visible = not LabPolicy.chat_disabled()
	IrcClient.state_changed.connect(func (text: String) -> void:
		_chat_state.text = text
	)
	ChatStore.unread_changed.connect(_on_unread)
	_on_unread(ChatStore.total_unread())
	wrap.add_child(bar)
	var rule := ColorRect.new()
	rule.color = Brand.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(rule)
	return wrap


## The picture at the top right opens the account switcher. An older host has none.
func _paint_account() -> void:
	_account_button.visible = Session.accounts_supported()
	for child in _account_button.get_children():
		_account_button.remove_child(child)
		child.queue_free()
	var name := Session.text_of(Session.profile.get("username", ""))
	_account_button.tooltip_text = "Switch accounts" if name == "" else "%s: switch accounts" % name
	var picture := Accounts.avatar(name, Session.text_of(Session.profile.get("avatar_url", "")))
	picture.position = Vector2(4, 4)
	_account_button.add_child(picture)


func _on_unread(total: int) -> void:
	if _chat_button == null:
		return
	_chat_button.text = "Chat (%d)" % total if total > 0 else "Chat"
	_chat_button.tooltip_text = "%d unread" % total if total > 0 else "Open chat"


func _fit_body() -> void:
	if _scroll == null or _pad == null:
		return
	var avail := _scroll.size.x
	if avail <= 1.0:
		return
	var side := 24.0 if avail >= 720.0 else 16.0
	var gutter := 14.0
	var inner := avail - side * 2.0 - gutter
	if inner > 1120.0:
		var extra := (inner - 1120.0) * 0.5
		side += extra
		inner = 1120.0
	if inner < 240.0:
		return
	_pad.add_theme_constant_override("margin_left", int(side))
	_pad.add_theme_constant_override("margin_right", int(side + gutter))
	_pad.add_theme_constant_override("margin_top", 8)
	_pad.add_theme_constant_override("margin_bottom", 28)
	var cols := 1
	if inner >= 980.0:
		cols = 3
	elif inner >= 640.0:
		cols = 2
	for grid in _grids:
		if grid is GridContainer and is_instance_valid(grid):
			_balance_grid(grid as GridContainer, cols)


func _balance_grid(grid: GridContainer, cols: int) -> void:
	grid.columns = cols
	var cards: Array = []
	var spacers: Array = []
	for child in grid.get_children():
		if str(child.name).begins_with("ColSpacer"):
			spacers.append(child)
		else:
			cards.append(child)
	var need := 0
	if cols > 1 and not cards.is_empty():
		var remainder := cards.size() % cols
		if remainder != 0:
			need = cols - remainder
	if spacers.size() != need:
		for spacer in spacers:
			grid.remove_child(spacer)
			spacer.free()
		for _i in need:
			var spacer := Control.new()
			spacer.name = "ColSpacer"
			spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
			spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(spacer)
	for card in cards:
		if card is Control:
			var control := card as Control
			control.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _sync_frame(_page_name: String) -> void:
	var signed_out := not Session.is_authenticated()
	if _chrome_box != null:
		_chrome_box.visible = not signed_out
	if _sample != null:
		var show_banner := Session.ui_preview_active() and not signed_out
		_sample.visible = show_banner
		_sample.text = Session.preview_banner() if show_banner else ""
	if _title != null and signed_out:
		_title.visible = false


func _content_width() -> float:
	if _scroll == null:
		return 800.0
	return maxf(320.0, _scroll.size.x - 48.0)


func _updates_text(count: int) -> String:
	if count == 1:
		return "1 game update available"
	return "%d game updates available" % count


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


## Stays on every page until the step on the website is done. The launcher asks again by itself when
## its window gets the focus back.
func _account_step_notice() -> Control:
	_step_notice = PanelContainer.new()
	_step_notice.name = "AccountStep"
	_step_notice.theme_type_variation = "Notice"
	_step_notice.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_step_notice.add_child(box)
	_step_text = Brand.label(Session.account_step, "Body")
	_step_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_step_text)
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	row.add_child(_press("Open blazium.games", "PrimaryButton", func() -> void:
		if not External.open(Session.ACCOUNT_STEP_URL):
			_note("Open %s in your browser." % Session.ACCOUNT_STEP_URL)
	))
	row.add_child(_press("Check again", "", func() -> void:
		if not Session.check_account_step():
			_note("This step is not finished yet.")
	))
	box.add_child(row)
	_step_notice.visible = Session.account_step != ""
	return _step_notice


func _on_account_step(text: String) -> void:
	_step_text.text = text
	_step_notice.visible = text != ""
	# These pages were drawn from refused calls. Other pages keep what the person typed.
	if text == "" and _page in ["home", "library", "wallet"] and Session.is_authenticated():
		_show(_page, {})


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
	if _browse != null:
		_compact = _browse.compact
		if page == "listing":
			_return_to_browse = _browse.snapshot()
		_browse = null
	if page != "listing" and not (page == "search" and extra.get("resume", false)):
		_return_to_browse = {}
	_clear()
	var policy := LabPolicy.active()
	if page == "home":
		page = LabPolicy.home_page(policy)
	var blocked := LabPolicy.page_block(policy, page)
	if blocked != "":
		extra = {"text": blocked}
		page = "notice"
	_page = page
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL if page == "login" else Control.SIZE_FILL
	_set_title("")
	_note("")
	_sync_frame(page)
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
		"jam":
			_jam_article()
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
	if _page == "login":
		_show("login", {})


func _on_login_state(state: int, error: String) -> void:
	if state == 4:
		return
	# A failure shows the sign-in page wherever the person is. Progress only redraws the page they
	# are already on, so the link, the code and the buttons always match what the host is doing.
	var failed := Session.login_failure_text(state, error) != "" or Session.login_error != ""
	if Session.is_authenticated():
		# Adding an account was cancelled, or its link ran out while the person did something else.
		if failed and _page != "login":
			Session.cancel_login()
			return
		if state == 0 and _page == "login":
			_show("home", {})
			return
	if _page == "login" or failed:
		_show("login", {})


func _on_signed_out() -> void:
	# The timer and these fields belong to the window, which survives account changes.
	_poll.stop()
	_poll_uid = ""
	_polls = 0
	_after_pay = {}
	_install_uid = ""
	_show("login", {})


## The sign-in page draws Session.current_login_view() and nothing else. The link is a read-only
## field the person can select and copy, so a launcher that cannot open a browser still gets them in.
func _login() -> void:
	var stage := Control.new()
	stage.custom_minimum_size = Vector2(0, 520)
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var glow := TextureRect.new()
	glow.set_anchors_preset(Control.PRESET_CENTER)
	glow.offset_left = -300
	glow.offset_top = -260
	glow.offset_right = 300
	glow.offset_bottom = 240
	glow.texture = Brand.glow_texture()
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(glow)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	var card := Brand.panel()
	card.custom_minimum_size = Vector2(400, 0)
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 10)
	card.add_child(box)
	var mark := TextureRect.new()
	mark.texture = Brand._svg(Brand.MARK, 72)
	mark.custom_minimum_size = Vector2(54, 72)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(mark)
	var brand := Brand.label("Blazium Games", "Wordmark")
	brand.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	brand.autowrap_mode = TextServer.AUTOWRAP_OFF
	brand.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(brand)
	var view := Session.current_login_view()
	var heading := str(view["heading"])
	if heading == "Sign in with your Blazium account":
		stage.custom_minimum_size.y = 420
		var first := Brand.label("Sign in", "PageTitle")
		first.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		first.autowrap_mode = TextServer.AUTOWRAP_OFF
		first.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(first)
		var second := Brand.label("with your Blazium Games account", "Body")
		second.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		second.autowrap_mode = TextServer.AUTOWRAP_OFF
		second.add_theme_font_size_override("font_size", 18)
		second.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(second)
	else:
		var line := Brand.label(heading, "Section")
		line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.custom_minimum_size = Vector2(320, 0)
		box.add_child(line)
	for text in view["lines"]:
		var says := Brand.label(str(text), "Muted")
		says.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		says.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		says.custom_minimum_size = Vector2(340, 0)
		box.add_child(says)
	var link := str(view["link"])
	if link != "":
		var field := LineEdit.new()
		field.text = link
		field.editable = false
		field.select_all_on_focus = true
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.custom_minimum_size = Vector2(340, 40)
		field.name = "SignInLink"
		box.add_child(field)
		var links := HBoxContainer.new()
		links.alignment = BoxContainer.ALIGNMENT_CENTER
		links.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		links.add_theme_constant_override("separation", 8)
		links.add_child(_press("Copy link", "Button", func () -> void:
			DisplayServer.clipboard_set(link)
			_note_on_card(box, "Sign-in link copied")
		))
		links.add_child(_press("Open again", "Button", func () -> void:
			if External.open(link):
				Session.browser_opened = true
				_note_on_card(box, "Opened in your browser")
			else:
				_note_on_card(box, "No browser opened. Copy the link and open it yourself.")
		))
		box.add_child(links)
	var short_code := str(view["code"])
	if short_code != "":
		var big := Brand.label(short_code, "PageTitle")
		big.name = "SignInCode"
		big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		big.autowrap_mode = TextServer.AUTOWRAP_OFF
		big.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(big)
	if not bool(view["cancel"]) and not Session.is_authenticated() and not Session.accounts().is_empty():
		var kept := Accounts.rows(func (problem: String) -> void:
			if _page == "login" and not Session.is_authenticated():
				_show("login", {})
			if problem != "":
				_note(problem)
		)
		kept.custom_minimum_size = Vector2(380, 0)
		box.add_child(kept)
	var sign_row := HBoxContainer.new()
	sign_row.alignment = BoxContainer.ALIGNMENT_CENTER
	sign_row.add_theme_constant_override("separation", 8)
	var label := str(view["button"])
	if label != "":
		var go := _press(label, "PrimaryButton", func () -> void:
			Session.start_login()
			_show("login", {})
		)
		go.name = "SignInButton"
		if not bool(view["cancel"]) and not Session.is_authenticated():
			var crashes := CrashChoice.option(340)
			_shared_computer_option(box, go, crashes)
			box.add_child(crashes)
		sign_row.add_child(go)
	if bool(view["cancel"]):
		var stop := _press("Cancel", "Button", func () -> void:
			Session.cancel_login()
		)
		stop.name = "SignInCancel"
		sign_row.add_child(stop)
	if sign_row.get_child_count() > 0:
		box.add_child(sign_row)
	center.add_child(card)
	stage.add_child(center)
	_body.add_child(stage)


func _shared_computer_option(box: VBoxContainer, sign_in: Button, crashes: VBoxContainer) -> void:
	var managed := LabPolicy.shared_by_admin()
	var option := CheckBox.new()
	option.name = "SharedComputer"
	option.text = "This is a shared computer"
	option.button_pressed = LabPolicy.shared_computer()
	option.disabled = managed
	option.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(option)
	var hint := Brand.label(_shared_hint(managed, option.button_pressed), "Muted")
	hint.name = "SharedComputerHint"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(340, 0)
	box.add_child(hint)
	sign_in.disabled = LabPolicy.choice_failed()
	if managed:
		return
	option.toggled.connect(func(enabled: bool) -> void:
		if not LabPolicy.set_shared_choice(enabled):
			option.set_pressed_no_signal(LabPolicy.shared_computer())
			sign_in.disabled = enabled
			hint.text = _shared_hint(false, false) if enabled else "Could not turn off shared mode. You will still sign out on close."
			return
		sign_in.disabled = false
		if enabled:
			Session.forget_account_memory(true)
			Session.forget_accounts()
			CrashChoice.choose(false)
		else:
			Session.keep_accounts(true)
		_paint_account()
		CrashChoice.refresh(crashes)
		hint.text = _shared_hint(false, enabled)
	)


func _shared_hint(managed: bool, enabled: bool) -> String:
	if LabPolicy.choice_failed():
		return "Could not save. Check folder permissions and select the box again."
	if not enabled:
		return "Select to sign out when the launcher closes." if Session.accounts().is_empty() else "Select to sign out all accounts here now, and again when the launcher closes."
	var reason := "Set by your administrator." if managed else "Stays on until you uncheck it."
	return "%s Closing the launcher signs you out here. Sign out of your browser separately." % reason


func _note_on_card(box: VBoxContainer, text: String) -> void:
	var label := box.get_node_or_null("CardNote")
	if label == null:
		var note := Brand.label(text, "Muted")
		note.name = "CardNote"
		note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(note)
	else:
		(label as Label).text = text


func _home() -> void:
	if not Session.is_authenticated():
		_login()
		return
	var shelves: Array = []
	for item in [
		["new", "New"],
		["recently_updated", "Recently updated"],
		["made_with_blazium", "Made with Blazium"],
		["in_development", "In development"],
		["browser_playable", "Play in your browser"],
		["community", "From the community"],
		["tools_and_assets", "Tools, mods and assets"],
		["tonight", "Something for tonight"],
		["unheard_of", "Unheard of"],
	]:
		shelves.append([item[1], _shelf_rows(str(item[0]))])
	var split := hero_split(_shelf_rows("featured"), shelves)
	var hero: Dictionary = split["hero"]
	if not hero.is_empty():
		_hero(hero)
	var featured: Array = split["featured"]
	if not featured.is_empty():
		_shelf_grid("Featured", featured)
	for item in split["shelves"]:
		if not (item[1] as Array).is_empty():
			_shelf_grid(str(item[0]), item[1])
	if _body.get_child_count() == 0:
		_body.add_child(Brand.label("Nothing to show right now. Search for a game, or check your connection and open Home again.", "Muted"))
	if not Session.ui_preview_active() and not LabPolicy.store_hidden():
		_jam_feature()


# Only feature the published story while it is among the ten most recent posts.
# Requests belong to the current page and are discarded on navigation.
func _jam_feature() -> void:
	if Time.get_ticks_msec() >= _jam_checked_until:
		var index := await _article_json("https://cdn.blazium.online/articles/index.json")
		if _page != "home":
			return
		if index.get("items") is Array:
			_jam_checked_until = Time.get_ticks_msec() + 600000
			_jam_card = {}
			for item in index.items.slice(0, 10):
				if item is Dictionary and item.get("slug") == JamRoster.SLUG and item.get("title") is String:
					_jam_card = item
					break
	if _jam_card.is_empty():
		return
	var panel := Brand.panel()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	panel.add_child(row)
	row.add_child(_line(_jam_card.title.left(180)))
	row.add_child(_press("Read article", "QuietButton", func() -> void: Shell.show_page("jam")))
	_body.add_child(panel)
	_body.move_child(panel, 0)


func _article_json(url: String) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 8.0
	http.max_redirects = 0
	http.body_size_limit = 512 * 1024
	_body.add_child(http)
	if http.request(url) != OK:
		http.queue_free()
		return {}
	var reply: Array = await http.request_completed
	http.queue_free()
	if reply[0] != HTTPRequest.RESULT_SUCCESS or reply[1] != 200:
		return {}
	var value: Variant = JSON.parse_string(reply[3].get_string_from_utf8())
	return value if value is Dictionary else {}


func _jam_article() -> void:
	if LabPolicy.store_hidden() or not Session.is_authenticated() or _jam_card.is_empty():
		Shell.show_page("home")
		return
	_set_title("Community")
	_body.add_child(_press("Back to Home", "QuietButton", func() -> void: Shell.show_page("home")))
	_body.add_child(_heading(_jam_card.title.left(180)))
	var loading := _line("Loading the creator directory…")
	_body.add_child(loading)
	var data := await _article_json(JamRoster.BASE + "/reader.json")
	if not is_instance_valid(loading) or not loading.is_inside_tree():
		return
	if not JamRoster.valid(data):
		loading.text = "Couldn’t load the directory. Try the article on Blazium Games."
		_body.add_child(_press("Open article", "Button", _open_link.bind("the article", JamRoster.ARTICLE)))
		return
	loading.queue_free()
	var reader := JamRoster.new()
	reader.follow.connect(_open_link)
	_body.add_child(reader)
	reader.populate(data)


## The hero and what is left of each shelf. With nothing featured, the first game of the first shelf that
## has one becomes the hero, so Home never opens on an empty hero while other shelves have games.
static func hero_split(featured: Array, shelves: Array) -> Dictionary:
	if not featured.is_empty() and featured[0] is Dictionary:
		return {"hero": featured[0], "featured": featured.slice(1), "shelves": shelves}
	var left: Array = []
	var hero: Dictionary = {}
	for item in shelves:
		var rows: Array = item[1]
		if hero.is_empty() and not rows.is_empty() and rows[0] is Dictionary:
			hero = rows[0]
			rows = rows.slice(1)
		left.append([item[0], rows])
	return {"hero": hero, "featured": [], "shelves": left}

func _shelf_rows(kind: String) -> Array:
	var rows := _rows(Session.shelf(kind), ["games", "items"])
	var clean: Array = []
	for row in rows:
		if row is Dictionary:
			Session.remember_owner(str(row.get("uid", row.get("game_uid", ""))), str(row.get("username", "")))
			clean.append(row)
	return clean


func _offer_game_updates() -> void:
	if _status == null or not Session.is_authenticated():
		return
	var count := Installs.pending_update_count()
	if count > 0:
		_note(_updates_text(count))


func _library() -> void:
	Session.invalidate_library()
	var count := 0
	if Session.is_authenticated():
		count = Installs.pending_update_count()
	_set_title("Library")
	if count > 0:
		_note(_updates_text(count))
	var body := Session.library()
	var offline := Session.offline_notice()
	if offline != "":
		_note(offline)
		_action("Retry", func () -> void:
			Session.invalidate_library()
			Shell.show_page("library")
		)
	if not Session.ok(body) and body.has("error"):
		if Session.account_step != "":
			return
		_note(_err(body))
		_action("Retry", func () -> void:
			Session.invalidate_library()
			Shell.show_page("library")
		)
		return
	var seen := {}
	var any := false
	for row in _rows(body, ["library", "games"]):
		if not row is Dictionary:
			continue
		var game_uid := str(row.get("game_uid", ""))
		if game_uid.is_empty() or seen.has(game_uid):
			continue
		if row.get("source") == "developer" and not Session.is_team_row(row):
			continue
		seen[game_uid] = true
		any = true
		_owned_row(row)
	if Session.library_is_live():
		var lost: Array[String] = []
		for uid in Installs.installed_game_uids():
			if bool(seen.get(uid, false)):
				continue
			any = true
			# Free games and games managed on older hosts may have no library entry.
			if Session.may_play(uid):
				_owned_row({"game_uid": uid, "name": _installed_name(uid)})
			else:
				lost.append(uid)
		if not lost.is_empty():
			_body.add_child(_heading("Installed, not owned"))
		for uid in lost:
			_revoked_row(uid)
	elif Array(Installs.installed_game_uids()).any(func (uid: String) -> bool: return not seen.has(uid)):
		_body.add_child(Brand.label("Installed games that are not in this list appear when you are online again.", "Muted"))
	if seen.is_empty() and not any:
		_body.add_child(Brand.label("No games in your library.", "Muted"))


func _wallet() -> void:
	Session.load_payment_options()
	_set_title("Wallet")
	var body := Session.wallet()
	var box := _centered_card(460)
	for row in Session.wallet_summary(body):
		box.add_child(_line(row))
	var rule := ColorRect.new()
	rule.color = Brand.LINE
	rule.custom_minimum_size = Vector2(0, 1)
	box.add_child(rule)
	# The server counts cents. The player counts dollars.
	box.add_child(Brand.label("Amount to add (US dollars)", "Muted"))
	var amount := SpinBox.new()
	amount.min_value = ceili(Session.top_up_min_cents() / 100.0)
	amount.max_value = maxi(int(amount.min_value), Session.top_up_max_cents() / 100)
	amount.step = 1
	amount.prefix = "$"
	amount.value = clampf(10.0, amount.min_value, amount.max_value)
	amount.custom_minimum_size = Vector2(180, 40)
	amount.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(amount)
	_action_host = box
	_action("Add funds", func () -> void:
		var cents := int(round(amount.value * 100.0))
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
	for row in Session.profile_rows():
		rows.add_child(_line("%s: %s" % [row[0], row[1]]))
	if rows.get_child_count() > 0:
		card.add_child(rows)
		_body.add_child(card)
	if LauncherUpdates:
		_body.add_child(_cli_panel())
	_body.add_child(CrashChoice.option())
	if not LabPolicy.games_folder().is_empty():
		var source_hint := Brand.label("This computer checks the school's package folder first. Your games and saves stay in your profile.", "Muted")
		source_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_body.add_child(source_hint)
	if LabPolicy.updates_disabled():
		_body.add_child(Brand.label(LabPolicy.UPDATES_OFF, "Muted"))
	else:
		_action("Check for updates", func () -> void:
			if LauncherUpdates:
				LauncherUpdates.check_and_prompt(true)
		)
	if Session.accounts_supported():
		var change := _press("Switch accounts", "Button", func () -> void:
			_accounts.open()
		)
		change.name = "SwitchAccountsButton"
		_body.add_child(change)
	var sign_out := _press("Sign out", "Button", func () -> void:
		Session.sign_out()
	)
	sign_out.name = "SignOutButton"
	_body.add_child(sign_out)


## Command line tools: what blazium-cli is on this computer and the buttons that install, repair or update it.
## Install and PATH changes wait for confirm. It never needs an administrator: the copy lives in the person's own folder.
func _cli_panel() -> Control:
	var card := Brand.panel()
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	card.add_child(column)
	column.add_child(Brand.label("Command line tools", "Section"))
	var facts := VBoxContainer.new()
	facts.add_theme_constant_override("separation", 4)
	column.add_child(facts)
	var note := Brand.label("", "Muted")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(note)
	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", 8)
	buttons.add_theme_constant_override("v_separation", 8)
	column.add_child(buttons)
	var refresh := func () -> void:
		for child in facts.get_children():
			facts.remove_child(child)
			child.queue_free()
		for text in LauncherUpdates.cli_lines(LauncherUpdates.cli_status()):
			var fact := Brand.label(text, "Body")
			fact.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			facts.add_child(fact)
	refresh.call()
	# Managed installations leave command-line tool changes to the administrator.
	var managed := LabPolicy.updates_disabled()
	var install := _press("Install or repair", "Button", func () -> void:
		var target := LauncherUpdates.cli_target()
		Confirm.ask("cli_install", "Install blazium-cli?", "Put blazium-cli in %s, checked against its SHA-256. No administrator is needed." % target, func () -> void:
			note.text = "Installing blazium-cli…"
			var result: Dictionary = await LauncherUpdates.install_cli()
			note.text = "blazium-cli %s installed." % str(result.get("version", "")) if bool(result.get("ok", false)) else str(result.get("error", "Install failed"))
			refresh.call()
		)
	)
	install.name = "CliInstallButton"
	install.visible = not managed
	buttons.add_child(install)
	var update := _press("Update", "Button", func () -> void:
		note.text = "Checking for a newer blazium-cli…"
		var result: Dictionary = await LauncherUpdates.update_cli()
		note.text = str(result.get("message", "blazium-cli is ready.")) if bool(result.get("ok", false)) else str(result.get("error", "Update failed"))
		refresh.call()
	)
	update.name = "CliUpdateButton"
	update.visible = not managed
	buttons.add_child(update)
	var path_button := _press("Add to PATH", "Button", func () -> void:
		var target := LauncherUpdates.cli_target()
		Confirm.ask("cli_path", "Add blazium-cli to your PATH?", "Add %s to your own PATH so a terminal finds blazium-cli by name. Other users are not changed." % target.get_base_dir(), func () -> void:
			var result := LauncherUpdates.add_cli_to_path()
			note.text = str(result.get("message", "")) if bool(result.get("ok", false)) else str(result.get("error", "Could not change your PATH."))
			refresh.call()
		)
	)
	path_button.name = "CliPathButton"
	path_button.visible = not managed
	buttons.add_child(path_button)
	return card


func _search(query: String) -> void:
	_set_title("Browse games")
	_browse = Browse.new()
	_body.add_child(_browse)
	var saved := _return_to_browse if not _return_to_browse.is_empty() else {"compact": _compact}
	_browse.setup(_scroll, query, Session.catalog_page, _store_card, saved)
	_return_to_browse = {}


func _listing(uid: String, launch_if_owned: bool) -> void:
	if not _return_to_browse.is_empty():
		_body.add_child(_press("Back to results", "QuietButton", func () -> void:
			Shell.show_search(_return_to_browse.query, true)
		))
	var snap := Session.listing(uid)
	var body: Dictionary = snap.get("overview", {})
	Session.remember_owner(uid, str(_field(body, ["username", "developer"])))
	var name := str(_field(body, ["name"]))
	if name.is_empty():
		name = uid
	_set_title("")
	var owned := bool(snap.get("owned", false))
	var team := bool(snap.get("team_access", false))
	var dev := str(_field(body, ["username", "developer"]))
	var summary := str(_field(body, ["summary", "description", "tagline"]))
	var wide := _content_width() >= 900.0
	_body.add_child(Brand.cover(name, 240 if wide else 168, false, StoreInfo.cover_url(body)))
	var details := VBoxContainer.new()
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	details.add_theme_constant_override("separation", 14)
	var headline := Brand.label(name, "PageTitle")
	headline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_child(headline)
	if dev != "":
		details.add_child(Brand.label(dev, "Muted"))
	if summary != "":
		details.add_child(_line(summary))
	var buy := _purchase_card(uid, name, body, snap, launch_if_owned)
	if wide:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 20)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(details)
		buy.custom_minimum_size = Vector2(280, 0)
		buy.size_flags_horizontal = Control.SIZE_SHRINK_END
		buy.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(buy)
		_body.add_child(row)
	else:
		_body.add_child(details)
		_body.add_child(buy)
	if not team and LabPolicy.may_buy(LabPolicy.active()) and Session.can_show_purchase(body):
		_editions(body, details if wide else _body)
	_changelog(uid, body, snap.get("changelog", {}), details if wide else _body)
	_game_extras(uid, body, details if wide else _body)
	if (owned or team or bool(snap.get("free", false))) and launch_if_owned and Installs.is_installed(uid):
		_launch(uid)


## Screenshots, the facts a person decides on, tags, similar games, and links. The screenshots in the
## overview show at once; the rest arrives from the public store a moment later and fills in below.
func _game_extras(uid: String, body: Dictionary, parent: Node) -> void:
	var shots := StoreInfo.gallery(body)
	var gallery_slot := VBoxContainer.new()
	gallery_slot.name = "GameGallery"
	parent.add_child(gallery_slot)
	if not shots.is_empty():
		gallery_slot.add_child(_gallery_strip(shots))
	var facts_slot := VBoxContainer.new()
	facts_slot.name = "GameFacts"
	facts_slot.add_theme_constant_override("separation", 12)
	parent.add_child(facts_slot)
	var links_slot := VBoxContainer.new()
	links_slot.name = "GameLinks"
	links_slot.add_theme_constant_override("separation", 8)
	parent.add_child(links_slot)
	var held: Dictionary = {"details": {}}
	Images.details(uid, func (doc: Dictionary) -> void:
		if not is_instance_valid(facts_slot) or doc.is_empty():
			return
		held["details"] = doc
		if shots.is_empty():
			var more := StoreInfo.gallery(doc)
			if not more.is_empty():
				gallery_slot.add_child(_gallery_strip(more))
		_fill_facts(facts_slot, doc)
	)
	Images.press(uid, func (doc: Dictionary) -> void:
		if not is_instance_valid(links_slot):
			return
		_fill_links(links_slot, held["details"], doc)
	)


func _gallery_strip(shots: Array) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.add_child(_heading("Screenshots"))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 112)
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.name = "GalleryScroll"
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	scroll.add_child(row)
	for i in shots.size():
		var thumb := Brand.cover("", 96, false, str(shots[i]))
		thumb.custom_minimum_size = Vector2(170, 96)
		thumb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		thumb.mouse_filter = Control.MOUSE_FILTER_STOP
		thumb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		thumb.name = "Shot%d" % i
		var index := i
		thumb.gui_input.connect(func (event: InputEvent) -> void:
			if event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				_view_shot(shots, index)
		)
		row.add_child(thumb)
	box.add_child(scroll)
	return box


## A screenshot at full size in its own window, with Previous and Next and the arrow keys.
func _view_shot(shots: Array, start: int) -> void:
	var win := Window.new()
	win.title = "Screenshot"
	win.size = Vector2i(960, 600)
	win.min_size = Vector2i(480, 320)
	var back := ColorRect.new()
	back.color = Brand.BG
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	win.add_child(back)
	var column := VBoxContainer.new()
	column.set_anchors_preset(Control.PRESET_FULL_RECT)
	win.add_child(column)
	var view := TextureRect.new()
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(view)
	var bar := HBoxContainer.new()
	bar.alignment = BoxContainer.ALIGNMENT_CENTER
	var note := Brand.label("", "Muted")
	var state := {"index": clampi(start, 0, shots.size() - 1)}
	var reload := func () -> void:
		var i := int(state["index"])
		win.title = "Screenshot %d of %d" % [i + 1, shots.size()]
		view.texture = null
		note.text = "Loading..."
		Images.fetch(str(shots[i]), func (texture: Texture2D) -> void:
			if not is_instance_valid(view) or int(state["index"]) != i:
				return
			view.texture = texture
			note.text = "" if texture != null else "This picture could not be loaded."
		)
	var step := func (by: int) -> void:
		state["index"] = (int(state["index"]) + by + shots.size()) % shots.size()
		reload.call()
	var prev := Brand.button("Previous")
	prev.pressed.connect(func () -> void: step.call(-1))
	var next := Brand.button("Next")
	next.pressed.connect(func () -> void: step.call(1))
	bar.add_child(prev)
	bar.add_child(note)
	bar.add_child(next)
	column.add_child(bar)
	win.window_input.connect(func (event: InputEvent) -> void:
		if event.is_action_pressed("ui_left"):
			step.call(-1)
		elif event.is_action_pressed("ui_right"):
			step.call(1)
		elif event.is_action_pressed("ui_cancel"):
			win.queue_free()
	)
	win.close_requested.connect(win.queue_free)
	add_child(win)
	win.popup_centered()
	reload.call()


func _fill_facts(slot: VBoxContainer, doc: Dictionary) -> void:
	var rows := StoreInfo.facts(doc)
	if not rows.is_empty():
		var card := Brand.panel()
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 16)
		grid.add_theme_constant_override("v_separation", 6)
		for row in rows:
			var key := Brand.label(str(row[0]), "Muted")
			key.custom_minimum_size = Vector2(150, 0)
			key.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			grid.add_child(key)
			var value := Brand.label(str(row[1]), "Body")
			value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(value)
		card.add_child(grid)
		slot.add_child(card)
	var tags := StoreInfo.tags(doc)
	if not tags.is_empty():
		var flow := HFlowContainer.new()
		flow.add_theme_constant_override("h_separation", 6)
		flow.add_theme_constant_override("v_separation", 6)
		for tag in tags:
			flow.add_child(Brand.status_pill(str(tag), "muted"))
		slot.add_child(flow)
	# Similar games lead into the store, so they are left out when the store is hidden.
	var similar: Array = []
	if not LabPolicy.store_hidden():
		similar = StoreInfo.similar(doc)
	if not similar.is_empty():
		slot.add_child(_heading("Similar games"))
		var flow := HFlowContainer.new()
		flow.add_theme_constant_override("h_separation", 8)
		for item in similar:
			var other := str(item["uid"])
			flow.add_child(_press(str(item["name"]), "Button", func () -> void:
				Shell.show_listing(other, false)
			))
		slot.add_child(flow)


func _fill_links(slot: VBoxContainer, details_doc: Dictionary, press_doc: Dictionary) -> void:
	var trailer := StoreInfo.trailer_url(press_doc)
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	row.add_theme_constant_override("v_separation", 8)
	if trailer != "":
		var watch := _press("Watch trailer", "Button", func () -> void:
			_open_link("the trailer", trailer)
		)
		watch.name = "WatchTrailer"
		row.add_child(watch)
	for link in StoreInfo.links(details_doc, press_doc):
		var label := str(link["label"])
		var url := str(link["url"])
		row.add_child(_press(label, "QuietButton", func () -> void:
			_open_link(label, url)
		))
	if row.get_child_count() > 0:
		slot.add_child(row)


## Links in a listing are written by the developer, so the person sees where it goes before it opens.
func _open_link(label: String, url: String) -> void:
	if not External.plain_https(url):
		_note("That link is not safe to open from here.")
		return
	Confirm.ask("link", "Open %s?" % label, "This opens %s in your browser." % External.host_of(url), func () -> void:
		if not External.open_confirmed(url):
			_note("No browser opened. Copy this link: %s" % url)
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


## A free alpha or beta without a seat: says so and opens the store page, where a person can join.
func _join_offer(body: Dictionary) -> void:
	_host().add_child(_line(Session.no_access_text(body)))
	_store_page_action(body)


func _store_page_action(body: Dictionary) -> void:
	var url := Session.store_url(body)
	if url == "" or LabPolicy.store_hidden():
		return
	_action("Open store page", func () -> void:
		_open_store_page(url)
	)


## Why a game is locked, and whom to ask.
func _lock_box(lock: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.name = "GameLock"
	box.add_theme_constant_override("separation", 8)
	box.add_child(_heading(str(lock.get("title", "This game is locked"))))
	box.add_child(_line(Session.lock_text(lock)))
	if LabPolicy.store_hidden():
		return box
	var links := HFlowContainer.new()
	links.add_theme_constant_override("h_separation", 8)
	links.add_theme_constant_override("v_separation", 8)
	for item: Array in [["Contact the developer", "developer_url"], ["Contact our staff", "support_url"]]:
		var url := str(lock.get(item[1], ""))
		if External.allowed(url):
			links.add_child(_press(item[0], "Button", func () -> void:
				_open_store_page(url)
			))
	box.add_child(links)
	return box


## The page of a game that can't be installed now, or that must not start.
func _locked_page(uid: String, title: String) -> void:
	_set_title(title)
	var lock := Session.safety_lock(uid)
	_host().add_child(_lock_box(Session.sale_notice(uid) if lock.is_empty() else lock))
	if Installs.plays_in_browser({}, uid):
		_action("Play in your browser", func () -> void:
			_open_store_page(Installs.browser_url(uid))
		)
	if Installs.is_installed(uid):
		_action("Uninstall", func () -> void:
			_confirm_uninstall(uid, title)
		)


func _open_store_page(url: String) -> void:
	if not External.open(url):
		_note("No browser opened. Copy this link: %s" % url)


func _install(uid: String, channel: String) -> void:
	_set_title("Installing %s" % Session.display_name(Session.game_title(uid), uid))
	_install_uid = uid
	var access := Session.play_options(uid)
	if access.join:
		_join_offer(access.overview)
		return
	if Session.no_install_text(uid) != "":
		_locked_page(uid, Session.display_name(Session.game_title(uid), uid))
		return
	if not access.play:
		if not LabPolicy.may_buy(LabPolicy.active()) or not access.buy:
			_note("This game is not in your library.")
			return
		_note("Buy this game before installing")
		_action("Buy", func () -> void:
			Shell.show_checkout(uid)
		)
		return
	if Session.ui_preview_active():
		_note("Downloading %s / %s" % [_bytes(4 * 1024 * 1024), _bytes(80 * 1024 * 1024)])
		return
	var listing := Session.files(uid)
	var issue := Installs.listing_failure_text(listing)
	if issue != "":
		_install_failure({"error": issue}, uid, channel)
		return
	var picked := Installs.pick_download(listing, channel, Installs.os_name())
	var file_uid := str(picked["file_uid"])
	if file_uid.is_empty():
		_note(Installs.no_download_text(listing, channel, uid))
		if Installs.plays_in_browser(listing, uid):
			_action("Play in your browser", func () -> void:
				_open_store_page(Installs.browser_url(uid))
			)
		return
	var name := Session.display_name(Session.game_title(uid), uid)
	_note("Starting the download of %s" % name)
	# A marker that goes away when the person leaves this page, so a late result never lands on another one.
	var marker := Control.new()
	marker.name = "InstallPage"
	marker.visible = false
	_body.add_child(marker)
	var bar := ProgressBar.new()
	bar.name = "InstallBar"
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 10)
	bar.max_value = 100
	_body.add_child(bar)
	var result: Dictionary = await Installs.install_file_with_progress(uid, file_uid, str(picked["channel"]))
	if not is_instance_valid(marker) or not marker.is_inside_tree():
		return
	bar.queue_free()
	if result.has("error"):
		_install_failure(result, uid, channel)
	else:
		_note("%s is installed." % name)
		if not Installs.is_mod(uid):
			_action("Play", func () -> void:
				_launch(uid)
			)
		_action("Back to library", func () -> void:
			Shell.show_page("library")
		)


func _install_failure(result: Dictionary, uid: String, channel: String) -> void:
	_note(_err(result))
	if bool(result.get("join", false)):
		_store_page_action(Session.overview(uid))
	elif not str(result.get("error", "")).contains(Installs.DIRECT_HINT):
		_action("Try again", func () -> void:
			Shell.install_game(uid, channel)
		)
	_action("Back to library", func () -> void:
		Shell.show_page("library")
	)


func _install_prompt(uid: String, channel: String) -> void:
	var title := Session.display_name(Session.game_title(uid), uid)
	var wanted := channel.strip_edges().to_lower()
	# Asks for the library again first, so the offer below follows today's access.
	var access := Session.play_options(uid)
	if not Session.safety_lock(uid).is_empty() or (Session.no_install_text(uid) != "" and not Installs.is_installed(uid)):
		_locked_page(uid, title)
		return
	var actions := Installs.installed_actions(uid)
	var offer: Dictionary = actions.offer
	if wanted != "" and str(offer.get("channel", wanted)) != wanted:
		offer = {}
	var record := Installs.read_record(uid)
	var state := Installs.prompt_state(
		Installs.is_installed(uid), not offer.is_empty(), access.play, Session.library_is_live(),
		str(record.get("channel", "")), wanted)
	match state:
		"revoked":
			_set_title(title)
			if access.join:
				_join_offer(access.overview)
			else:
				_body.add_child(_line("%s is installed, but it is not in your library any more." % title))
			_action("Uninstall", func () -> void:
				_confirm_uninstall(uid, title)
			)
			return
		"buy":
			_set_title(title)
			if access.join:
				_join_offer(access.overview)
				return
			if not LabPolicy.may_buy(LabPolicy.active()) or not access.buy:
				_body.add_child(_line("This game is not in your library."))
				return
			_body.add_child(_line("Buy this game before installing."))
			_action("View store page", func () -> void:
				Shell.show_play_card(uid)
			)
			return
		"update":
			var next := str(offer.get("channel", ""))
			if offer.has("from"):
				_set_title("Switch %s to %s?" % [title, next])
				_body.add_child(_line("%s is installed on the %s channel. This downloads the %s channel instead." % [title, str(offer["from"]), next]))
			else:
				_set_title("Update %s?" % title)
				_body.add_child(_line("A newer version of %s is on the %s channel." % [title, next]))
			_action(Installs.offer_label(offer), func () -> void:
				Shell.install_game(uid, next)
			)
			if actions.play and not Installs.is_mod(uid):
				_action("Play current version", func () -> void:
					_launch(uid)
				)
			return
		"installed":
			_set_title(title)
			_body.add_child(_line("%s is already installed." % title))
			if actions.play and not Installs.is_mod(uid):
				_action("Play", func () -> void:
					_launch(uid)
				)
			if not actions.play and not Installs.is_mod(uid):
				if actions.browser:
					_action("Play in your browser", func () -> void:
						_open_store_page(Installs.browser_url(uid))
					)
				else:
					_action("Back to library", func () -> void:
						Shell.show_page("library")
					)
				return
			_action("Reinstall", func () -> void:
				Shell.install_game(uid, str(record.get("channel", "")))
			)
			return
		"switch":
			_set_title("Switch %s to %s?" % [title, wanted])
			_body.add_child(_line("%s is installed on the %s channel. This downloads the %s channel instead." % [title, str(record.get("channel", "")), wanted]))
			_action("Switch to %s" % wanted, func () -> void:
				Shell.install_game(uid, channel)
			)
			if actions.play and not Installs.is_mod(uid):
				_action("Play current version", func () -> void:
					_launch(uid)
				)
			return
	var listing := Session.files(uid)
	var missing := Installs.no_download_text(listing, channel, uid)
	if missing != "":
		_set_title(title)
		_body.add_child(_line(missing))
		if Installs.plays_in_browser(listing, uid):
			_action("Play in your browser", func () -> void:
				_open_store_page(Installs.browser_url(uid))
			)
		return
	# Without a list there is no channel to name. The install says what went wrong.
	var chosen := str(Installs.pick_download(listing, channel, Installs.os_name())["channel"])
	if chosen == "":
		chosen = wanted
	_set_title("Install %s (%s)?" % [title, chosen] if chosen != "" else "Install %s?" % title)
	_body.add_child(_line("This downloads %s on the %s channel." % [title, chosen] if chosen != "" else "This downloads %s." % title))
	var mod := Installs.mod_plan(listing)
	if bool(mod.get("mod", false)):
		var parent_uid := str(mod.get("parent_uid", ""))
		var parent_title := Session.display_name(Session.game_title(parent_uid), parent_uid)
		_body.add_child(_line("This is a mod for %s (%s)." % [parent_title, parent_uid]))
		if mod.has("error"):
			_body.add_child(_line(str(mod["error"])))
			return
		_body.add_child(_line("It adds files to %s" % str(mod.get("target", ""))))
		_body.add_child(_line(MOD_RISK))
	_action("Install", func () -> void:
		Shell.install_game(uid, channel)
	)


func _on_install_progress(game_uid: String, received: int, total: int) -> void:
	if game_uid != _install_uid:
		return
	var bar := _body.get_node_or_null("InstallBar") as ProgressBar
	if total > 0:
		if bar != null:
			bar.value = 100.0 * float(received) / float(total)
		_note("Downloading %s of %s (%d%%)" % [_bytes(received), _bytes(total), int(100.0 * float(received) / float(total))])
	else:
		_note("Downloading %s" % _bytes(received))


func _on_unpacking(game_uid: String, percent: int) -> void:
	if game_uid != _install_uid:
		return
	var bar := _body.get_node_or_null("InstallBar") as ProgressBar
	if bar != null:
		bar.value = percent
	_note("Unpacking (%d%%)" % percent)


func _checkout(uid: String) -> void:
	_set_title("")
	_pay_panel(uid, true)


func _play(uid: String) -> void:
	var name := Session.display_name(Session.game_title(uid), uid)
	_set_title(name)
	var access := Session.play_options(uid)
	if not Session.safety_lock(uid).is_empty():
		_locked_page(uid, name)
		return
	if not access.play:
		_pay_panel(uid, false, access.overview)
		if Installs.is_installed(uid):
			_action("Uninstall", func () -> void:
				_confirm_uninstall(uid, name)
			)
		return
	var state := Installs.status(uid)
	var card := Brand.panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var row := Session.library_row(uid)
	var pills := HFlowContainer.new()
	pills.add_theme_constant_override("h_separation", 8)
	var listing := Session.files(uid)
	var actions := Installs.installed_actions(uid, listing)
	var offer: Dictionary = actions.offer
	pills.add_child(Brand.status_pill(_library_state(uid, offer), _library_tone(uid, offer)))
	if row.get("can_manage") == true or Session.is_team_row(row):
		pills.add_child(Brand.status_pill("Team access", "accent"))
	var seat := Session.seat_label(row)
	if seat != "":
		pills.add_child(Brand.status_pill(seat, "accent"))
	var played := StoreInfo.play_time_text(Session.play_seconds(uid))
	if played != "":
		pills.add_child(Brand.label(played, "Muted"))
	box.add_child(pills)
	var team_builds: bool = (row.get("can_manage") == true and Session.library_is_live()
			and listing.get("manager") == true and Session.ok(listing))
	var in_browser := Installs.plays_in_browser(listing, uid)
	var missing := Installs.no_download_text(listing, "", uid)
	var notice := Session.sale_notice(uid)
	var closed := Session.no_install_text(uid)
	if not notice.is_empty():
		box.add_child(_lock_box(notice))
	if closed != "":
		missing = closed
	if team_builds:
		_team_builds(box, uid, listing, state)
	elif state == "stopped" and missing != "":
		if closed == "":
			box.add_child(_line(missing))
	elif state == "stopped":
		box.add_child(_line("Not on this computer yet. Install it to play."))
	elif state == "running":
		box.add_child(_line("It is running now."))
	card.add_child(box)
	_body.add_child(card)
	_mods(uid)
	if not team_builds and ((state == "stopped" and in_browser) or (state == "installed" and actions.browser)):
		_action("Play in your browser", func () -> void:
			_open_store_page(Installs.browser_url(uid))
		)
	elif state == "stopped" and missing == "" and not team_builds:
		_action("Install", func () -> void:
			Shell.install_game(uid, "")
		)
	elif state == "installed" and actions.play and not Installs.is_mod(uid):
		_action("Play", func () -> void:
			_launch(uid)
		)
		if Installs.is_screensaver(uid) and Installs.os_name() == "windows":
			_action("Set as screensaver", func () -> void:
				_screensaver_note(Installs.install_windows_screensaver(uid), "Windows is opening the screensaver install dialog.")
			)
			_action("Screensaver settings", func () -> void:
				_screensaver_note(Installs.configure_screensaver(uid), "The screensaver settings are opening.")
			)
	if state == "running":
		_action("Stop", func () -> void:
			var stopped := Installs.stop(uid)
			_note("%s is stopped." % name if bool(stopped.get("ok", false)) else str(stopped.get("error", "Could not stop it.")))
		)
	if not offer.is_empty():
		_action(Installs.offer_label(offer), func () -> void:
			Shell.install_game(uid, str(offer.get("channel", "stable")))
		)
	if row.get("source") != "developer":
		_action("Write a review", func () -> void:
			Shell.show_review(uid)
		)
	_action("Report a bug", func () -> void:
		Shell.show_bug(uid)
	)
	if not LabPolicy.chat_disabled():
		_action("Chat", func () -> void:
			Shell.open_chat_game(uid)
		)
	if state != "stopped":
		_action("Uninstall", func () -> void:
			_confirm_uninstall(uid, name)
		)


## The installed mods of a game, with a switch for each one.
func _mods(uid: String) -> void:
	var mods := Installs.mods_of(uid)
	if mods.is_empty():
		return
	var card := Brand.panel()
	card.name = "Mods"
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.add_child(_heading("Mods"))
	box.add_child(_line(MOD_RISK))
	for mod_uid in mods:
		var row := CheckButton.new()
		row.text = Session.display_name(Installs.mod_title(mod_uid), mod_uid)
		row.clip_text = true
		row.custom_minimum_size = Vector2(0, 40)
		row.button_pressed = Installs.mod_on(mod_uid)
		row.toggled.connect(func (on: bool) -> void:
			var result := Installs.set_mod_on(uid, mod_uid, on)
			row.set_pressed_no_signal(Installs.mod_on(mod_uid))
			if bool(result.get("ok", false)):
				_note("%s is %s. This counts from the next start of the game." % [row.text, "on" if on else "off"])
			else:
				_note(_err(result))
		)
		box.add_child(row)
	card.add_child(box)
	_body.add_child(card)


func _review(uid: String) -> void:
	var name := Session.display_name(Session.game_title(uid), uid)
	_set_title("Review %s" % name)
	var enjoyed := CheckBox.new()
	enjoyed.text = "I enjoyed it"
	var friends := CheckBox.new()
	friends.text = "I would play it with friends"
	var quality := SpinBox.new()
	quality.min_value = 1
	quality.max_value = 5
	quality.value = 5
	quality.custom_minimum_size = Vector2(120, 40)
	quality.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var text := TextEdit.new()
	text.placeholder_text = "What did you think? (optional)"
	text.custom_minimum_size = Vector2(0, 120)
	_body.add_child(enjoyed)
	_body.add_child(friends)
	_body.add_child(Brand.label("Quality, 1 to 5", "Muted"))
	_body.add_child(quality)
	_body.add_child(text)
	_action("Publish review", func () -> void:
		var result := Session.write_review(uid, enjoyed.button_pressed, int(quality.value), friends.button_pressed, text.text)
		if not Session.ok(result):
			_note(_err(result))
			return
		# Done: go back to the game so the form is not sent twice, and say so.
		Shell.show_play_card(uid)
		Shell.show_flash("Thanks. Your review is published.")
	)


func _bug(uid: String) -> void:
	var name := Session.display_name(Session.game_title(uid), uid)
	_set_title("Report a bug in %s" % name)
	var text := TextEdit.new()
	text.placeholder_text = "What happened? What did you expect?"
	text.custom_minimum_size = Vector2(0, 120)
	_body.add_child(text)
	_action("Send report", func () -> void:
		if text.text.strip_edges().is_empty():
			_note("Describe what happened first.")
			return
		var result := Session.report_bug(uid, text.text)
		if not Session.ok(result):
			_note(_err(result))
			return
		Shell.show_play_card(uid)
		Shell.show_flash("Thanks. Your report was sent to the developer.")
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


func _pay_panel(uid: String, headed: bool = false, current: Dictionary = {}) -> void:
	var policy := LabPolicy.active()
	if not LabPolicy.store_hidden():
		current = Session.overview(uid) if current.is_empty() else current
		if Session.needs_access(uid, current):
			_action_host = _centered_card(480)
			_join_offer(current)
			return
	if not LabPolicy.may_buy(policy):
		# No price, no Buy and no card checkout on a computer that hides the store or the wallet.
		var closed := _centered_card(480)
		closed.add_child(_line("This game is not in your library."))
		var reason := LabPolicy.page_block(policy, "checkout")
		closed.add_child(Brand.label(reason, "Muted"))
		return
	var body := Session.overview(uid) if current.is_empty() else current
	var box := _centered_card(480)
	_action_host = box
	if headed:
		box.add_child(Brand.label("Checkout", "PageTitle"))
	var problem := Session.payment_error(body)
	if not problem.is_empty():
		box.add_child(_line(problem))
		return
	var price := _int_field(body, ["price_cents"])
	var donations := _bool_field(body, ["donations_enabled"])
	if price > 0:
		_quote_actions(uid, "purchase", 0, "Buy this game?", "This spends wallet balance.", headed, body)
	elif not donations:
		box.add_child(_line("This game is free."))
	if donations:
		var amount := SpinBox.new()
		amount.min_value = 100
		amount.max_value = 50000
		amount.step = 100
		amount.value = 500
		amount.custom_minimum_size = Vector2(180, 40)
		amount.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		box.add_child(amount)
		_action("Quote donation", func () -> void:
			_quote_actions(uid, "donation", int(amount.value), "Donate?", "This spends wallet balance and is not refundable.", headed)
		)


func _quote_actions(uid: String, kind: String, amount: int, title: String, detail: String, itemized: bool = false, current: Dictionary = {}) -> void:
	var quoted := Session.quote(uid, kind, amount, current)
	if quoted.has("error"):
		_host().add_child(_line(_err(quoted)))
		return
	var price := int(quoted.get("price_cents", amount))
	var total := int(quoted.get("total_cents", price))
	var key := Session.purchase_key(uid, kind, total)
	var scope := Session.purchase_scope(uid, kind, total)
	var summary: Node = _line("Total %s" % _money(total))
	if itemized:
		var game_name := Session.display_name(Session.game_title(uid), uid)
		summary = _line_item(game_name, "Total %s" % _money(total))
	_place_before_actions(summary)
	var edition := Session.edition_text(quoted)
	if edition != "":
		_place_before_actions(_line(edition))
		detail = "%s. %s" % [edition, detail]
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
		var card_detail := "%s %s" % [Session.purchase_confirm_text(total, "This opens the live Checkout page."), Session.card_checkout_text(cents)]
		Confirm.ask("top_up", title, card_detail, func () -> void:
			var problem := Session.payment_error(Session.overview(uid))
			if not problem.is_empty():
				_note(problem)
				return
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


func _editions(body: Dictionary, parent: Node = null) -> void:
	var skus = _field(body, ["skus", "editions"])
	if not (skus is Array) or (skus as Array).is_empty():
		return
	var host: Node = parent if parent != null else _body
	var card := Brand.panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_heading("Editions"))
	for sku in skus:
		if sku is Dictionary:
			box.add_child(_line("%s - %s" % [str(sku.get("name", "")), _money(int(sku.get("price_cents", 0)))]))
	var url := Session.store_url(body)
	if (skus as Array).size() > 1 and url != "":
		# The checkout here has no choice of edition.
		box.add_child(_line("Choose an edition on the store page. Buy in the launcher takes the cheapest one."))
		box.add_child(_press("Open store page", "Button", func () -> void:
			_open_store_page(url)
		))
	card.add_child(box)
	host.add_child(card)


func _changelog(uid: String, body: Dictionary, log: Dictionary = {}, parent: Node = null) -> void:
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
	var host: Node = parent if parent != null else _body
	var card := Brand.panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_child(_heading("Changelog"))
	for entry in rows:
		if entry is Dictionary:
			var entry_title := str(entry.get("title", "")).strip_edges()
			var entry_text := str(entry.get("description", entry.get("created_at", ""))).strip_edges()
			# Some entries repeat the title as the description. Say it once.
			var entry_line := entry_title if entry_text == "" or entry_text == entry_title else ("%s - %s" % [entry_title, entry_text] if entry_title != "" else entry_text)
			var entry_label := _line(entry_line)
			entry_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			box.add_child(entry_label)
	card.add_child(box)
	host.add_child(card)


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
	return StoreInfo.bytes_text(n)


func _host() -> Node:
	if _action_host != null and is_instance_valid(_action_host):
		return _action_host
	return _body


func _place_before_actions(node: Node) -> void:
	var host := _host()
	host.add_child(node)
	if _actions != null and is_instance_valid(_actions) and _actions.get_parent() == host:
		host.move_child(node, _actions.get_index())


func _line_item(name: String, amount: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 16)
	var title := Brand.label(name, "Section")
	title.add_theme_font_size_override("font_size", 15)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var total := Brand.label(amount, "Section")
	total.add_theme_font_size_override("font_size", 15)
	total.autowrap_mode = TextServer.AUTOWRAP_OFF
	total.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	total.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	total.size_flags_horizontal = Control.SIZE_SHRINK_END
	row.add_child(title)
	row.add_child(total)
	return row


func _fill_button(button: Button) -> Button:
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size.x = 0
	return button


func _quiet_stack(items: Array) -> VBoxContainer:
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	for item in items:
		if item is Button:
			var button := item as Button
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.custom_minimum_size = Vector2(0, 34)
			list.add_child(button)
	return list


func _centered_card(width: int) -> VBoxContainer:
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var card := Brand.panel()
	card.custom_minimum_size = Vector2(width, 0)
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	card.add_child(box)
	center.add_child(card)
	_body.add_child(center)
	return box


func _hero(row: Dictionary) -> void:
	var uid := str(row.get("game_uid", row.get("uid", row.get("id", ""))))
	var name := str(row.get("name", uid))
	var card := Brand.hover_card()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.add_child(Brand.cover(name, 260, true, StoreInfo.cover_url(row)))
	var copy := VBoxContainer.new()
	copy.add_theme_constant_override("separation", 6)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 18)
	pad.add_theme_constant_override("margin_right", 18)
	pad.add_theme_constant_override("margin_top", 16)
	pad.add_theme_constant_override("margin_bottom", 18)
	var kicker := Brand.label("Featured", "Muted")
	kicker.add_theme_font_size_override("font_size", 12)
	copy.add_child(kicker)
	var title := Brand.label(name, "PageTitle")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_font_size_override("font_size", 32)
	copy.add_child(title)
	var dev := str(row.get("username", ""))
	if dev != "":
		copy.add_child(Brand.label(dev, "Muted"))
	pad.add_child(copy)
	box.add_child(pad)
	card.add_child(box)
	_bind_open(card, uid)
	_body.add_child(card)


func _shelf_grid(title: String, rows: Array) -> void:
	var block := VBoxContainer.new()
	block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	block.add_theme_constant_override("separation", 12)
	if title != "":
		block.add_child(_heading(title))
	var grid := GridContainer.new()
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.columns = 1
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	for row in rows:
		if row is Dictionary:
			grid.add_child(_store_card(row))
	_grids.append(grid)
	block.add_child(grid)
	_body.add_child(block)
	_fit_body()


func _store_card(row: Dictionary, compact := false) -> Control:
	var uid := str(row.get("game_uid", row.get("uid", row.get("id", ""))))
	var name := str(row.get("name", uid))
	var card := Brand.hover_card()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box: BoxContainer = HBoxContainer.new() if compact else VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	var image := Brand.cover(name, 84 if compact else 132, not compact, StoreInfo.thumb_url(row))
	if not compact and _page == "search":
		# Keep the full 16:9 thumbnail visible as the grid changes column count.
		image.resized.connect(func () -> void:
			image.custom_minimum_size.y = roundf(image.size.x * 9.0 / 16.0)
		)
	if compact:
		image.custom_minimum_size.x = 148
		image.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(image)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 12)
	pad.add_theme_constant_override("margin_right", 12)
	pad.add_theme_constant_override("margin_top", 10)
	pad.add_theme_constant_override("margin_bottom", 12)
	var copy := VBoxContainer.new()
	copy.add_theme_constant_override("separation", 4)
	var title := Brand.label(name, "Section")
	title.add_theme_font_size_override("font_size", 16)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	copy.add_child(title)
	var dev := str(row.get("username", ""))
	if dev != "":
		copy.add_child(Brand.label(dev, "Muted"))
	if compact:
		pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pad.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var tagline := str(row.tagline).strip_edges() if row.get("tagline") is String else ""
		if not tagline.is_empty():
			var detail := Brand.label(tagline, "Muted")
			detail.max_lines_visible = 2
			detail.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			copy.add_child(detail)
	pad.add_child(copy)
	box.add_child(pad)
	card.add_child(box)
	_bind_open(card, uid)
	return card


func _bind_open(card: Control, uid: String) -> void:
	card.gui_input.connect(func (event: InputEvent) -> void:
		var click := event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT
		if click or event.is_action_pressed("ui_accept"):
			Shell.show_listing(uid, false)
	)


func _purchase_card(uid: String, name: String, body: Dictionary, snap: Dictionary, _launch_if_owned: bool) -> PanelContainer:
	var card := Brand.panel()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	var free := bool(snap.get("free", false))
	var owned := bool(snap.get("owned", false))
	var team := bool(snap.get("team_access", false))
	# A price is only shown where the game can be bought.
	var may_buy := LabPolicy.may_buy(LabPolicy.active()) and Session.can_show_purchase(body)
	if not team and (free or (may_buy and not bool(snap.get("join", false))) or (owned and not Session.payments_disabled(body))):
		var amount := Brand.label("Free" if free else _money(_int_field(body, ["price_cents"])), "PageTitle")
		amount.add_theme_font_size_override("font_size", 28)
		box.add_child(amount)
	var extras: Array = []
	if owned or team or free:
		var seat := str(snap.get("seat", ""))
		if team:
			box.add_child(Brand.status_pill("Team access", "accent"))
		else:
			box.add_child(Brand.status_pill("In your library" if owned else "Free to play", "ok"))
		if seat != "":
			box.add_child(Brand.status_pill(seat, "accent"))
		box.add_child(_fill_button(_press("Play", "PrimaryButton", func () -> void:
			Shell.show_play_card(uid)
		)))
		if not LabPolicy.chat_disabled():
			extras.append(_press("Chat", "QuietButton", func () -> void:
				Shell.open_chat_game(uid)
			))
		if bool(snap.get("may_write", false)):
			extras.append(_press("Review", "QuietButton", func () -> void:
				Shell.show_review(uid)
			))
			extras.append(_press("Report a bug", "QuietButton", func () -> void:
				Shell.show_bug(uid)
			))
	else:
		if bool(snap.get("join", false)):
			var url := Session.store_url(body)
			box.add_child(_line(Session.no_access_text(body)))
			if url != "" and not LabPolicy.store_hidden():
				box.add_child(_fill_button(_press("Open store page", "PrimaryButton", func () -> void:
					_open_store_page(url)
				)))
		elif may_buy:
			box.add_child(_fill_button(_press("Buy", "PrimaryButton", func () -> void:
				Shell.show_checkout(uid)
			)))
		else:
			if Session.payments_disabled(body):
				box.add_child(_line(Session.payment_error(body)))
			else:
				box.add_child(Brand.status_pill("Not in your library", "muted"))
		if bool(snap.get("may_write", false)):
			extras.append(_press("Review", "QuietButton", func () -> void:
				Shell.show_review(uid)
			))
			extras.append(_press("Report a bug", "QuietButton", func () -> void:
				Shell.show_bug(uid)
			))
	if not extras.is_empty():
		box.add_child(_quiet_stack(extras))
	card.add_child(box)
	return card


## Downloading a particular build and following a channel are separate.
## A promotion may only appear in the refreshed file list after a follow.
func _team_builds(box: VBoxContainer, uid: String, listing: Dictionary, state: String) -> void:
	var followed := str(listing.get("channel", "stable")).to_lower()
	var rows: Variant = listing.get("files", [])
	box.add_child(Brand.label("Build channels", "Section"))
	if Session.can_follow_channel():
		box.add_child(_line("Following %s for this game. Changing the channel applies to your account and leaves installed files alone." % followed.capitalize()))
		var choices := HFlowContainer.new()
		box.add_child(choices)
		for channel: String in Session.FOLLOW_CHANNELS:
			if channel == followed:
				continue
			choices.add_child(_press("Follow " + channel.capitalize(), "Button", func () -> void:
				var problem := Session.follow_team_channel(uid, channel)
				Shell.show_play_card(uid)
				if problem != "":
					_note(problem)
			))
	if state == "running":
		box.add_child(_line("Stop the game to switch builds."))
		return
	var builds := HFlowContainer.new()
	box.add_child(builds)
	for channel: String in Installs.CHANNELS:
		if Installs.pick_from_rows(rows, channel, Installs.os_name()) == "":
			continue
		var label := "Install " + channel.capitalize()
		builds.add_child(_press(label, "PrimaryButton" if channel == followed else "Button", func () -> void:
			Shell.confirm_install(uid, channel)
		))
	if (followed in Session.FOLLOW_CHANNELS and not LabPolicy.store_hidden() and Session.browser_open(uid)
			and Installs.pick_from_rows(rows, followed, "web") != ""):
		builds.add_child(_press("Play in your browser", "Button", func () -> void:
			_open_store_page(Installs.browser_url(uid))
		))
	if builds.get_child_count() == 0:
		box.add_child(_line(Installs.missing_text(followed, rows, Installs.os_name()) if rows is Array else "No builds are available."))


func _owned_row(row: Dictionary) -> void:
	var uid := str(row.get("game_uid", ""))
	var name := str(row.get("name", uid))
	var card := Brand.panel()
	var row_box := HBoxContainer.new()
	row_box.add_theme_constant_override("separation", 14)
	var thumb := Brand.cover(name, 92, false, StoreInfo.thumb_url(row))
	if StoreInfo.thumb_url(row) == "" and not Session.ui_preview_active():
		# Navigating back or retrying can dispose of the card before the reply.
		var target: WeakRef = weakref(thumb)
		Images.details(uid, func (doc: Dictionary) -> void:
			var cover_node := target.get_ref() as Control
			if cover_node != null:
				Brand.apply_cover_image(cover_node, StoreInfo.thumb_url(doc))
		)
	thumb.custom_minimum_size = Vector2(164, 92)
	thumb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row_box.add_child(thumb)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	var title := Brand.label(name, "Section")
	title.add_theme_font_size_override("font_size", 16)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	var pills := HFlowContainer.new()
	pills.add_theme_constant_override("h_separation", 8)
	var choices := Installs.installed_actions(uid)
	var offer: Dictionary = choices.offer
	pills.add_child(Brand.status_pill(_library_state(uid, offer), _library_tone(uid, offer)))
	if row.get("can_manage") == true or Session.is_team_row(row):
		pills.add_child(Brand.status_pill("Team access", "accent"))
	var seat := Session.seat_label(row)
	if seat != "":
		pills.add_child(Brand.status_pill(seat, "accent"))
	var played := StoreInfo.play_time_text(int(row.get("play_seconds", 0)))
	if played != "":
		pills.add_child(Brand.label(played, "Muted"))
	box.add_child(pills)
	var state := Installs.status(uid)
	# The picker loads fresh files when opened. Avoid one inventory call per team game.
	var team: bool = row.get("can_manage") == true and Session.library_is_live()
	var closed := Session.no_install_text(uid)
	var lock := Session.safety_lock(uid)
	var turned_off := not lock.is_empty()
	if not turned_off:
		lock = Session.sale_notice(uid)
	if not lock.is_empty():
		box.add_child(_lock_box(lock))
	var ask := state == "stopped" and not team and closed == ""
	var listing := Session.files(uid) if ask else {}
	var missing := Installs.no_download_text(listing, "", uid) if ask else ""
	var in_browser := state == "stopped" and not team and Installs.plays_in_browser(listing, uid)
	if missing != "" and not in_browser:
		box.add_child(_line(missing))
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 8)
	if turned_off or (closed != "" and state == "stopped" and not in_browser):
		pass
	elif team and state == "stopped":
		actions.add_child(_press("Choose build", "PrimaryButton", func () -> void:
			Shell.show_play_card(uid)
		))
	elif in_browser or (state == "installed" and choices.browser):
		actions.add_child(_press("Play in your browser", "PrimaryButton", func () -> void:
			_open_store_page(Installs.browser_url(uid))
		))
	elif state == "stopped" and missing == "":
		actions.add_child(_press("Install", "PrimaryButton", func () -> void:
			Shell.install_game(uid, "")
		))
	elif state == "installed" and choices.play and not Installs.is_mod(uid):
		actions.add_child(_press("Play", "PrimaryButton", func () -> void:
			_launch(uid)
		))
	if not offer.is_empty():
		var update_channel := str(offer.get("channel", "stable"))
		actions.add_child(_press(Installs.offer_label(offer), "Button", func () -> void:
			Shell.install_game(uid, update_channel)
		))
	if not team or state != "stopped":
		actions.add_child(_press("Build channels" if team else "Details", "Button", func () -> void:
			Shell.show_play_card(uid)
		))
	if state != "stopped":
		actions.add_child(_press("Uninstall", "QuietButton", func () -> void:
			_confirm_uninstall(uid, name)
		))
	box.add_child(actions)
	row_box.add_child(box)
	card.add_child(row_box)
	_body.add_child(card)


func _library_state(uid: String, offer: Dictionary) -> String:
	if not offer.is_empty():
		return "%s available" % str(offer["channel"]).capitalize() if offer.has("from") else "Update available"
	match Installs.status(uid):
		"installed":
			return "Installed"
		"stopped":
			return "Not installed"
		"running":
			return "Running"
		_:
			return Installs.status(uid)


## Starts an installed game and says plainly what happened.
func _launch(uid: String) -> void:
	var result := Installs.launch(uid)
	if bool(result.get("ok", false)):
		_note("Started. It opens in its own window.")
	else:
		_note(_err(result))


# _screensaver_note reports a screensaver action. ok_text is shown when Windows took the request.
func _screensaver_note(result: Dictionary, ok_text: String) -> void:
	if bool(result.get("ok", false)):
		_note(ok_text)
	else:
		_note(_err(result))


func _library_tone(uid: String, offer: Dictionary) -> String:
	if not offer.is_empty() or Installs.status(uid) == "running":
		return "accent"
	if Installs.status(uid) == "installed":
		return "ok"
	return "muted"


func _confirm_uninstall(uid: String, name: String) -> void:
	if Installs.install_in_progress(uid):
		_note("Wait for the install to finish")
		return
	var running := Installs.is_running(uid)
	Confirm.ask("uninstall", "Uninstall %s?" % name, Installs.uninstall_prompt(name, running, not Installs.mods_of(uid).is_empty()), func () -> void:
		var result := Installs.uninstall(uid, true)
		if not bool(result.get("ok", false)):
			_note(_err(result))
			return
		Shell.show_page("library")
	)


func _installed_name(uid: String) -> String:
	var title := str(Installs.read_record(uid).get("title", ""))
	if title == "":
		title = Session.game_title(uid)
	var name := Session.display_name(title, uid)
	# An old install with no saved title. Say what it is instead of "This game".
	return "Installed game" if name == "This game" else name


func _revoked_row(uid: String) -> void:
	var name := _installed_name(uid)
	var card := Brand.panel()
	var row_box := HBoxContainer.new()
	row_box.add_theme_constant_override("separation", 14)
	var thumb := Brand.cover(name, 92)
	thumb.custom_minimum_size = Vector2(164, 92)
	thumb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row_box.add_child(thumb)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	box.add_child(Brand.label(name, "Section"))
	box.add_child(Brand.status_pill("No longer in your library", "muted"))
	box.add_child(_press("Uninstall", "QuietButton", func () -> void:
		_confirm_uninstall(uid, name)
	))
	row_box.add_child(box)
	card.add_child(row_box)
	_body.add_child(card)


func _heading(text: String) -> Label:
	return Brand.label(text, "Section")


func _kind(text: String) -> String:
	match text:
		"Uninstall":
			return "DangerButton"
		"Play", "Buy", "Install", "Launch", "Add funds", "Search", "Sign in", "Try again", "Open store page", "Publish review", "Send report", "Redeem", "Pay with balance":
			return "PrimaryButton"
		_:
			return "Button"


func _press(text: String, variation: String, action: Callable) -> Button:
	var button := Brand.button(text, variation)
	button.pressed.connect(action)
	return button


func _action(text: String, action: Callable) -> void:
	var host := _host()
	if _actions == null or not is_instance_valid(_actions) or _actions.get_parent() != host:
		_actions = HFlowContainer.new()
		_actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_actions.add_theme_constant_override("h_separation", 8)
		_actions.add_theme_constant_override("v_separation", 8)
		host.add_child(_actions)
	_actions.add_child(_press(text, _kind(text), action))


func _line(text: String) -> Label:
	return Brand.label(text, "Body")


func _clear() -> void:
	_actions = null
	_action_host = null
	_grids = []
	if _body == null:
		return
	for child in _body.get_children():
		_body.remove_child(child)
		# A pressed button is still emitting while the page is rebuilt, so it is freed after the signal.
		child.queue_free()


func _rows(body: Dictionary, keys: Array) -> Array:
	for key in keys:
		if body.get(key) is Array:
			return body[key]
	return []


func _err(result: Dictionary) -> String:
	return Session.error_text(result)

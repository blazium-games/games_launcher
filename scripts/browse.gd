extends VBoxContainer
## Each visit owns its requests. A response for a replaced page cannot update another search.
const Brand := preload("res://scripts/brand.gd")
const PAGE_SIZE := 24
const PREFETCH_PX := 280

var _scroll: ScrollContainer
var _field := LineEdit.new()
var _cards := GridContainer.new()
var _count := Label.new()
var _message := Label.new()
var _more := Brand.button("Load more")
var _grid_button: Button
var _list_button: Button
var _fetch: Callable
var _card: Callable
var _query := ""
var compact := false
var _rows: Array = []
var _seen := {}
var _next := 1
var _total := -1
var _busy := false
var _failed := false
var _settling := false


func setup(scroll: ScrollContainer, query: String, fetch: Callable, card: Callable, saved: Dictionary) -> void:
	_scroll = scroll
	_query = query.strip_edges()
	_fetch = fetch
	_card = card
	compact = bool(saved.get("compact", false))
	add_theme_constant_override("separation", 14)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 10)
	add_child(bar)
	_field.name = "GameSearch"
	_field.tooltip_text = "Search games (Ctrl+F)"
	_field.text = _query
	_field.placeholder_text = "Search games"
	_field.clear_button_enabled = true
	_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_field.custom_minimum_size = Vector2(120, 40)
	_field.text_submitted.connect(_submit)
	_field.text_changed.connect(func (text: String) -> void:
		if text.is_empty() and not _query.is_empty():
			_submit("")
	)
	bar.add_child(_field)
	var search := Brand.button("Search", "PrimaryButton")
	search.pressed.connect(func () -> void: _submit(_field.text))
	bar.add_child(search)
	if _query != "":
		var reset := Brand.button("All games")
		reset.pressed.connect(func () -> void: _submit(""))
		bar.add_child(reset)

	var view := HBoxContainer.new()
	view.add_theme_constant_override("separation", 6)
	add_child(view)
	_count.theme_type_variation = "Muted"
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.add_child(_count)
	_grid_button = _view_button("Grid", false)
	_list_button = _view_button("List", true)
	view.add_child(_grid_button)
	view.add_child(_list_button)
	_cards.add_theme_constant_override("h_separation", 16)
	_cards.add_theme_constant_override("v_separation", 16)
	add_child(_cards)
	_message.theme_type_variation = "Muted"
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_message)
	_more.custom_minimum_size = Vector2(140, 40)
	_more.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_more.pressed.connect(_load_next)
	add_child(_more)
	resized.connect(_layout)
	_scroll.get_v_scroll_bar().value_changed.connect(_near_end.unbind(1))
	_scroll.resized.connect(_near_end)
	if saved.has("rows"):
		_next = saved.next
		_total = saved.total
		_rows = saved.rows
		for row in _rows:
			_seen[row.uid] = true
		_render()
		_settle(saved.offset)
	else:
		_render()
		_field.grab_focus()
		_field.caret_column = _query.length()
		_load_next()


func snapshot() -> Dictionary:
	return {"query": _query, "compact": compact, "rows": _rows.duplicate(), "next": _next,
			"total": _total, "offset": _scroll.scroll_vertical}


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.is_command_or_control_pressed() and event.keycode == KEY_F:
		get_viewport().set_input_as_handled()
		_scroll.scroll_vertical = 0
		_field.grab_focus()
		_field.select_all()


func _submit(text: String) -> void:
	Shell.show_search(text.strip_edges())


func _view_button(text: String, use_list: bool) -> Button:
	var button := Brand.button(text)
	button.custom_minimum_size = Vector2(74, 34)
	button.pressed.connect(func () -> void:
		if compact == use_list:
			return
		compact = use_list
		_render()
		_settle(0)
	)
	return button


func _render() -> void:
	_grid_button.theme_type_variation = "Button" if compact else "PrimaryButton"
	_list_button.theme_type_variation = "PrimaryButton" if compact else "Button"
	for child in _cards.get_children():
		_cards.remove_child(child)
		child.queue_free()
	for row in _rows:
		_cards.add_child(_card.call(row, compact))
	_layout()
	_status()


func _clear_spacers() -> void:
	while _cards.get_child_count() > _rows.size():
		var spacer := _cards.get_child(-1)
		_cards.remove_child(spacer)
		spacer.queue_free()


func _layout() -> void:
	var cols := 1 if compact or size.x < 640 else (2 if size.x < 980 else 3)
	_cards.columns = cols
	# Empty columns collapse when fewer games than columns match.
	_clear_spacers()
	if not _rows.is_empty():
		while _cards.get_child_count() < cols:
			var spacer := Control.new()
			spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_cards.add_child(spacer)


func _near_end() -> void:
	if not is_inside_tree() or _busy or _failed or _settling or _next == 0:
		return
	var bar := _scroll.get_v_scroll_bar()
	if bar.value + bar.page + PREFETCH_PX >= bar.max_value:
		_load_next()


func _settle(offset := -1) -> void:
	_settling = true
	# Allow the new rows and the parent ScrollContainer to update their ranges.
	await get_tree().process_frame
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if not is_inside_tree():
		return
	if offset >= 0:
		_scroll.scroll_vertical = offset
	_settling = false
	_near_end()


func _load_next() -> void:
	if not is_inside_tree() or _busy or _next == 0:
		return
	_busy = true
	_failed = false
	_status()
	_fetch.call(_query, _next, PAGE_SIZE, _received.bind(_next))


func _received(body: Dictionary, page: int) -> void:
	if not is_inside_tree() or not _busy or page != _next:
		return
	_busy = false
	var games = body.get("games")
	if not Session.ok(body) or not games is Array or int(body.get("page", page)) != page:
		_failed = true
		_status()
		return
	# Remove the filler cells before appending. The public feed can shift between pages.
	_clear_spacers()
	for row in games:
		if not row is Dictionary:
			continue
		var uid = row.get("uid")
		if not uid is String or uid.strip_edges() == "" or _seen.has(uid):
			continue
		_seen[uid] = true
		_rows.append(row)
		_cards.add_child(_card.call(row, compact))
	_total = int(body.get("total", -1))
	# A visibility filter can leave a short or empty page before the last one.
	var has_more: bool = games.size() >= PAGE_SIZE
	if body.has("total_pages"):
		has_more = page < int(body.total_pages)
	_next = page + 1 if has_more else 0
	_layout()
	_status()
	_settle()


func _status() -> void:
	var n := _rows.size()
	_count.text = "1 game" if n == 1 else Locale.say("{0} games", [n])
	if _next != 0 and _total > n:
		_count.text = Locale.say("{0} of {1} games", [n, _total])
	_more.visible = _next != 0 and not _busy
	_more.text = "Retry" if _failed else "Load more"
	if _failed:
		_message.text = "Could not load games. Check your connection and try again."
	elif _busy:
		_message.text = "Loading games…"
	elif _next == 0 and n == 0:
		_message.text = "No games found. Try a different search." if _query != "" else "No games available."
	elif _next == 0 and n > PAGE_SIZE:
		_message.text = "End of results"
	else:
		_message.text = ""
	_message.visible = _message.text != ""

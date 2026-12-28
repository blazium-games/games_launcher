extends SceneTree
## The page runs against a controlled feed, with no live account, downloads or store requests.

var failed := false
var checks := 0
var session: Node
var shell: Node
var main: Control
var requests: Array = []
var replies: Array[Callable] = []


func _init() -> void:
	call_deferred("_run")


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failed = true
		push_error(message)


func settle() -> void:
	for i in 6:
		await process_frame


func _fetch(query: String, page: int, size: int, done: Callable) -> void:
	requests.append([query, page, size])
	replies.append(done)


func _run() -> void:
	session = root.get_node("Session")
	shell = root.get_node("Shell")
	session.enable_ui_preview()
	shell.show_page("search")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	check(main._nav.has("search"), "Browse is available")
	check(main._browse._rows.size() == 4, "Browse shows all preview titles")
	main._browse._field.text_submitted.emit("  Harbor ")
	await settle()
	check(main._browse._field.text == "Harbor" and main._browse._rows.size() == 1, "Enter submits a trimmed search")
	main._browse._field.text_changed.emit("")
	await settle()
	check(main._browse._query == "" and main._browse._rows.size() == 4, "clearing a query restores all games")
	shell.show_search("no such sample game")
	await settle()
	check(main._browse._message.text.contains("No games found") and not main._browse._more.visible, "empty search stops")

	# Use the real cards, layout and scroll signals, holding each response for assertions.
	var page: Control = main._browse
	page._fetch = _fetch
	page._next = 1
	page._query = "test"
	page._load_next()
	page._load_next()
	check(requests == [["test", 1, 24]], "only one request can run at once")
	var games := []
	for i in 24:
		games.append({"uid": "sample-%d" % i, "name": "Game %d" % i})
	replies[0].call({"page": 1, "total_pages": 3, "total": 26, "games": games})
	await settle()
	check(page._cards.get_child_count() == 24 and requests.size() == 1, "no eager second page")
	main._scroll.scroll_vertical = 100000
	await settle()
	check(requests.back() == ["test", 2, 24], "scrolling to the end requests the next page")
	replies.back().call({})
	await settle()
	check(page._more.visible and page._more.text == "Retry" and page._rows.size() == 24 and requests.size() == 2, "failures preserve results and wait for retry")
	page._more.pressed.emit()
	check(requests.size() == 3 and requests.back()[1] == 2, "retry uses the same page")
	replies.back().call({"page": 2, "total_pages": 3, "games": []})
	await settle()
	check(requests.size() == 4 and requests.back()[1] == 3, "an empty filtered page does not hide later results")
	replies.back().call({"page": 3, "total_pages": 3, "games": [games[0], null, {}, {"uid": "sample-harbor", "name": "Harbor"}]})
	await settle()
	check(page._rows.size() == 25 and page._next == 0, "ignore duplicates and malformed rows")
	check(not page._more.visible and page._message.text == "End of results", "last page is final")
	page._list_button.pressed.emit()
	await settle()
	check(page.compact and page._cards.columns == 1 and page._rows.size() == 25, "list view keeps all rows")
	main._scroll.scroll_vertical = 350
	await settle()
	var offset: int = main._scroll.scroll_vertical
	var action := InputEventAction.new()
	action.action = "ui_accept"
	action.pressed = true
	var images: Node = root.get_node("Images")
	images._json_memory["/api/v1/public/games/sample-harbor"] = {}
	images._json_memory["/api/v1/public/games/sample-harbor/press"] = {}
	page._cards.get_child(24).gui_input.emit(action)
	await settle()
	check(main._page == "listing" and shell.pending_extra.uid == "sample-harbor", "keyboard opens the selected game")
	main._body.get_child(0).pressed.emit()
	await settle()
	page = main._browse
	check(page._rows.size() == 25 and page.compact and page._field.text == "test", "back restores results, query and view")
	check(offset > 0 and main._scroll.scroll_vertical == offset, "back restores scroll position")
	page._fetch = _fetch
	page._next = 4
	page._load_next()
	shell.show_search("Lane")
	var late: Callable = replies.back()
	late.call({"page": 4, "games": games})
	await settle()
	check(main._browse._rows.size() == 1 and main._browse._rows[0].uid == "sample-lane", "old replies cannot overwrite a new search")
	main.queue_free()
	await process_frame
	print("Browse: %d checks, %s" % [checks, "FAILED" if failed else "ok"])
	quit(1 if failed else 0)

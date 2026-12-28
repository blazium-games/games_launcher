extends RefCounted
## Layout stand-ins for --ui-preview only.
## Session loads this with load(), and only after that flag. It is not an autoload,
## it has no class_name, and the export presets exclude it, so a normal launch
## never parses it.


func banner() -> String:
	return "Sample data for layout preview. Not a signed-in account."


func chat_line() -> String:
	return "sample_friend: Sample message for layout preview.\n"


func profile() -> Dictionary:
	return {"username": "sample_player", "display_name": "Sample Player"}


func accounts() -> Array:
	return [
		{"uid": "sample-1", "username": "sample_player", "display_name": "Sample Player", "avatar_url": "", "active": true, "needs_sign_in": false},
		{"uid": "sample-2", "username": "sample_studio", "display_name": "Sample Studio", "avatar_url": "", "active": false, "needs_sign_in": false},
		{"uid": "sample-3", "username": "sample_with_a_really_long_account_name", "display_name": "", "avatar_url": "", "active": false, "needs_sign_in": true},
	]


func wallet() -> Dictionary:
	return {"balance_cents": 2500, "credit_cents": 0, "available_cents": 2500}


func id(key: String) -> String:
	match key:
		"harbor":
			return "sample-harbor"
		"northline":
			return "sample-northline"
		"kit":
			return "sample-kit"
		"lane":
			return "sample-lane"
		"missing":
			return "missing-sample"
		"mod":
			return "sample-mod"
		"revoked":
			return "sample-revoked"
		"studio":
			return "sample_studio"
		"friend":
			return "sample_friend"
		"payment":
			return "sample-payment"
		"redeem":
			return "SAMPLE-KEY"
		_:
			return ""


func title(key: String) -> String:
	match key:
		"harbor":
			return "Harbor (sample)"
		"revoked":
			return "Revoked (sample)"
		_:
			return ""


func installed_build() -> String:
	return "sample-1"


func uninstall_detail() -> String:
	return "Harbor (sample) will be removed from this computer."


func public_user(username: String) -> Dictionary:
	return {"username": username, "display_name": "Sample Player"}


func price(game_uid: String) -> int:
	return int(_by_uid(game_uid).get("price_cents", 0))


func library(mode: String) -> Dictionary:
	if mode == "error":
		return {"success": false, "error": {"message": "Could not load your library. (sample)"}}
	var rows: Array = []
	if mode != "empty":
		for uid in ["sample-harbor", "sample-northline"]:
			var row := _by_uid(uid)
			rows.append({"game_uid": uid, "name": str(row.get("name", uid)), "username": str(row.get("username", ""))})
		rows.append({"game_uid": "sample-mod", "name": "Night Boats (sample mod)", "username": "sample_studio"})
	return {"library": rows}


func shelf(kind: String) -> Dictionary:
	var games: Array = []
	if kind == "featured":
		games = _rows()
	elif kind == "new":
		games = [_by_uid("sample-kit"), _by_uid("sample-lane")]
	elif kind == "recently_updated":
		games = [_by_uid("sample-northline")]
	return {"games": games}


func search(query: String) -> Array:
	var needle := query.strip_edges().to_lower()
	var games: Array = []
	for row in _rows():
		var name := str(row.get("name", "")).to_lower()
		if needle == "" or name.find(needle) >= 0:
			games.append(row)
	return games


func overview(uid: String) -> Dictionary:
	var row := _by_uid(uid)
	if row.is_empty():
		return {"success": false, "error": {"message": "Could not load this game. (sample)"}}
	var body := {
		"name": str(row.get("name", "")),
		"summary": str(row.get("summary", "")),
		"username": str(row.get("username", "")),
		"price_cents": int(row.get("price_cents", 0)),
		"donations_enabled": bool(row.get("donations_enabled", false)),
	}
	if uid == "sample-harbor":
		body["skus"] = [{"name": "Sample edition", "price_cents": 1999}]
	return body


func changelog(uid: String) -> Dictionary:
	if uid != "sample-harbor":
		return {}
	return {"changelogs": [{"title": "Sample update", "description": "Preview text for the changelog block."}]}


func files(uid: String) -> Dictionary:
	var os_name := "windows" if OS.get_name() == "Windows" else "linux"
	if uid == "sample-mod":
		return {
			"channel": "stable",
			"parent": {"uid": "sample-harbor"},
			"mod_settings": {"loader": "sample", "install_path": "mods/sample"},
			"files": [{"file_uid": "file-mod", "os": os_name, "channel": "stable", "downloadable": true, "latest": true}],
		}
	if _by_uid(uid).is_empty() and uid != "sample-revoked":
		return {"files": []}
	return {
		"channel": "stable",
		"files": [
			{"file_uid": "file-old", "os": os_name, "channel": "stable", "downloadable": true, "latest": false, "build_id": "sample-1"},
			{"file_uid": "file-new", "os": os_name, "channel": "stable", "downloadable": true, "latest": true, "build_id": "sample-2"},
		],
	}


func friends() -> Dictionary:
	return {
		"requests": [{"username": "sample_request", "uid": "req-sample"}],
		"outgoing": [{"username": "sample_outgoing"}],
		"friends": [
			{"username": "sample_friend", "presence": {"state": "playing", "game": {"name": "Harbor (sample)"}}},
			{"username": "sample_idle", "presence": {"state": "online"}},
		],
	}


func _rows() -> Array:
	return [
		{"uid": "sample-harbor", "game_uid": "sample-harbor", "name": "Harbor (sample)", "username": "sample_studio", "summary": "Sample listing used to preview the launcher. Not a real game.", "price_cents": 1299, "donations_enabled": false},
		{"uid": "sample-northline", "game_uid": "sample-northline", "name": "Northline (sample)", "username": "sample_studio", "summary": "Sample listing used to preview the launcher. Not a real game.", "price_cents": 0, "donations_enabled": false},
		{"uid": "sample-kit", "game_uid": "sample-kit", "name": "Field Kit (sample)", "username": "sample_maker", "summary": "Sample listing used to preview the launcher. Not a real game.", "price_cents": 499, "donations_enabled": false},
		{"uid": "sample-lane", "game_uid": "sample-lane", "name": "Lane (sample)", "username": "sample_maker", "summary": "Sample listing used to preview the launcher. Not a real game.", "price_cents": 0, "donations_enabled": true},
	]


func _by_uid(uid: String) -> Dictionary:
	for row in _rows():
		if str(row.get("uid", "")) == uid:
			return row
	return {}

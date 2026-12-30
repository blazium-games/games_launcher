extends RefCounted
## Turns the store's game documents into the short, plain facts the game page shows. Nothing here
## touches the network or the screen, so it is cheap to test with fixture documents.

const MAX_GALLERY := 12
const OS_NAMES := {"windows": "Windows", "linux": "Linux", "macos": "macOS", "web": "In your browser", "android": "Android", "ios": "iOS"}


## Static helpers cannot name an autoload. The store page preloads this script before autoloads exist.
static func _say(template: String, args: Array = [], gloss: Array = []) -> String:
	if not Engine.has_singleton("Locale"):
		return _fill(template, args)
	return str(Engine.get_singleton("Locale").call("say", template, args, gloss))


static func _note_csv(parts: Array, gloss_tokens: Array = []) -> String:
	if not Engine.has_singleton("Locale"):
		return _join(parts, ", ")
	return str(Engine.get_singleton("Locale").call("note_csv", parts, gloss_tokens))


static func _fill(template: String, args: Array) -> String:
	var values := {}
	for i in args.size():
		values[str(i)] = str(args[i])
	return template.format(values)


static func _join(parts: Array, separator: String) -> String:
	var packed := PackedStringArray()
	for part in parts:
		packed.append(str(part))
	return separator.join(packed)


static func find(node: Variant, keys: Array) -> Variant:
	if node is Dictionary:
		for key in keys:
			if (node as Dictionary).has(key) and str((node as Dictionary)[key]) != "":
				return (node as Dictionary)[key]
		for value in (node as Dictionary).values():
			var found = find(value, keys)
			if found != null:
				return found
	elif node is Array:
		for value in node:
			var found = find(value, keys)
			if found != null:
				return found
	return null


static func _text(node: Variant, keys: Array) -> String:
	var found = find(node, keys)
	return "" if found == null else str(found).strip_edges()


static func cover_url(doc: Dictionary) -> String:
	return _text(doc, ["cover_image", "thumbnail"])


static func thumb_url(doc: Dictionary) -> String:
	return _text(doc, ["thumbnail", "cover_image"])


## Screenshot links from either shape the store uses: a plain "gallery" list or "images" objects.
static func gallery(doc: Dictionary) -> Array:
	var out: Array = []
	var raw = find(doc, ["gallery"])
	if raw is Array:
		for item in raw:
			var link := ""
			if item is Dictionary:
				link = str((item as Dictionary).get("image", (item as Dictionary).get("url", "")))
			else:
				link = str(item)
			if link.begins_with("https://") and not out.has(link):
				out.append(link)
	var images = doc.get("images", null)
	if images is Array:
		for item in images:
			if item is Dictionary:
				var link := str((item as Dictionary).get("image", ""))
				if link.begins_with("https://") and not out.has(link):
					out.append(link)
	if out.size() > MAX_GALLERY:
		out.resize(MAX_GALLERY)
	return out


static func platforms(doc: Dictionary) -> Array:
	var out: Array = []
	var raw = find(doc, ["platforms"])
	if raw is Array:
		for item in raw:
			var os_name := ""
			if item is Dictionary:
				os_name = str((item as Dictionary).get("os", ""))
			else:
				os_name = str(item)
			var label := str(OS_NAMES.get(os_name.to_lower(), os_name.capitalize()))
			if label != "" and not out.has(label):
				out.append(label)
	return out


static func players_text(doc: Dictionary) -> String:
	var counts := _player_counts(doc)
	if counts.is_empty():
		return ""
	return _players_sentence(int(counts[0]), int(counts[1]), false)


static func _player_counts(doc: Dictionary) -> Array:
	var low := int(_number(find(doc, ["players_min"])))
	var high := int(_number(find(doc, ["players_max"])))
	if high <= 0 and low <= 0:
		return []
	if high <= 0:
		high = low
	if low <= 0:
		low = 1
	return [low, high]


## One sentence, including ", online", so the translation is not wrapped around English.
static func _players_sentence(low: int, high: int, online: bool) -> String:
	if low == high:
		if low == 1:
			return "1 player, online" if online else "1 player"
		if online:
			return _say("{0} players, online", [low])
		return _say("{0} players", [low])
	if online:
		return _say("{0} to {1} players, online", [low, high])
	return _say("{0} to {1} players", [low, high])


static func session_text(doc: Dictionary) -> String:
	var bucket := _text(doc, ["session_bucket"])
	var minutes := {"5m": "about 5 minutes", "15m": "about 15 minutes", "30m": "about 30 minutes", "1h": "about an hour", "2h": "a couple of hours", "long": "hours at a time"}
	return str(minutes.get(bucket, ""))


static func rating_text(doc: Dictionary) -> String:
	var reviews = find(doc, ["reviews"])
	if not (reviews is Dictionary):
		return ""
	var count := int(_number((reviews as Dictionary).get("count", 0)))
	if count <= 0:
		return "No reviews yet"
	var enjoyed := int(_number((reviews as Dictionary).get("enjoyed", 0)))
	var percent := int(round(100.0 * float(enjoyed) / float(count)))
	if count == 1:
		return _say("{0}% enjoyed it ({1} review)", [percent, count])
	return _say("{0}% enjoyed it ({1} reviews)", [percent, count])


static func _list(doc: Dictionary, key: String) -> Array:
	var raw = find(doc, [key])
	var out: Array = []
	if raw is Array:
		for item in raw:
			var text := str(item).strip_edges()
			if text != "":
				out.append(text.replace("_", " "))
	return out


static func _number(value: Variant) -> float:
	if value is int or value is float:
		return float(value)
	return str(value).to_float() if value != null else 0.0


## Label and value pairs, in the order a person decides on a game. Empty values are left out.
static func facts(doc: Dictionary) -> Array:
	var rows: Array = []
	var plats := platforms(doc)
	if not plats.is_empty():
		rows.append(["Plays on", _note_csv(plats, ["Windows", "Linux", "macOS", "In your browser", "Android", "iOS"])])
	var counts := _player_counts(doc)
	var net := _text(doc, ["net"])
	if not counts.is_empty():
		rows.append(["Players", _players_sentence(int(counts[0]), int(counts[1]), net == "online")])
	var session := session_text(doc)
	if session != "":
		rows.append(["A session lasts", session])
	var genres := _list(doc, "genres")
	if not genres.is_empty():
		rows.append(["Genre", ", ".join(genres)])
	var rating := rating_text(doc)
	if rating != "":
		rows.append(["Players say", rating])
	var status := _text(doc, ["status"])
	if status != "":
		rows.append(["Stage", status.replace("_", " ").capitalize()])
	var ai := _list(doc, "ai_uses")
	if not ai.is_empty():
		rows.append(["Made with AI help", ", ".join(ai)])
	var warnings := _list(doc, "content_warnings")
	if bool(find(doc, ["adult"]) == true):
		warnings.append("adults only")
	if not warnings.is_empty():
		rows.append(["Content notes", _note_csv(warnings, ["adults only"])])
	return rows


static func tags(doc: Dictionary) -> Array:
	var out := _list(doc, "tags")
	if out.size() > 12:
		out.resize(12)
	return out


static func trailer_url(press_doc: Dictionary) -> String:
	var link := _text(press_doc, ["trailer_url"])
	return link if link.begins_with("https://") and link.length() < 2048 else ""


## Other places a game lives (a website or other stores), as {label, url} with https links only.
static func links(details_doc: Dictionary, press_doc: Dictionary) -> Array:
	var out: Array = []
	var site := _text(press_doc, ["website_url"])
	if site.begins_with("https://"):
		out.append({"label": "Website", "url": site})
	var raw = find(details_doc, ["store_links"])
	if raw is Array:
		for item in raw:
			if item is Dictionary:
				var url := str((item as Dictionary).get("url", (item as Dictionary).get("link", "")))
				var label := str((item as Dictionary).get("label", (item as Dictionary).get("store", (item as Dictionary).get("name", "Store page"))))
				if url.begins_with("https://") and url.length() < 2048:
					out.append({"label": label.capitalize() if label == label.to_lower() else label, "url": url})
	return out


static func similar(details_doc: Dictionary) -> Array:
	var out: Array = []
	var raw = find(details_doc, ["similar"])
	if raw is Array:
		for item in raw:
			if item is Dictionary:
				var uid := str((item as Dictionary).get("uid", (item as Dictionary).get("game_uid", "")))
				var name := str((item as Dictionary).get("name", uid))
				if uid != "":
					out.append({"uid": uid, "name": name})
	if out.size() > 6:
		out.resize(6)
	return out


## "Played 3 h 20 min" for a library row. Nothing before the first minute.
static func play_time_text(seconds: int) -> String:
	if seconds < 60:
		return ""
	var minutes := seconds / 60
	if minutes < 60:
		return _say("Played {0} min", [minutes])
	var hours := minutes / 60
	var rest := minutes % 60
	return _say("Played {0} h", [hours]) if rest == 0 else _say("Played {0} h {1} min", [hours, rest])


## "45.8 MB" for a download. Whole bytes and KB stay whole, bigger sizes get one decimal.
static func bytes_text(n: int) -> String:
	if n < 1024:
		return "%d B" % n
	if n < 1024 * 1024:
		return "%d KB" % (n / 1024)
	if n < 1024 * 1024 * 1024:
		return "%.1f MB" % (float(n) / (1024.0 * 1024.0))
	return "%.2f GB" % (float(n) / (1024.0 * 1024.0 * 1024.0))

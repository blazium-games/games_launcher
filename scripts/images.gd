extends Node
## Loads store pictures without ever blocking the window. A picture is fetched once, checked
## (it must really be a PNG, JPEG or WebP of a sane size), kept on disk for a week, and handed to
## whoever asked. Anything that goes wrong gives the caller null, and the caller keeps its
## placeholder. Also reads the two public store documents the game page needs.

const MAX_BYTES := 8 * 1024 * 1024
const MAX_SIDE := 8192
const SHOW_SIDE := 1600
const MAX_PARALLEL := 4
const CACHE_DIR := "user://image_cache"
const CACHE_TTL_SEC := 7 * 24 * 3600
const MAX_CACHE_FILES := 300
const FAIL_RETRY_MSEC := 60000
const TIMEOUT_SEC := 20.0
const API_BASE := "https://api.blazium.online"
const HOSTS := ["blazium.online", "blazium.games", "blazium.app", "digitaloceanspaces.com"]

var _memory: Dictionary = {}
var _failed: Dictionary = {}
var _waiting: Dictionary = {}
var _queue: Array = []
var _active := 0
var _json_memory: Dictionary = {}
var _json_waiting: Dictionary = {}


func _ready() -> void:
	prune_cache()


## Only https pictures from the store's own hosts. A developer cannot make the launcher call out to
## an address of their choosing just by naming it in a listing.
func allowed_url(url: String) -> bool:
	var text := url.strip_edges()
	if not text.begins_with("https://") or text.length() > 2048 or text.contains("\n") or text.contains(" "):
		return false
	var host := text.trim_prefix("https://").split("/")[0].split("?")[0].split("#")[0].to_lower()
	if host.is_empty() or host.contains("@") or host.begins_with("[") or host.contains(":"):
		return false
	for allowed in HOSTS:
		if host == allowed or host.ends_with("." + allowed):
			return true
	return false


## A picture keeps one file however its signed link changes, so the query string is not part of it.
func cache_key(url: String) -> String:
	var text := url.strip_edges().split("#")[0].split("?")[0]
	return text.to_lower().sha256_text()


## "png", "jpg", "webp", or "" when the bytes are not a picture the launcher shows.
func sniff(bytes: PackedByteArray) -> String:
	if bytes.size() >= 8 and bytes[0] == 0x89 and bytes[1] == 0x50 and bytes[2] == 0x4E and bytes[3] == 0x47:
		return "png"
	if bytes.size() >= 3 and bytes[0] == 0xFF and bytes[1] == 0xD8 and bytes[2] == 0xFF:
		return "jpg"
	if bytes.size() >= 12 and bytes[0] == 0x52 and bytes[1] == 0x49 and bytes[2] == 0x46 and bytes[3] == 0x46 and bytes[8] == 0x57 and bytes[9] == 0x45 and bytes[10] == 0x42 and bytes[11] == 0x50:
		return "webp"
	return ""


## Decodes a downloaded file, or returns null for anything that is not a plain, reasonably sized picture.
func decode(bytes: PackedByteArray) -> Image:
	if bytes.is_empty() or bytes.size() > MAX_BYTES:
		return null
	var image := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match sniff(bytes):
		"png":
			err = image.load_png_from_buffer(bytes)
		"jpg":
			err = image.load_jpg_from_buffer(bytes)
		"webp":
			err = image.load_webp_from_buffer(bytes)
	if err != OK or image.is_empty():
		return null
	if image.get_width() > MAX_SIDE or image.get_height() > MAX_SIDE:
		return null
	if image.get_width() > SHOW_SIDE:
		var scale := float(SHOW_SIDE) / float(image.get_width())
		image.resize(SHOW_SIDE, maxi(1, int(round(float(image.get_height()) * scale))), Image.INTERPOLATE_LANCZOS)
	return image


## Calls done(texture) once, later. The texture is null when the picture is not available.
func fetch(url: String, done: Callable) -> void:
	var key := cache_key(url)
	if not allowed_url(url):
		done.call_deferred(null)
		return
	if _memory.has(key):
		done.call_deferred(_memory[key])
		return
	if _failed.has(key) and Time.get_ticks_msec() - int(_failed[key]) < FAIL_RETRY_MSEC:
		done.call_deferred(null)
		return
	var cached := _from_disk(key)
	if cached != null:
		_memory[key] = cached
		done.call_deferred(cached)
		return
	if _waiting.has(key):
		(_waiting[key] as Array).append(done)
		return
	_waiting[key] = [done]
	_queue.append({"url": url.strip_edges(), "key": key})
	_pump()


func _pump() -> void:
	while _active < MAX_PARALLEL and not _queue.is_empty():
		var job: Dictionary = _queue.pop_front()
		_active += 1
		_download(str(job["url"]), str(job["key"]))


func _download(url: String, key: String) -> void:
	var http := HTTPRequest.new()
	http.body_size_limit = MAX_BYTES
	http.timeout = TIMEOUT_SEC
	http.max_redirects = 3
	add_child(http)
	http.request_completed.connect(func (result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		http.queue_free()
		_active -= 1
		var texture: Texture2D = null
		if result == HTTPRequest.RESULT_SUCCESS and code == 200:
			var image := decode(body)
			if image != null:
				texture = ImageTexture.create_from_image(image)
				_memory[key] = texture
				_to_disk(key, body)
		if texture == null:
			_failed[key] = Time.get_ticks_msec()
		var callbacks: Array = _waiting.get(key, [])
		_waiting.erase(key)
		for done in callbacks:
			if (done as Callable).is_valid():
				(done as Callable).call(texture)
		_pump()
	)
	var err := http.request(url, PackedStringArray(["User-Agent: BlaziumLauncher", "Accept: image/png,image/jpeg,image/webp"]))
	if err != OK:
		http.queue_free()
		_active -= 1
		_failed[key] = Time.get_ticks_msec()
		var callbacks: Array = _waiting.get(key, [])
		_waiting.erase(key)
		for done in callbacks:
			if (done as Callable).is_valid():
				(done as Callable).call_deferred(null)
		call_deferred("_pump")


func _path(key: String) -> String:
	return "%s/%s.img" % [CACHE_DIR, key]


func _from_disk(key: String) -> Texture2D:
	var path := _path(key)
	if not FileAccess.file_exists(path):
		return null
	if int(Time.get_unix_time_from_system()) - int(FileAccess.get_modified_time(path)) > CACHE_TTL_SEC:
		DirAccess.remove_absolute(path)
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var image := decode(file.get_buffer(mini(int(file.get_length()), MAX_BYTES + 1)))
	file.close()
	if image == null:
		DirAccess.remove_absolute(path)
		return null
	return ImageTexture.create_from_image(image)


func _to_disk(key: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var file := FileAccess.open(_path(key), FileAccess.WRITE)
	if file == null:
		return
	file.store_buffer(bytes)
	file.close()


## Keeps the cache to the newest MAX_CACHE_FILES pictures.
func prune_cache() -> int:
	var dir := DirAccess.open(CACHE_DIR)
	if dir == null:
		return 0
	var files: Array = []
	for name in dir.get_files():
		if name.ends_with(".img"):
			files.append({"path": "%s/%s" % [CACHE_DIR, name], "at": FileAccess.get_modified_time("%s/%s" % [CACHE_DIR, name])})
	if files.size() <= MAX_CACHE_FILES:
		return 0
	files.sort_custom(func (a: Dictionary, b: Dictionary) -> bool: return int(a["at"]) > int(b["at"]))
	var removed := 0
	for i in range(MAX_CACHE_FILES, files.size()):
		DirAccess.remove_absolute(str(files[i]["path"]))
		removed += 1
	return removed


## Public store documents (no account needed). done(dictionary) gets {} when the service did not answer.
func public_json(path: String, done: Callable, cache := true) -> void:
	if not path.begins_with("/api/v1/public/") or path.contains(" ") or path.contains("\n"):
		done.call_deferred({})
		return
	if cache and _json_memory.has(path):
		done.call_deferred(_json_memory[path])
		return
	if _json_waiting.has(path):
		(_json_waiting[path] as Array).append(done)
		return
	_json_waiting[path] = [done]
	var http := HTTPRequest.new()
	http.body_size_limit = 2 * 1024 * 1024
	http.timeout = TIMEOUT_SEC
	http.max_redirects = 2
	add_child(http)
	http.request_completed.connect(func (result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		http.queue_free()
		var parsed: Dictionary = {}
		if result == HTTPRequest.RESULT_SUCCESS and code == 200:
			var json = JSON.parse_string(body.get_string_from_utf8())
			if json is Dictionary:
				var inner = (json as Dictionary).get("data", json)
				parsed = inner if inner is Dictionary else {}
		if cache and not parsed.is_empty():
			_json_memory[path] = parsed
		var callbacks: Array = _json_waiting.get(path, [])
		_json_waiting.erase(path)
		for done_cb in callbacks:
			if (done_cb as Callable).is_valid():
				(done_cb as Callable).call(parsed)
	)
	if http.request(API_BASE + path, PackedStringArray(["User-Agent: BlaziumLauncher", "Accept: application/json"])) != OK:
		http.queue_free()
		_json_waiting.erase(path)
		done.call_deferred({})


func details(game_uid: String, done: Callable) -> void:
	public_json("/api/v1/public/games/" + game_uid.uri_encode(), done)


func press(game_uid: String, done: Callable) -> void:
	public_json("/api/v1/public/games/" + game_uid.uri_encode() + "/press", done)

extends "res://scripts/installs.gd"
var replies: Array = []
var attempts := 0
var had_stale_file := false
var partial := ""

func _download(_url: String, part: String, _game_uid: String, _paint: bool) -> Dictionary:
	attempts += 1
	partial = part
	had_stale_file = had_stale_file or FileAccess.file_exists(part)
	var file := FileAccess.open(part, FileAccess.WRITE)
	file.store_string("incomplete fixture")
	file.close()
	var code := int(replies.pop_front()) if not replies.is_empty() else 503
	return {"code":code, "part":part, "error":http_failure_text(code)}

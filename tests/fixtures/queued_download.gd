extends "res://scripts/installs.gd"
var replies: Array = []
var content := "incomplete fixture"
var attempts := 0
var had_stale_file := false
var partial := ""

func _download(_url: String, part: String, _game_uid: String, _paint: bool) -> Dictionary:
	attempts += 1
	partial = part
	had_stale_file = had_stale_file or FileAccess.file_exists(part)
	var file := FileAccess.open(part, FileAccess.WRITE)
	file.store_string(content)
	file.close()
	var code := int(replies.pop_front()) if not replies.is_empty() else 503
	if code == 200:
		return {"code": code, "part": part, "sha256": content.sha256_text(), "size": content.to_utf8_buffer().size()}
	return {"code":code, "part":part, "error":http_failure_text(code)}

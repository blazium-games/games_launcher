extends "res://scripts/installs.gd"
## Installs archives from memory. Each file takes a few milliseconds, so a test can act in between.
var packages := {}
var file_ms := 5
var place_ms := 0
var busy := 0
var most_busy := 0
var threads := {}


func _prepare(game_uid: String, _file_uid: String, _picked: String = "") -> Dictionary:
	var package: Dictionary = packages[game_uid]
	DirAccess.make_dir_recursive_absolute(game_dir(game_uid))
	var parent := str(package.get("parent", ""))
	return {"ok": true, "game_uid": game_uid, "dest": game_dir(game_uid).path_join("build.zip"), "channel": "stable",
		"checksum": _sha256_hex(package["body"]), "build_id": str(package.get("build", "")), "overlay": parent != "",
		"parent_uid": parent, "overlay_dir": mods_dir(parent)}


func _download(_url: String, _part: String, game_uid: String, _paint: bool) -> Dictionary:
	await get_tree().process_frame
	return {"code": 200, "body": packages[game_uid]["body"]}


func _store(prepared: Dictionary, fetched: Dictionary) -> Dictionary:
	busy += 1
	most_busy = maxi(most_busy, busy)
	var result := super(prepared, fetched)
	busy -= 1
	return result


func _read_entry(file: FileAccess, entry: Dictionary) -> PackedByteArray:
	threads[OS.get_thread_caller_id()] = true
	OS.delay_msec(file_ms)
	return super(file, entry)


func _swap_dir(temp: String, dest: String) -> bool:
	OS.delay_msec(place_ms)
	return super(temp, dest)

extends Node
## Local installs under the user data path. Launch only after the host says the account owns the game.

signal progress(game_uid: String, received: int, total: int)
signal unpacking(game_uid: String, percent: int)
signal changed(game_uid: String)

const LabPolicy := preload("res://scripts/lab_policy.gd")
const CHANNELS := ["stable", "alpha", "beta", "dev", "custom"]
const MANAGER_CHANNELS := ["dev", "custom"]
const BROWSER_TEXT := "This game plays in your browser. It is not downloaded."
const STALL_MS := 20000
const OVERALL_MS := 30 * 60 * 1000
const MAX_DOWNLOAD_BYTES := 32 * 1024 * 1024 * 1024
# ZIPReader allocates an entire entry. Keep individual files and mod overlays
# bounded, even when an ordinary game consists of many separate chunks.
const MAX_UNCOMPRESSED := 512 * 1024 * 1024
const MAX_GAME_EXPANDED := 5 * 1024 * 1024 * 1024
const MAX_ZIP_DIRECTORY := 32 * 1024 * 1024
const FIX_ARCHIVE := "The creator has to upload a corrected build."
const DIRECT_HINT := "If the game page offers a direct download, use it and unpack the ZIP manually. Otherwise, ask the creator for a split build."
var _archive_error := ""
var _large_file := 64 * 1024 * 1024
const MODS_DIR := "mods"

var _procs: Dictionary = {}
var _installing: Dictionary = {}
var _cancel: Dictionary = {}
var _http: HTTPRequest
var _os_override: String = ""
var _free_override: int = -1
var _exec_marked: PackedStringArray = []
var _extracted: PackedStringArray = []
var _job: Unpacking


## One download is unpacked at a time, in a thread, so the window keeps reacting. While the thread runs,
## _archive_error and _extracted belong to it. Everything that both sides need is in here, behind the lock.
class Unpacking:
	extends RefCounted

	# Creating a file takes about as long as writing this much.
	const FILE_COST := 256 * 1024
	const CLEAN_UP_MS := 2000

	var game_uid := ""
	var parent_uid := ""
	var thread := Thread.new()
	var _lock := Mutex.new()
	var _percent := -1
	var _stopped := false
	var _placing := false
	var _leave_at := 0

	## -1 until the first file. A download that is not an archive has nothing to unpack.
	func percent() -> int:
		_lock.lock()
		var value := _percent
		_lock.unlock()
		return value

	func report(bytes: int, files: int, all_bytes: int, all_files: int) -> void:
		var whole := maxi(1, all_bytes + all_files * FILE_COST)
		_lock.lock()
		_percent = int(100.0 * float(bytes + files * FILE_COST) / float(whole))
		_lock.unlock()

	## Has no effect once the new files are being put in place, because that must be finished.
	func stop() -> void:
		_lock.lock()
		_stopped = not _placing
		_lock.unlock()

	func stopped() -> bool:
		_lock.lock()
		var value := _stopped
		_lock.unlock()
		return value

	## The last moment to stop. True means that the installed version is replaced now.
	func may_place() -> bool:
		_lock.lock()
		_placing = not _stopped
		var value := _placing
		_lock.unlock()
		return value

	## The Launcher closes. Folders that take long to delete are left for the next install.
	func close() -> void:
		stop()
		_lock.lock()
		_leave_at = Time.get_ticks_msec() + CLEAN_UP_MS
		_lock.unlock()

	func must_leave() -> bool:
		_lock.lock()
		var value := _leave_at > 0 and Time.get_ticks_msec() > _leave_at
		_lock.unlock()
		return value


## Closing the Launcher stops the unpacking. An install that is already putting its files in place is finished.
func _exit_tree() -> void:
	if _job != null:
		_job.close()
		_job.thread.wait_to_finish()
		_job = null


func _download(url: String, part: String, game_uid: String, _paint: bool) -> Dictionary:
	var opened := _open_download(url, part, game_uid)
	if not bool(opened.get("ok", false)):
		return {"code": 0, "error": str(opened.get("error", http_failure_text(0)))}
	var client: HTTPClient = opened["client"]
	var file: FileAccess = opened["file"]
	var started := int(opened["started"])
	var last := started
	var ticks := 0
	while client.get_status() == HTTPClient.STATUS_CONNECTING or client.get_status() == HTTPClient.STATUS_RESOLVING:
		client.poll()
		ticks += 1
		var stop := _stop_reason(game_uid, started, last, Time.get_ticks_msec(), ticks > 1000)
		if stop != "":
			file.close()
			client.close()
			return _download_fail(part, stop)
		await get_tree().process_frame
	var err: Error = client.request(HTTPClient.METHOD_GET, str(opened.get("path", "/")), PackedStringArray())
	if err != OK:
		file.close()
		client.close()
		return _download_fail(part, http_failure_text(0))
	while client.get_status() == HTTPClient.STATUS_REQUESTING:
		client.poll()
		var stop := _stop_reason(game_uid, started, last, Time.get_ticks_msec(), false)
		if stop != "":
			file.close()
			client.close()
			return _download_fail(part, stop)
		await get_tree().process_frame
	# A filter may return an HTML page instead of a game. Reject HTTP errors
	# before writing a body or displaying the response to the user.
	var response := client.get_response_code() if client.has_response() else 0
	if response < 200 or response >= 300:
		file.close()
		client.close()
		_discard_part(part)
		return {"code": response, "error": http_failure_text(response)}
	var total := _content_length(client.get_response_headers())
	if total > MAX_DOWNLOAD_BYTES:
		file.close()
		client.close()
		return _download_fail(part, "Download is too large")
	var space_error := space_error_for(disk_free_bytes(part), total, part.get_base_dir())
	if space_error != "":
		file.close()
		client.close()
		return _download_fail(part, space_error)
	var hasher: HashingContext = opened["hasher"]
	var size := 0
	while client.get_status() == HTTPClient.STATUS_BODY:
		client.poll()
		var chunk := client.read_response_body_chunk()
		var now := Time.get_ticks_msec()
		if chunk.size() == 0:
			var stop := _stop_reason(game_uid, started, last, now, false)
			if stop != "":
				file.close()
				client.close()
				return _download_fail(part, stop)
			await get_tree().process_frame
			continue
		last = now
		var taken := _take_chunk(file, hasher, size, chunk)
		if not bool(taken.get("ok", false)):
			file.close()
			client.close()
			return _download_fail(part, write_failure(part))
		size = int(taken.get("size", size))
		progress.emit(game_uid, size, total)
		await get_tree().process_frame
	if total > 0 and size != total:
		file.close()
		client.close()
		return _download_fail(part, "The download stopped early. Check your connection and try again.")
	return _finish_download(client, file, hasher, part, size)


func _content_length(headers: PackedStringArray) -> int:
	for header in headers:
		var lower := header.to_lower()
		if lower.begins_with("content-length:"):
			return int(lower.substr(15).strip_edges())
	return 0


func root_dir() -> String:
	return OS.get_user_data_dir().path_join("library")


func game_dir(game_uid: String) -> String:
	return root_dir().path_join(game_uid)


func is_installed(game_uid: String) -> bool:
	return FileAccess.file_exists(_marker(game_uid))


func is_running(game_uid: String) -> bool:
	var pid := int(_procs.get(game_uid, 0))
	if pid <= 0:
		return false
	if pid == OS.get_process_id() or OS.is_process_running(pid):
		return true
	_procs.erase(game_uid)
	return false


func status(game_uid: String) -> String:
	if is_running(game_uid):
		return "running"
	if is_installed(game_uid):
		return "installed"
	return "stopped"


func uninstall(game_uid: String, close_running: bool = false) -> Dictionary:
	if install_in_progress(game_uid) or _unpacks_for(game_uid):
		return {"ok": false, "error": "Wait for the install to finish"}
	if is_running(game_uid) and not close_running:
		return {"ok": false, "error": "The game is running and will be closed", "running": true}
	if is_running(game_uid) and close_running:
		var pid := int(_procs[game_uid])
		if pid > 0 and pid != OS.get_process_id() and OS.is_process_running(pid):
			OS.kill(pid)
		_procs.erase(game_uid)
	var overlay := _overlay_marker(game_uid)
	# The files of a mod that is off lie in its own folder. What is at the target now is not its own.
	if FileAccess.file_exists(overlay) and mod_on(game_uid):
		var target := FileAccess.get_file_as_string(overlay).strip_edges()
		if _overlay_target_ok(target) and not _remove_manifest_files(game_uid, target):
			_remove_dir(target)
	# The mods of a game lie in its folder and go with it.
	for mod_uid in mods_of(game_uid):
		_remove_dir(game_dir(mod_uid))
	_remove_dir(game_dir(game_uid))
	changed.emit(game_uid)
	return {"ok": true}


func launch(game_uid: String) -> Dictionary:
	if is_mod(game_uid):
		return {"ok": false, "error": "This is a mod. Start its game instead."}
	if not Session.may_play(game_uid, true):
		return {"ok": false, "error": Session.not_yours_text(game_uid)}
	if not is_installed(game_uid):
		return {"ok": false, "error": "Not installed"}
	if is_running(game_uid):
		return {"ok": true, "status": "running"}
	if LauncherUpdates.setup_running():
		return {"ok": false, "error": LauncherUpdates.SETUP_RUNS}
	var check := _verified_launch(game_uid)
	if not bool(check.get("ok", false)):
		return check
	var exe := str(check["exe"])
	var pid := OS.create_process(exe, launch_args(exe))
	if pid <= 0:
		return {"ok": false, "error": launch_failure_text(exe)}
	_procs[game_uid] = pid
	changed.emit(game_uid)
	return {"ok": true, "status": "running", "pid": pid}


# _verified_launch returns the installed launch file when it is still inside the game folder
# and still matches the hash recorded at install. Every launch path goes through it.
func _verified_launch(game_uid: String) -> Dictionary:
	if _unpacks_for(game_uid):
		return {"ok": false, "error": "Wait for the install to finish"}
	var exe := FileAccess.get_file_as_string(_marker(game_uid)).strip_edges()
	if not _path_in_game(game_uid, exe):
		return {"ok": false, "error": "Installed file is outside the game folder"}
	if exe.is_empty() or not FileAccess.file_exists(exe):
		return {"ok": false, "error": "Installed file is missing"}
	var record := read_record(game_uid)
	if not Session.may_start_build(game_uid, str(record.get("channel", ""))):
		return {"ok": false, "error": "Your current access does not include this build."}
	var want := checksum_hex(str(record.get("launch_sha256", "")))
	if want == "" or _norm_path(str(record.get("path", ""))) != _norm_path(exe):
		return {"ok": false, "error": "Reinstall this game. Its launch file was not verified at install."}
	if _file_sha256(exe) != want:
		return {"ok": false, "error": "The launch file changed after install. Reinstall this game."}
	return {"ok": true, "exe": exe}


# is_screensaver_file is true for a Windows screensaver (.scr). It is a normal program that Windows
# runs with /s (full screen), /c (settings), or /p <hwnd> (preview).
static func is_screensaver_file(path: String) -> bool:
	return path.strip_edges().get_file().to_lower().ends_with(".scr")


# launch_args are the command-line arguments that start a launch file. A screensaver runs full screen.
static func launch_args(path: String) -> PackedStringArray:
	if is_screensaver_file(path):
		return PackedStringArray(["/s"])
	return PackedStringArray()


# is_screensaver is true when the installed launch file is a screensaver.
func is_screensaver(game_uid: String) -> bool:
	return is_installed(game_uid) and is_screensaver_file(FileAccess.get_file_as_string(_marker(game_uid)))


# configure_screensaver opens the screensaver's own settings dialog (/c).
func configure_screensaver(game_uid: String) -> Dictionary:
	if not Session.may_play(game_uid, true):
		return {"ok": false, "error": Session.not_yours_text(game_uid)}
	var check := _verified_launch(game_uid)
	if not bool(check.get("ok", false)):
		return check
	var exe := str(check["exe"])
	if not is_screensaver_file(exe):
		return {"ok": false, "error": "This game is not a screensaver"}
	var pid := OS.create_process(exe, PackedStringArray(["/c"]))
	if pid <= 0:
		return {"ok": false, "error": "Could not open the screensaver settings"}
	return {"ok": true, "pid": pid}


# install_windows_screensaver hands the verified .scr to Windows, which copies it into the Windows
# folder and opens the Screen Saver install dialog. The person chooses whether to make it active.
func install_windows_screensaver(game_uid: String) -> Dictionary:
	if not Session.may_play(game_uid, true):
		return {"ok": false, "error": Session.not_yours_text(game_uid)}
	if os_name() != "windows":
		return {"ok": false, "error": "Screensavers install on Windows only"}
	var check := _verified_launch(game_uid)
	if not bool(check.get("ok", false)):
		return check
	var exe := str(check["exe"])
	if not is_screensaver_file(exe):
		return {"ok": false, "error": "This game is not a screensaver"}
	var pid := OS.create_process("rundll32.exe", PackedStringArray(["desk.cpl,InstallScreenSaver", exe]))
	if pid <= 0:
		return {"ok": false, "error": "Windows could not open the screensaver install dialog"}
	return {"ok": true, "pid": pid}


# stop ends a running launch (for example a live wallpaper that keeps running after it is set).
func stop(game_uid: String) -> Dictionary:
	if not is_running(game_uid):
		return {"ok": true, "status": "stopped"}
	var pid := int(_procs[game_uid])
	if pid > 0 and pid != OS.get_process_id() and OS.is_process_running(pid):
		OS.kill(pid)
	_procs.erase(game_uid)
	changed.emit(game_uid)
	return {"ok": true, "status": "stopped"}


func install_file(game_uid: String, file_uid: String, channel: String = "") -> Dictionary:
	if is_running(game_uid):
		return {"ok": false, "error": "This game is running"}
	if install_in_progress(game_uid):
		return {"ok": false, "error": "This game is already installing"}
	return await install_file_with_progress(game_uid, file_uid, channel)


func install_file_with_progress(game_uid: String, file_uid: String, channel: String = "") -> Dictionary:
	return await _install_painted(game_uid, file_uid, channel)


func _install_painted(game_uid: String, file_uid: String, channel: String) -> Dictionary:
	var claim := _claim_install(game_uid)
	if not bool(claim.get("ok", false)):
		return claim
	var prepared := _prepare(game_uid, file_uid, channel)
	if not bool(prepared.get("ok", false)):
		_release_install(game_uid)
		return prepared
	var part := str(prepared.get("dest", "")) + ".part"
	var fetched := await _lab_package(prepared, part)
	if not fetched.is_empty():
		var local := await _store_in_thread(prepared, fetched)
		_release_install(game_uid)
		return local
	for attempt in 3:
		fetched = await _download(str(prepared.get("url", "")), part, game_uid, true)
		if bool(fetched.get("cancelled", false)) or not retry_after(fetched, attempt):
			break
		_discard_part(part)
		await get_tree().create_timer(float(retry_wait_ms(attempt)) / 1000.0).timeout
		if _cancelled(game_uid):
			fetched = {"code": 0, "error": "Install cancelled", "cancelled": true}
			break
	var stored := await _store_in_thread(prepared, fetched)
	_release_install(game_uid)
	return stored


# This runs only after _prepare has retrieved a fresh download authorization.
# That endpoint also rechecks the scan result. Never execute a shared file or
# pass a shared path into _store, which renames and removes staging files.
# A miss or a corrupt source falls back to the normal verified download.
func _lab_package(prepared: Dictionary, part: String) -> Dictionary:
	var folder := LabPolicy.games_folder()
	if folder.is_empty() or not bool(prepared.get("lab_eligible", false)) or bool(prepared.get("overlay", false)):
		return {}
	var want := checksum_hex(str(prepared.get("checksum", "")))
	var game := str(prepared.get("game_uid", ""))
	if want == "" or game == "" or not _path_in_game(game, part) or part != str(prepared.get("dest", "")) + ".part":
		return {}
	var dir := DirAccess.open(folder)
	var name := want + ".pkg"
	if dir == null or not dir.file_exists(name) or dir.is_link(name):
		return {}
	var source := FileAccess.open(folder.path_join(name), FileAccess.READ)
	if source == null:
		return {}
	var total := source.get_length()
	if total <= 0 or total > MAX_DOWNLOAD_BYTES:
		source.close()
		return {}
	var warning := space_error_for(disk_free_bytes(part), total, part.get_base_dir())
	if not warning.is_empty():
		source.close()
		return {"code": 0, "error": warning}
	var file := FileAccess.open(part, FileAccess.WRITE)
	if file == null:
		source.close()
		return {"code": 0, "error": write_failure(part)}
	var hasher := HashingContext.new()
	hasher.start(HashingContext.HASH_SHA256)
	var size := 0
	var error := ""
	var frame_start := Time.get_ticks_msec()
	while size < total:
		if _cancelled(game):
			error = "Install cancelled"
			break
		var chunk := source.get_buffer(mini(total - size, 1024 * 1024))
		if chunk.is_empty():
			break
		var taken := _take_chunk(file, hasher, size, chunk)
		if not bool(taken.get("ok", false)):
			error = write_failure(part)
			break
		size = int(taken["size"])
		progress.emit(game, size, total)
		if Time.get_ticks_msec() - frame_start >= 10:
			await get_tree().process_frame
			frame_start = Time.get_ticks_msec()
	source.close()
	file.close()
	if _cancelled(game):
		error = "Install cancelled"
	if error != "":
		return _download_fail(part, error)
	var digest := hasher.finish().hex_encode()
	if size != total or digest != want:
		_discard_part(part)
		return {}
	return {"code": 200, "sha256": digest, "size": size, "part": part}


func _prepare(game_uid: String, file_uid: String, picked: String = "") -> Dictionary:
	if not Session.is_authenticated():
		return {"ok": false, "error": "Sign in first"}
	if not Session.may_play(game_uid, true):
		return {"ok": false, "error": Session.not_yours_text(game_uid)}
	var closed: String = Session.no_install_text(game_uid)
	if closed != "":
		return {"ok": false, "error": closed}
	var listing := Session.files(game_uid)
	var issue := listing_failure_text(listing)
	if issue != "":
		return {"ok": false, "error": issue}
	if not file_in_listing(listing, file_uid):
		return {"ok": false, "error": "That file is not part of this game"}
	var link := Session.download(file_uid)
	if not Session.ok(link):
		return {"ok": false, "error": download_access_text(link), "join": refused_for_access(link)}
	var linked_game := str(link.get("game_uid", ""))
	if linked_game != "" and linked_game != game_uid:
		return {"ok": false, "error": "That file is not part of this game"}
	var url := str(link.get("url", ""))
	if url.is_empty():
		return {"ok": false, "error": download_access_text(link)}
	if not bool(parse_download_url(url).get("ok", false)):
		return {"ok": false, "error": "Download URL must be https"}
	var filename := install_basename(str(link.get("filename", file_uid)))
	var dest := install_dest(game_uid, filename)
	if dest == "":
		return {"ok": false, "error": "The download filename is not valid"}
	var row := _file_row(listing, file_uid, picked)
	var channel := str(row.get("channel", "")).strip_edges().to_lower()
	if channel == "" or not CHANNELS.has(channel):
		channel = "stable"
	var mod := mod_plan(listing)
	if mod.has("error"):
		return {"ok": false, "error": str(mod["error"])}
	DirAccess.make_dir_recursive_absolute(game_dir(game_uid))
	if bool(mod.get("mod", false)):
		var parent_uid := str(mod.get("parent_uid", ""))
		var blocked := overlay_block_reason(parent_uid)
		if blocked != "":
			return {"ok": false, "error": blocked}
		return {
			"ok": true,
			"url": url,
			"dest": dest,
			"game_uid": game_uid,
			"overlay": true,
			"overlay_dir": str(mod.get("target", "")),
			"parent_uid": parent_uid,
			"checksum": str(link.get("checksum", "")),
			"file_uid": file_uid,
			"build_id": str(row.get("build_id", "")),
			"channel": channel,
			"entry": str(link.get("entry", link.get("exe", ""))),
			"title": str(listing.get("name", listing.get("title", ""))),
		}
	return {
		"ok": true,
		"url": url,
		"dest": dest,
		"game_uid": game_uid,
		"lab_eligible": linked_game == game_uid and row.get("downloadable", false) == true,
		"checksum": str(link.get("checksum", "")),
		"file_uid": file_uid,
		"build_id": str(row.get("build_id", "")),
		"channel": channel,
		"entry": str(link.get("entry", link.get("exe", ""))),
		"title": str(listing.get("name", listing.get("title", ""))),
	}


## True while files are unpacked for this game or for one of its mods.
func _unpacks_for(game_uid: String) -> bool:
	return _job != null and game_uid != "" and (_job.game_uid == game_uid or _job.parent_uid == game_uid)


## Runs _store in a thread, after the installs that came first.
func _store_in_thread(prepared: Dictionary, fetched: Dictionary) -> Dictionary:
	var game_uid := str(prepared.get("game_uid", ""))
	var code := int(fetched.get("code", 0))
	if bool(fetched.get("cancelled", false)) or code < 200 or code >= 300:
		return _store(prepared, fetched)
	if _job != null:
		unpacking.emit(game_uid, 0)
	while _job != null:
		await get_tree().process_frame
		if _cancelled(game_uid):
			return _store(prepared, {"cancelled": true, "part": fetched.get("part", "")})
	var job := Unpacking.new()
	job.game_uid = game_uid
	job.parent_uid = str(prepared.get("parent_uid", ""))
	_job = job
	var result: Dictionary
	if job.thread.start(_store.bind(prepared, fetched)) == OK:
		var shown := -1
		while job.thread.is_alive():
			if _cancelled(game_uid):
				job.stop()
			if job.percent() != shown:
				shown = job.percent()
				unpacking.emit(game_uid, shown)
			await get_tree().process_frame
		result = job.thread.wait_to_finish()
	else:
		result = _store(prepared, fetched)
	_job = null
	if bool(result.get("ok", false)):
		changed.emit(game_uid)
	elif job.stopped():
		result["cancelled"] = true
	return result


## Checks a download and puts its files in place. It runs in a thread, so it must not use nodes or signals.
func _store(prepared: Dictionary, fetched: Dictionary) -> Dictionary:
	var game_uid := str(prepared.get("game_uid", ""))
	var dest := str(prepared.get("dest", ""))
	var code := int(fetched.get("code", 0))
	var body: PackedByteArray = fetched.get("body", PackedByteArray())
	var part := str(fetched.get("part", ""))
	if not _path_in_game(game_uid, dest):
		_discard_part(part)
		return {"ok": false, "error": "The download filename is not valid"}
	if bool(fetched.get("cancelled", false)):
		_discard_part(part)
		return {"ok": false, "cancelled": true, "error": "Install cancelled"}
	if code < 200 or code >= 300:
		_discard_part(part)
		var message := str(fetched.get("error", "")).strip_edges()
		if message == "" or message.begins_with("Download failed"):
			message = http_failure_text(code)
		return {"ok": false, "error": message}
	var want := checksum_hex(str(prepared.get("checksum", "")))
	if want == "":
		_discard_part(part)
		return {"ok": false, "error": "The download has no checksum"}
	var got := ""
	var size := 0
	if part != "" and FileAccess.file_exists(part):
		got = str(fetched.get("sha256", "")).to_lower()
		size = int(fetched.get("size", -1))
		if size < 0 or _file_length(part) != size:
			_discard_part(part)
			return {"ok": false, "error": write_failure(dest)}
	else:
		got = _sha256_hex(body)
		size = body.size()
		part = dest + ".part"
		if not _write_all(part, body):
			_discard_part(part)
			return {"ok": false, "error": write_failure(dest)}
	if got != want:
		_discard_part(part)
		return {"ok": false, "error": "The download checksum does not match"}
	if not _commit_part(part, dest, size):
		return {"ok": false, "error": write_failure(dest)}
	if bool(prepared.get("overlay", false)):
		var target := str(prepared.get("overlay_dir", ""))
		if not _mod_target_ok(str(prepared.get("parent_uid", "")), target):
			DirAccess.remove_absolute(dest)
			return {"ok": false, "error": "The install path is not valid"}
		var names: PackedStringArray = []
		for entry in zip_declared_sizes(dest).get("entries", []):
			names.append(str(entry.get("name", "")))
		var other := _mod_with_files(str(prepared.get("parent_uid", "")), game_uid, target, names)
		if other != "":
			DirAccess.remove_absolute(dest)
			return {"ok": false, "error": _same_files_text(other)}
		# An update of a mod that is off keeps it off.
		var place := target if mod_on(game_uid) else _off_dir(game_uid)
		var before := _manifest(game_uid)
		if not _extract_zip(dest, place, MAX_UNCOMPRESSED, false):
			DirAccess.remove_absolute(dest)
			return {"ok": false, "error": _archive_error if _archive_error != "" else "Could not extract the mod"}
		DirAccess.remove_absolute(dest)
		_write_manifest(game_uid, _extracted)
		# A file that the new version no longer has must not be loaded again.
		for rel in before:
			if not _has_name(_extracted, rel) and _inside(place, rel) != "":
				DirAccess.remove_absolute(_inside(place, rel))
		if not _write_text(_overlay_marker(game_uid), target) or not _write_text(_marker(game_uid), target):
			return {"ok": false, "error": "Could not record the install"}
		_write_record(game_uid, prepared, target)
		return {"ok": true, "path": target, "status": "installed"}
	var launch := dest
	var launch_sha := got
	if _is_zip(dest):
		var extract_dir := game_dir(game_uid).path_join("game")
		if not _extract_zip(dest, extract_dir, MAX_GAME_EXPANDED, true, str(prepared.get("entry", ""))):
			DirAccess.remove_absolute(dest)
			return {"ok": false, "error": _archive_error if _archive_error != "" else "Could not extract the game. Check free space and try again."}
		var chosen := choose_launch_name(_extracted, str(prepared.get("entry", "")), os_name())
		if chosen == "":
			return {"ok": false, "error": "The archive has no launch file"}
		launch = extract_dir.path_join(chosen)
		mark_executable(launch, os_name())
		DirAccess.remove_absolute(dest)
		launch_sha = _file_sha256(launch)
	else:
		mark_executable(launch, os_name())
	if launch_sha == "":
		return {"ok": false, "error": "Could not record the install"}
	if not _write_record(game_uid, prepared, launch, launch_sha) or not _write_text(_marker(game_uid), launch):
		return {"ok": false, "error": "Could not record the install"}
	return {"ok": true, "path": launch, "status": "installed"}


func os_name() -> String:
	if _os_override != "":
		return _os_override
	return "windows" if OS.get_name() == "Windows" else "linux"


func allowed_channel(channel: String) -> bool:
	return CHANNELS.has(channel.strip_edges().to_lower())


func resolve_channel(channel: String, listing_channel: String = "") -> String:
	var chosen := channel.strip_edges().to_lower()
	if chosen.is_empty():
		chosen = listing_channel.strip_edges().to_lower()
	if chosen.is_empty():
		return "stable"
	if not CHANNELS.has(chosen):
		return ""
	return chosen


## True for a demo. The upload says so, or the build belongs to an app with the name "demo".
func is_demo(row: Dictionary) -> bool:
	return bool(row.get("is_demo", false)) or str(row.get("app", "")).to_lower() == "demo"


## The newest file of the full game in this channel. A demo only counts when the channel has nothing else.
func pick_from_rows(rows: Variant, channel: String, host_os: String) -> String:
	if not (rows is Array) or not CHANNELS.has(channel):
		return ""
	var found := ["", "", "", ""]
	for row in rows:
		if not (row is Dictionary):
			continue
		if bool(row.get("hidden", false)) or not bool(row.get("downloadable", false)):
			continue
		var uid := str(row.get("file_uid", ""))
		if uid.is_empty():
			continue
		if str(row.get("os", "")).to_lower() != host_os:
			continue
		if str(row.get("channel", "")).to_lower() != channel:
			continue
		var place := (2 if is_demo(row) else 0) + (0 if bool(row.get("latest", false)) else 1)
		if found[place] == "":
			found[place] = uid
	for uid: String in found:
		if uid != "":
			return uid
	return ""


## The channel to download from and its file, or empty values when there is none. A named channel is
## strict. Without one, the channel the person follows comes first and then the others in a fixed order,
## because the builds of an alpha can be on stable and the other way round. The service lists only files
## this person may download. A Developer gets dev explicitly, never as a fallback.
func pick_download(listing: Dictionary, channel: String, host_os: String) -> Dictionary:
	var order: Array = [resolve_channel(channel, str(listing.get("channel", "")))]
	if channel.strip_edges() == "":
		order += CHANNELS.filter(func (name: String) -> bool:
			return not MANAGER_CHANNELS.has(name) or bool(listing.get("manager", false)))
	for name: String in order:
		var file_uid := pick_from_rows(listing.get("files", []), name, host_os)
		if file_uid != "":
			return {"file_uid": file_uid, "channel": name}
	return {"file_uid": "", "channel": ""}


## browser_instead is true when this computer has no download and a web build can be played.
func browser_instead(rows: Variant, host_os: String) -> bool:
	if pick_from_rows(rows, "stable", host_os) != "" or pick_from_rows(rows, "alpha", host_os) != "" or pick_from_rows(rows, "beta", host_os) != "":
		return false
	if not (rows is Array):
		return false
	for row in rows:
		if not (row is Dictionary):
			continue
		if bool(row.get("hidden", false)) or str(row.get("os", "")).to_lower() != "web" or not bool(row.get("downloadable", false)):
			continue
		if str(row.get("channel", "")).to_lower() == "dev":
			continue
		return true
	return false


## True when nothing can be downloaded here and a web build can be played.
func plays_in_browser(listing: Dictionary, game_uid: String = "") -> bool:
	return not LabPolicy.store_hidden() and _browser_only(listing, game_uid)


func _browser_only(listing: Dictionary, game_uid: String = "") -> bool:
	if not Session.browser_open(game_uid):
		return false
	if Session.no_install_text(game_uid) == "" and str(pick_download(listing, "", os_name())["file_uid"]) != "":
		return false
	# The browser may keep an older build than the file list shows, so the notice decides.
	if not Session.sale_notice(game_uid).is_empty():
		return true
	if browser_instead(listing.get("files", []), os_name()):
		return true
	# Developer inventory lists only desktop files. The live library records
	# whether the same game can start a browser session on the store.
	if (game_uid.is_empty() or not Session.library_is_live() or not Session.ok(listing)
			or not is_same(listing.get("game_uid"), game_uid) or not is_same(listing.get("manager"), false)
			or not is_same(listing.get("channel"), "dev") or not (listing.get("files") is Array)):
		return false
	var row := Session.library_row(game_uid)
	return (Session.is_team_row(row) and is_same(row.get("can_manage"), false)
			and is_same(row.get("has_browser_build"), true))


## Why nothing can be installed from this list, or "" when something can. A list that failed to load
## says nothing about the builds, so it gives "" too.
func no_download_text(listing: Dictionary, channel: String = "", game_uid: String = "") -> String:
	if listing_failure_text(listing) != "" or pick_listed_file(listing, channel) != "":
		return ""
	if _browser_only(listing, game_uid):
		return LabPolicy.STORE_OFF if LabPolicy.store_hidden() else BROWSER_TEXT
	return missing_text(channel, listing.get("files", []), os_name())


## A bare player URL has no browser session. The store checks the viewer and starts
## the session when they choose Play. Never put the launcher's credentials in a link.
func browser_url(game_uid: String) -> String:
	var uid := game_uid.strip_edges()
	if uid == "" or LabPolicy.store_hidden():
		return ""
	var row := Session.library_row(uid)
	var owner := Session.overview_text(row, ["developer", "username"])
	var slug := Session.overview_text(row, ["vanity_name"])
	if owner.is_empty():
		owner = Session.owner_name(uid)
	if owner.is_empty():
		var details := Session.overview(uid)
		owner = Session.overview_text(details, ["username", "developer"])
		slug = Session.overview_text(details, ["vanity_name"])
	var page := Session.store_url({"username": owner, "vanity_name": uid if slug.is_empty() else slug})
	return "https://blazium.games/library" if page.is_empty() else page + "#play"


func pick_file(game_uid: String, channel: String) -> String:
	return pick_listed_file(Session.files(game_uid), channel)


func pick_listed_file(body: Dictionary, channel: String) -> String:
	if listing_failure_text(body) != "":
		return ""
	return str(pick_download(body, channel, os_name())["file_uid"])


func plan_update(record: Dictionary, listing: Dictionary, host_os: String) -> Dictionary:
	var installed := str(record.get("channel", "")).strip_edges().to_lower()
	var followed := str(listing.get("channel", "")).strip_edges().to_lower()
	var chosen := resolve_channel(installed, followed)
	# The account's follow wins when the files API names stable, alpha, or beta
	# and that is not the channel already installed. The offer is only a plan.
	# It does not win without a build there: that install came from another channel and stays on it.
	# For a manager, changing the followed channel never replaces the installed build by itself.
	if (followed == "stable" or followed == "alpha" or followed == "beta") and followed != installed and not (bool(listing.get("manager", false)) and CHANNELS.has(installed)):
		if not CHANNELS.has(installed) or pick_from_rows(listing.get("files", []), followed, host_os) != "":
			chosen = followed
	if chosen.is_empty():
		return {}
	var latest := pick_from_rows(listing.get("files", []), chosen, host_os)
	if latest.is_empty() or latest == str(record.get("file_uid", "")):
		return {}
	var build_id := ""
	var rows = listing.get("files", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and str(row.get("file_uid", "")) == latest:
				build_id = str(row.get("build_id", ""))
				break
	var offer := {"file_uid": latest, "build_id": build_id, "channel": chosen}
	if CHANNELS.has(installed) and installed != chosen:
		offer["from"] = installed
	return offer


## The button for an offer. A move to another channel is never called a plain update.
func offer_label(offer: Dictionary) -> String:
	return "Switch to %s" % str(offer.get("channel", "stable")) if offer.has("from") else "Update"


## What an install link should show: "install" for a new game, "update" or "installed" for one that is
## already here, "switch" when the link names another channel, "revoked" for an install the live library
## no longer lists, and "buy" for a game that is not owned and not free. A blank wanted channel names none.
func prompt_state(installed: bool, has_offer: bool, may_play: bool, library_live: bool, installed_channel: String, wanted_channel: String) -> String:
	if installed:
		if not may_play and library_live:
			return "revoked"
		if has_offer:
			return "update"
		if installed_channel != "" and wanted_channel != "" and installed_channel != wanted_channel:
			return "switch"
		return "installed"
	if not may_play:
		return "buy"
	return "install"


## An install the player no longer owns gets no update offer. The answer only counts when the library
## came from the service: a cached or failed library must not hide real updates.
func update_allowed(library_live: bool, may_play: bool) -> bool:
	return may_play or not library_live


func _may_update(game_uid: String) -> bool:
	return update_allowed(Session.library_is_live(), Session.may_play(game_uid))


func offer_for(game_uid: String) -> Dictionary:
	if not is_installed(game_uid) or not _may_update(game_uid) or Session.no_install_text(game_uid) != "":
		return {}
	return plan_update(read_record(game_uid), Session.files(game_uid), os_name())


## Install records are shared by the computer, while build permissions belong to an account.
## Only change the choices on screen. Start and install still require their own fresh checks.
func installed_actions(game_uid: String, inventory: Variant = null) -> Dictionary:
	if not is_installed(game_uid) or not _may_update(game_uid) or not Session.safety_lock(game_uid).is_empty():
		return {"play": false, "browser": false, "offer": {}}
	var listing: Dictionary = Session.files(game_uid) if inventory == null else inventory
	var actions := actions_for_record(game_uid, read_record(game_uid), listing)
	if Session.no_install_text(game_uid) != "":
		actions.offer = {}
	return actions


func actions_for_record(game_uid: String, record: Dictionary, listing: Dictionary) -> Dictionary:
	var channel := str(record.get("channel", ""))
	var playable := Session.may_start_build(game_uid, channel)
	var offer := plan_update(record, listing, os_name())
	# A fresh Developer inventory can offer a manual switch even when a public
	# stable copy can still be played. Never schedule this as a background update.
	var testing := Session.team_access(game_uid) and is_same(Session.library_row(game_uid).get("can_manage"), false)
	var same_game := Session.ok(listing) and is_same(listing.get("game_uid"), game_uid)
	var scoped := same_game and is_same(listing.get("manager"), false) and is_same(listing.get("channel"), "dev")
	if testing and channel != "dev":
		offer = {}
		if scoped and allowed_channel(channel):
			var file := pick_from_rows(listing.get("files", []), "dev", os_name())
			if file != "":
				offer = {"channel": "dev", "from": channel, "file_uid": file}
	elif offer.get("channel") == "dev" and not ((testing and scoped) or (same_game and is_same(listing.get("manager"), true))):
		offer = {}
	var browser := not playable and offer.is_empty() and plays_in_browser(listing, game_uid)
	return {"play": playable, "browser": browser, "offer": offer}


func pending_update_count() -> int:
	if not Session.is_authenticated():
		return 0
	var count := 0
	var host_os := os_name()
	for game_uid in installed_game_uids():
		if not _may_update(game_uid):
			continue
		if not plan_update(read_record(game_uid), Session.files(game_uid), host_os).is_empty():
			count += 1
	return count


func installed_game_uids() -> PackedStringArray:
	var ids: PackedStringArray = []
	var dir := DirAccess.open(root_dir())
	if dir == null:
		return ids
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if dir.current_is_dir() and name != "." and name != "..":
			if FileAccess.file_exists(_marker(name)):
				ids.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	return ids


func revoked_game_uids() -> PackedStringArray:
	var ids: PackedStringArray = []
	if not Session.library_is_live():
		return ids
	for game_uid in installed_game_uids():
		if not Session.may_play(game_uid) and Session.safety_lock(game_uid).is_empty():
			ids.append(game_uid)
	return ids


func read_record(game_uid: String) -> Dictionary:
	var path := record_path(game_uid)
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		return parsed
	return {}


func record_path(game_uid: String) -> String:
	return game_dir(game_uid).path_join("installed.json")


func checksum_hex(raw: String) -> String:
	var text := raw.strip_edges().to_lower()
	if text.begins_with("sha256:"):
		text = text.substr(7).strip_edges()
	if text.length() != 64:
		return ""
	for i in text.length():
		var ch := text.unicode_at(i)
		var ok := (ch >= 48 and ch <= 57) or (ch >= 97 and ch <= 102)
		if not ok:
			return ""
	return text


func _sha256_hex(body: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(body)
	return ctx.finish().hex_encode().to_lower()


func _file_sha256(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while file.get_position() < file.get_length():
		var chunk := file.get_buffer(1024 * 1024)
		if chunk.is_empty():
			break
		ctx.update(chunk)
	var err := file.get_error()
	file.close()
	if err != OK and err != ERR_FILE_EOF:
		return ""
	return ctx.finish().hex_encode().to_lower()


## A promoted build is listed once for each channel, so the picked channel decides between the rows.
func _file_row(listing: Dictionary, file_uid: String, channel: String = "") -> Dictionary:
	var rows = listing.get("files", [])
	if not (rows is Array):
		return {}
	var first := {}
	for row in rows:
		if row is Dictionary and not bool(row.get("hidden", false)) and str(row.get("file_uid", "")) == file_uid:
			if channel == "" or str(row.get("channel", "")).to_lower() == channel:
				return row
			if first.is_empty():
				first = row
	return first


func _write_record(game_uid: String, prepared: Dictionary, path: String, launch_sha256: String = "") -> bool:
	var channel := str(prepared.get("channel", "")).strip_edges().to_lower()
	if not CHANNELS.has(channel):
		channel = "stable"
	var record := {
		"file_uid": str(prepared.get("file_uid", "")),
		"build_id": str(prepared.get("build_id", "")),
		"channel": channel,
		"path": path,
		"title": str(prepared.get("title", "")),
	}
	if launch_sha256 != "":
		record["launch_sha256"] = launch_sha256
	return _write_text(record_path(game_uid), JSON.stringify(record))


func _marker(game_uid: String) -> String:
	return game_dir(game_uid).path_join("installed.path")


func _overlay_marker(game_uid: String) -> String:
	return game_dir(game_uid).path_join("installed.overlay")


func mods_dir(parent_uid: String) -> String:
	return game_dir(parent_uid).path_join(MODS_DIR)


## True for an installed mod. Its files belong to another game, so it cannot be started.
func is_mod(game_uid: String) -> bool:
	return FileAccess.file_exists(_overlay_marker(game_uid))


## The installed mods of a game, also those that are off.
func mods_of(parent_uid: String) -> PackedStringArray:
	var found: PackedStringArray = []
	var mods := _norm_path(mods_dir(parent_uid))
	for game_uid in installed_game_uids():
		if not is_mod(game_uid):
			continue
		var target := _mod_target(game_uid)
		if target == mods or target.begins_with(mods + "/"):
			found.append(game_uid)
	return found


func mod_on(mod_uid: String) -> bool:
	return not DirAccess.dir_exists_absolute(_off_dir(mod_uid))


## Turns a mod on or off. The files of a mod that is off are moved out of the game's
## mods folder into the folder of the mod, so the game cannot load them.
func set_mod_on(parent_uid: String, mod_uid: String, on: bool) -> Dictionary:
	if not mods_of(parent_uid).has(mod_uid):
		return {"ok": false, "error": "This mod is not installed"}
	if mod_on(mod_uid) == on:
		return {"ok": true}
	if is_running(parent_uid):
		return {"ok": false, "error": "Close the game first"}
	if install_in_progress(mod_uid) or install_in_progress(parent_uid) or _unpacks_for(parent_uid):
		return {"ok": false, "error": "Wait for the install to finish"}
	var target := _mod_target(mod_uid)
	var files := _manifest(mod_uid)
	if files.is_empty() or not _mod_target_ok(parent_uid, target):
		return {"ok": false, "error": "Install this mod again. Its list of files is missing."}
	var other := _mod_with_files(parent_uid, mod_uid, target, files) if on else ""
	if other != "":
		return {"ok": false, "error": _same_files_text(other)}
	var from := _off_dir(mod_uid) if on else target
	var to := target if on else _off_dir(mod_uid)
	DirAccess.make_dir_recursive_absolute(to)
	var moved: PackedStringArray = []
	for rel in files:
		var source := _inside(from, rel)
		var place := _inside(to, rel)
		if source == "" or not FileAccess.file_exists(source):
			continue
		DirAccess.make_dir_recursive_absolute(place.get_base_dir())
		# Never replace a file that the player put there.
		if FileAccess.file_exists(place) or DirAccess.rename_absolute(source, place) != OK:
			for back in moved:
				DirAccess.rename_absolute(_inside(to, back), _inside(from, back))
			_remove_empty_dirs(to)
			return {"ok": false, "error": "Could not move %s. Close programs that use it and try again." % rel.get_file()}
		moved.append(rel)
	if on:
		_remove_dir(from)
	else:
		_remove_empty_dirs(from)
	changed.emit(mod_uid)
	return {"ok": true}


func _off_dir(mod_uid: String) -> String:
	return game_dir(mod_uid).path_join("off")


func _mod_target(mod_uid: String) -> String:
	return _norm_path(FileAccess.get_file_as_string(_overlay_marker(mod_uid)).strip_edges())


## The full path of a file of a mod, or "" when it would leave the folder.
func _inside(folder: String, rel: String) -> String:
	var root := _norm_path(folder)
	var path := _norm_path(root.path_join(rel))
	return path if path.begins_with(root + "/") else ""


## Windows does not tell Hat.pck and hat.pck apart, so names are compared without case.
func _has_name(names: PackedStringArray, wanted: String) -> bool:
	for name in names:
		if _norm_path(name).to_lower() == _norm_path(wanted).to_lower():
			return true
	return false


## The mod that is on and already has one of these files, or "".
func _mod_with_files(parent_uid: String, mod_uid: String, target: String, files: PackedStringArray) -> String:
	var wanted := {}
	for rel in files:
		if not rel.ends_with("/"):
			wanted[_inside(target, rel).to_lower()] = true
	for other in mods_of(parent_uid):
		if other == mod_uid or not mod_on(other):
			continue
		for rel in _manifest(other):
			if wanted.has(_inside(_mod_target(other), rel).to_lower()):
				return other
	return ""


func _same_files_text(mod_uid: String) -> String:
	return "The mod %s has files with the same names. Turn it off or uninstall it first." % mod_title(mod_uid)


func mod_title(mod_uid: String) -> String:
	var title := str(read_record(mod_uid).get("title", "")).strip_edges()
	return title if title != "" else "without a name"


## Where a listing with a loader and install path would extract. Empty when the
## listing is not a mod; carries "error" when it is a mod that cannot install.
func mod_plan(listing: Dictionary) -> Dictionary:
	var settings: Dictionary = listing.get("mod_settings", {}) if listing.get("mod_settings") is Dictionary else {}
	var loader := str(settings.get("loader", "")).strip_edges()
	var install_path := str(settings.get("install_path", "")).strip_edges()
	if loader == "" or install_path == "":
		return {}
	var parent: Dictionary = listing.get("parent", {}) if listing.get("parent") is Dictionary else {}
	var parent_uid := str(parent.get("uid", "")).strip_edges()
	if parent_uid == "" or not is_installed(parent_uid):
		return {"mod": true, "parent_uid": parent_uid, "error": "The parent game is not installed"}
	var target := _overlay_dir(parent_uid, install_path)
	if target == "":
		return {"mod": true, "parent_uid": parent_uid, "error": "The install path is not valid"}
	return {"mod": true, "parent_uid": parent_uid, "target": target}


func _overlay_dir(parent_uid: String, install_path: String) -> String:
	var clean := install_path.replace("\\", "/").strip_edges()
	if clean == "" or clean.begins_with("/") or clean.contains("..") or clean.contains(":"):
		return ""
	var parts := clean.split("/", false)
	if parts.is_empty() or parts[0] != MODS_DIR:
		return ""
	var rel := ""
	for part in parts:
		if part == "" or part == "." or part == "..":
			return ""
		rel = part if rel == "" else rel.path_join(part)
	var target := _norm_path(game_dir(parent_uid).path_join(rel))
	if not _mod_target_ok(parent_uid, target):
		return ""
	return target


## Mods only ever write inside the parent's mods folder, and never into a folder
## that holds the parent's recorded launch file.
func _mod_target_ok(parent_uid: String, target: String) -> bool:
	if parent_uid == "" or target == "":
		return false
	var mods := _norm_path(mods_dir(parent_uid))
	var clean := _norm_path(target)
	if clean != mods and not clean.begins_with(mods + "/"):
		return false
	var launch := _norm_path(FileAccess.get_file_as_string(_marker(parent_uid)).strip_edges())
	if launch == "":
		return true
	return launch != mods and not launch.begins_with(mods + "/")


func _overlay_target_ok(target: String) -> bool:
	var clean := target.simplify_path()
	var library := root_dir().simplify_path()
	if clean == "" or clean == library or not clean.begins_with(library + "/"):
		return false
	var rest := clean.substr(library.length() + 1)
	return rest.find("/") >= 0


func _zip_entry_ok(name: String) -> bool:
	var rel := name.replace("\\", "/")
	if rel.begins_with("/") or rel.contains("..") or rel.contains(":"):
		return false
	return rel != ""


## Why Windows did not store a file with this name, or "" when the name is fine.
func archive_name_error(rel: String, host_os: String) -> String:
	if host_os != "windows":
		return ""
	for part in rel.split("/", false):
		var stem := part.get_slice(".", 0).strip_edges(false).to_upper()
		var port := stem.trim_prefix("COM") if stem.begins_with("COM") else stem.trim_prefix("LPT")
		var device := stem in ["CON", "PRN", "AUX", "NUL"] or (port != stem and port.length() == 1 and port.is_valid_int())
		var odd := Array("?*\"<>|\t".split("")).any(func (character: String) -> bool: return part.contains(character))
		if device or odd:
			return "The archive has a name that Windows cannot store: %s. " % rel + FIX_ARCHIVE
	return ""


func archive_size_error(file_bytes: int, already_planned: int, budget: int) -> String:
	if file_bytes < 0 or file_bytes > MAX_UNCOMPRESSED:
		return "A file in this game exceeds the 512 MiB per-file limit. " + DIRECT_HINT
	if already_planned > budget - file_bytes:
		return "The unpacked game exceeds the %s limit. " % String.humanize_size(budget) + DIRECT_HINT
	return ""


func _extract_zip(zip_path: String, dest_dir: String, max_bytes: int = MAX_UNCOMPRESSED, replace_dir: bool = true, launch_entry: Variant = null) -> bool:
	_archive_error = ""
	_extracted = PackedStringArray()
	var declared := zip_declared_sizes(zip_path)
	if not bool(declared.get("ok", false)):
		_archive_error = "This ZIP format cannot be installed by the Launcher. " + DIRECT_HINT
		if bool(declared.get("damaged", false)):
			_archive_error = "The archive is damaged. " + FIX_ARCHIVE
		return false
	var planned: Array = []
	var total := 0
	# When a name appears twice, ZIPReader gives the first file for both.
	var first := {}
	for entry in declared.get("entries", []):
		if not (entry is Dictionary):
			continue
		var rel := str(entry.get("name", "")).replace("\\", "/")
		if rel.ends_with("/") or not _zip_entry_ok(rel):
			continue
		var declared_size := int(entry.get("size", -1))
		_archive_error = archive_size_error(declared_size, total, max_bytes)
		if not _archive_error.is_empty():
			return false
		total += declared_size
		first.get_or_add(str(entry.get("name", "")), entry)
		planned.append({"name": rel, "size": declared_size, "entry": first.get(rel, entry)})
	if planned.is_empty():
		_archive_error = "The archive is damaged. " + FIX_ARCHIVE if bool(declared.get("damaged", false)) else "The archive has no files to install."
		return false
	var remaining := disk_free_bytes(dest_dir)
	if total > MAX_UNCOMPRESSED and remaining < 0:
		_archive_error = "Could not confirm free space for this large game. " + DIRECT_HINT
		return false
	if remaining >= 0 and remaining < total:
		_archive_error = "Unpacking needs %s. Only %s is free. Free up space and retry." % [String.humanize_size(total), String.humanize_size(remaining)]
		return false
	var temp := dest_dir + ".partial"
	_remove_dir(temp)
	var reader := FileAccess.open(zip_path, FileAccess.READ)
	if reader == null:
		_archive_error = "The archive is damaged. Try again."
		return false
	var root := temp.simplify_path()
	DirAccess.make_dir_recursive_absolute(root)
	var uncompressed := 0
	var failed := false
	for n in planned.size():
		var item: Dictionary = planned[n]
		if _job != null:
			_job.report(uncompressed, n, total, planned.size())
			if _job.stopped():
				failed = true
				break
		var rel := str(item.get("name", ""))
		var declared_size := int(item.get("size", 0))
		var out := root.path_join(rel).simplify_path()
		if out == root or not out.begins_with(root + "/"):
			continue
		if uncompressed + declared_size > max_bytes:
			failed = true
			break
		DirAccess.make_dir_recursive_absolute(out.get_base_dir())
		var source: Dictionary = item.get("entry", {})
		if declared_size > 0 and int(source.get("size", 0)) != declared_size:
			_archive_error = "The archive has two different files with the same name: %s. " % rel + FIX_ARCHIVE
			failed = true
			break
		var bytes := PackedByteArray() if declared_size == 0 else _read_entry(reader, source)
		if bytes.size() != declared_size or uncompressed + bytes.size() > max_bytes:
			_archive_error = "The archive is damaged at %s. Try again. If this continues, tell the creator." % rel
			failed = true
			break
		uncompressed += bytes.size()
		var out_file := FileAccess.open(out, FileAccess.WRITE)
		if out_file == null:
			_archive_error = archive_name_error(rel, os_name())
			if _archive_error == "":
				_archive_error = write_failure(out)
			failed = true
			break
		out_file.store_buffer(bytes)
		var write_err := out_file.get_error()
		var wrote := out_file.get_length()
		out_file.close()
		if write_err != OK or wrote != bytes.size():
			_archive_error = write_failure(out)
			failed = true
			break
		_extracted.append(rel)
	reader.close()
	if not failed and launch_entry != null and choose_launch_name(_extracted, str(launch_entry), os_name()) == "":
		_archive_error = "The archive has no launch file."
		failed = true
	if _job != null and (_job.stopped() or (not failed and not _job.may_place())):
		_archive_error = "Install cancelled"
		failed = true
	# No swap or overlay write is safe after even one partial file.
	if failed:
		_remove_dir(temp)
		_extracted = PackedStringArray()
		return false
	var placed := _swap_dir(temp, dest_dir) if replace_dir else _merge_into(temp, dest_dir)
	if not placed:
		_remove_dir(temp)
		_extracted = PackedStringArray()
		return false
	return true


func install_basename(filename: String) -> String:
	var text := filename.replace("\\", "/").strip_edges()
	if text.to_utf8_buffer().has(0):
		return ""
	var base := text.get_file().strip_edges()
	if base == "" or base == "." or base == ".." or base.contains("..") or base.contains(":") or base.contains("/") or base.contains("\\"):
		return ""
	for i in base.length():
		if base.unicode_at(i) < 32:
			return ""
	return base


func install_dest(game_uid: String, filename: String) -> String:
	var base := install_basename(filename)
	if base == "":
		return ""
	var root := _norm_path(game_dir(game_uid))
	var dest := _norm_path(root.path_join(base))
	if not dest.begins_with(root + "/") or dest.get_file() != base:
		return ""
	return dest


func file_in_listing(listing: Dictionary, file_uid: String) -> bool:
	return not _file_row(listing, file_uid).is_empty()


func parse_download_url(url: String) -> Dictionary:
	var text := url.strip_edges()
	if not text.to_lower().begins_with("https://"):
		return {"ok": false}
	var rest := text.substr(8)
	if rest.is_empty() or rest.begins_with("/") or rest.begins_with("\\") or rest.contains("@") or rest.contains("\\") or rest.contains(" "):
		return {"ok": false}
	var slash := rest.find("/")
	var hostport := rest if slash < 0 else rest.substr(0, slash)
	var path := "/" if slash < 0 else rest.substr(slash)
	var host := hostport
	var port := 443
	if hostport.begins_with("["):
		var end := hostport.find("]")
		if end <= 1:
			return {"ok": false}
		host = hostport.substr(1, end - 1)
		var tail := hostport.substr(end + 1)
		if tail.begins_with(":"):
			port = int(tail.substr(1))
	elif hostport.contains(":"):
		var bits := hostport.rsplit(":", true, 1)
		host = str(bits[0])
		port = int(bits[1])
	if host.is_empty() or host.contains(":") or port <= 0 or port > 65535:
		return {"ok": false}
	return {"ok": true, "host": host, "port": port, "path": path}


func download_stalled(started_ms: int, last_ms: int, now_ms: int, stall_ms: int, overall_ms: int) -> bool:
	if stall_ms > 0 and now_ms - last_ms >= stall_ms:
		return true
	if overall_ms > 0 and now_ms - started_ms >= overall_ms:
		return true
	return false


func retry_wait_ms(attempt: int) -> int:
	var wait := 200
	for _i in attempt:
		wait *= 2
		if wait > 2000:
			return 2000
	return wait


func retry_after(fetched: Dictionary, attempt: int) -> bool:
	if bool(fetched.get("cancelled", false)):
		return false
	var code := int(fetched.get("code", 0))
	# A new authorization, a proxy change or the end of a rate limit needs
	# user action or time. Do not hammer the same signed URL.
	return attempt < 2 and (code == 0 or code == 408 or (code >= 500 and code < 600))


func install_in_progress(game_uid: String = "") -> bool:
	if game_uid == "":
		return not _installing.is_empty()
	return _installing.has(game_uid)


func any_running() -> bool:
	for game_uid in _procs.keys():
		if is_running(str(game_uid)):
			return true
	return false


func overlay_block_reason(parent_uid: String) -> String:
	if parent_uid != "" and is_running(parent_uid):
		return "The parent game is running"
	return ""


func launch_failure_text(exe: String) -> String:
	return "Failed to start %s (the operating system did not start it)" % exe.get_file()


func uninstall_prompt(name: String, running: bool, with_mods: bool = false) -> String:
	var text := "This removes %s from this computer." % name
	if with_mods:
		text += " Its mods are removed too."
	if running:
		text += " The game is running and will be closed."
	return text


func listing_failure_text(listing: Dictionary) -> String:
	if Session.ok(listing) and listing.get("files") is Array:
		return ""
	return _request_advice(listing, "Could not load the list of game files. Check your connection and try again. If this continues, ask IT to check access to Blazium Games.")


## The service refused the file because this account has no seat or is not on its channel.
func refused_for_access(link: Dictionary) -> bool:
	return int(str(link.get("code", 0))) in [4074, 4270]


## Refusals that the person can understand and act on. "" for all others.
func refusal_text(link: Dictionary) -> String:
	match int(str(link.get("code", 0))):
		4270:
			return "You do not have access to this alpha or beta. Open its store page to see how to join."
		4074:
			return "This build is on a channel that you cannot use. Open the store page to see how to get access."
		4099:
			return "This build is still being scanned for viruses. Try again in a few minutes."
		4220:
			return "This build did not pass the virus scan, so it cannot be downloaded."
	return ""


func download_access_text(link: Dictionary) -> String:
	var refused := refusal_text(link)
	if refused != "":
		return refused
	return _request_advice(link, "Could not get a download link. Check your connection and your library, then try again.")


# The host can include temporary links or raw transport errors. Use the
# response to choose guidance without putting those details on screen.
func _request_advice(result: Dictionary, fallback: String) -> String:
	var step := Session.account_step_text(result)
	if step != "":
		return step
	var status := str(result.get("http_status", result.get("status", "")))
	if status.is_valid_int() and status.to_int() >= 400 and status.to_int() <= 599:
		return http_failure_text(status.to_int())
	var problem := Session.error_text(result).to_lower()
	if problem.contains("proxy"):
		return "A proxy interrupted the download request. Ask IT to check proxy access for Blazium Games."
	if problem.contains("certificate") or problem.contains("tls"):
		return "Could not verify the secure connection. Check the computer clock and ask IT to check the certificate."
	if problem.contains("timed out") or problem.contains("timeout"):
		return http_failure_text(408)
	if problem.contains("still scanning") or problem.contains("scan pending"):
		return "The file is still being checked. Wait for the scan to finish and try again."
	return fallback


func http_failure_text(code: int) -> String:
	match code:
		0:
			return "Could not reach the download server. Check your connection and try again. On a managed network, ask IT to check the proxy and firewall."
		401:
			return "Sign in again"
		403:
			return "Download denied (403). Try again for a fresh link. If it still fails, check your library and ask IT to check download access."
		404, 410:
			return "This build could not be found. It may have been removed. Return to the library and check for an update."
		407:
			return "The network proxy requires authentication (407). Ask IT to configure proxy access for Blazium Games."
		408, 504:
			return "The download timed out. Check your connection and try again. If it keeps timing out, ask IT to check network access."
		429:
			return "Too many downloads (429). Wait a few minutes before trying again on this network."
		451:
			return "This file is unavailable on this network (451). Contact your network administrator."
	if code >= 500 and code < 600:
		return "The download service is unavailable (%s). Wait a few minutes and try again." % code
	return "Could not download this file (%s). Return to your library and try again." % code


func _stop_reason(game_uid: String, started: int, last: int, now: int, gave_up: bool) -> String:
	if _cancelled(game_uid):
		return "Install cancelled"
	if gave_up or download_stalled(started, last, now, STALL_MS, OVERALL_MS):
		return http_failure_text(408)
	return ""


func space_error_for(free_bytes: int, need: int, folder: String) -> String:
	if need <= 0 or free_bytes < 0:
		return ""
	if free_bytes >= need:
		return ""
	return "Not enough free space in %s" % folder


func disk_free_bytes(path: String) -> int:
	if _free_override >= 0:
		return _free_override
	var folder := path.get_base_dir()
	while folder != "":
		var dir := DirAccess.open(folder)
		if dir != null:
			if not dir.has_method("get_space_left"):
				return -1
			var available := int(dir.call("get_space_left"))
			return available if available > 0 else -1
		var parent := folder.get_base_dir()
		if parent == folder:
			break
		folder = parent
	return -1


func write_failure(path: String) -> String:
	var folder := path.get_base_dir()
	if folder == "":
		folder = path
	return "Could not write the file in %s. The disk may be full or the folder is not writable." % folder


func should_mark_executable(host_os: String, path: String) -> bool:
	if host_os != "linux":
		return false
	return path.strip_edges() != ""


func mark_executable(path: String, host_os: String) -> void:
	if not should_mark_executable(host_os, path):
		return
	_exec_marked.append(path)
	if OS.get_name() == "Windows":
		return
	OS.execute("chmod", PackedStringArray(["+x", path]), [], true)


func choose_launch_name(paths: PackedStringArray, hint: String, host_os: String) -> String:
	var wanted := hint.replace("\\", "/").strip_edges()
	if wanted != "":
		# Unreal can ship a root launcher and a nested binary with the same name.
		# Inspect all paths before falling back to a filename from a wrapper folder.
		var fallback := ""
		var ambiguous := false
		for rel in paths:
			var clean := str(rel).replace("\\", "/")
			if clean == wanted:
				return clean
			if clean.get_file() == wanted.get_file():
				ambiguous = ambiguous or fallback != ""
				fallback = clean
		if ambiguous:
			return ""
		if fallback != "":
			return fallback
	var matches: Array = []
	for rel in paths:
		var clean := str(rel).replace("\\", "/")
		if clean.find("/") >= 0:
			continue
		if _launch_candidate(clean, host_os):
			matches.append(clean)
	if matches.size() == 1:
		return str(matches[0])
	return ""


func _launch_candidate(name: String, host_os: String) -> bool:
	var base := name.get_file()
	if host_os == "windows":
		var lower := base.to_lower()
		return lower.ends_with(".exe") or lower.ends_with(".scr")
	return base == "x86_64" or base.ends_with(".x86_64")


func available_channels(rows: Variant, host_os: String) -> PackedStringArray:
	var found: PackedStringArray = []
	if not (rows is Array):
		return found
	for row in rows:
		if not (row is Dictionary):
			continue
		if bool(row.get("hidden", false)) or not bool(row.get("downloadable", false)):
			continue
		if str(row.get("os", "")).to_lower() != host_os:
			continue
		var channel := str(row.get("channel", "")).strip_edges().to_lower()
		if channel == "" or found.has(channel):
			continue
		found.append(channel)
	return found


## Why there is nothing to download here: another channel has it, it is still being scanned, it did not
## pass, it is for another computer, or there is nothing yet.
func missing_text(channel: String, rows: Variant, host_os: String) -> String:
	if not available_channels(rows, host_os).is_empty():
		return channel_missing_text(channel, rows, host_os)
	var asked := channel.strip_edges().to_lower()
	var scanning := false
	var failed := false
	var others := false
	for row in rows if rows is Array else []:
		if not (row is Dictionary) or bool(row.get("hidden", false)) or (asked != "" and str(row.get("channel", "")).to_lower() != asked):
			continue
		if str(row.get("os", "")).to_lower() != host_os:
			others = others or bool(row.get("downloadable", false))
			continue
		var scan := str(row.get("scan", ""))
		scanning = scanning or scan == "scanning" or scan == "pending"
		failed = failed or scan == "infected" or scan == "error"
	if scanning:
		return "The build for this computer is still being scanned for viruses. Try again in a few minutes."
	if failed:
		return "The build for this computer did not pass the virus scan, so it cannot be downloaded."
	if others:
		return "There is no build for this computer. The game has builds for other systems."
	return "There is no build that you can download yet."


func channel_missing_text(channel: String, rows: Variant, host_os: String) -> String:
	var asked := channel.strip_edges().to_lower()
	if asked == "":
		asked = "stable"
	var have := available_channels(rows, host_os)
	if have.is_empty():
		return "No download for channel %s." % asked
	return "No download for channel %s. Available: %s" % [asked, ", ".join(have)]


func _is_zip(path: String) -> bool:
	# Preserve plain payloads even when a creator used a .zip suffix. A ZIP
	# signature with unsupported metadata must never be treated as launchable.
	var file := FileAccess.open(path, FileAccess.READ)
	if file != null:
		var signature := file.get_32() if file.get_length() >= 4 else 0
		file.close()
		if signature == 0x04034b50 or signature == 0x06054b50:
			return true
	return bool(zip_declared_sizes(path).get("ok", false))


func cancel_download(game_uid: String) -> void:
	_cancel[game_uid] = true


func _claim_install(game_uid: String) -> Dictionary:
	if LauncherUpdates.setup_running():
		return {"ok": false, "error": LauncherUpdates.SETUP_RUNS}
	if is_running(game_uid):
		return {"ok": false, "error": "This game is running"}
	if _installing.has(game_uid):
		return {"ok": false, "error": "This game is already installing"}
	_installing[game_uid] = true
	_cancel.erase(game_uid)
	return {"ok": true}


func _release_install(game_uid: String) -> void:
	_installing.erase(game_uid)
	_cancel.erase(game_uid)


func _cancelled(game_uid: String) -> bool:
	return bool(_cancel.get(game_uid, false))


func _norm_path(path: String) -> String:
	return path.simplify_path().replace("\\", "/")


func _path_in_game(game_uid: String, path: String) -> bool:
	var root := _norm_path(game_dir(game_uid))
	var dest := _norm_path(path)
	return dest.begins_with(root + "/")


func _open_download(url: String, part: String, _game_uid: String) -> Dictionary:
	var target := parse_download_url(url)
	if not bool(target.get("ok", false)):
		return {"ok": false, "error": "Download URL must be https"}
	var client := HTTPClient.new()
	var err := client.connect_to_host(str(target.get("host", "")), int(target.get("port", 443)), TLSOptions.client())
	if err != OK:
		return {"ok": false, "error": http_failure_text(0)}
	DirAccess.make_dir_recursive_absolute(part.get_base_dir())
	var file := FileAccess.open(part, FileAccess.WRITE)
	if file == null:
		client.close()
		return {"ok": false, "error": write_failure(part)}
	var hasher := HashingContext.new()
	hasher.start(HashingContext.HASH_SHA256)
	return {
		"ok": true,
		"client": client,
		"file": file,
		"hasher": hasher,
		"path": str(target.get("path", "/")),
		"started": Time.get_ticks_msec(),
	}


func _take_chunk(file: FileAccess, hasher: HashingContext, size: int, chunk: PackedByteArray) -> Dictionary:
	if size + chunk.size() > MAX_DOWNLOAD_BYTES:
		return {"ok": false, "size": size, "error": "Download is too large"}
	file.store_buffer(chunk)
	if file.get_error() != OK:
		return {"ok": false, "size": size, "error": "Could not write the file"}
	hasher.update(chunk)
	return {"ok": true, "size": size + chunk.size()}


func _finish_download(client: HTTPClient, file: FileAccess, hasher: HashingContext, part: String, size: int) -> Dictionary:
	var code := client.get_response_code()
	var digest := hasher.finish().hex_encode().to_lower()
	var length := file.get_length()
	var err := file.get_error()
	file.close()
	client.close()
	if code < 200 or code >= 300 or err != OK or length != size:
		_discard_part(part)
		var message := write_failure(part) if err != OK or length != size else http_failure_text(code)
		if code < 200 or code >= 300:
			message = http_failure_text(code)
		return {"code": code, "error": message}
	return {"code": code, "sha256": digest, "size": size, "part": part}


func _download_fail(part: String, message: String) -> Dictionary:
	_discard_part(part)
	return {"code": 0, "error": message, "cancelled": message == "Install cancelled"}


func _write_all(path: String, body: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(body)
	var err := file.get_error()
	var length := file.get_length()
	file.close()
	if err != OK or length != body.size():
		DirAccess.remove_absolute(path)
		return false
	return true


func _write_text(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	var err := file.get_error()
	file.close()
	return err == OK and FileAccess.file_exists(path)


func _commit_part(part: String, dest: String, expected: int) -> bool:
	if _file_length(part) != expected:
		_discard_part(part)
		return false
	var backup := dest + ".bak"
	var had := FileAccess.file_exists(dest)
	if had and DirAccess.rename_absolute(dest, backup) != OK:
		return false
	if DirAccess.rename_absolute(part, dest) != OK:
		if had:
			DirAccess.rename_absolute(backup, dest)
		_discard_part(part)
		return false
	if had:
		DirAccess.remove_absolute(backup)
	return true


func _file_length(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var length := file.get_length()
	file.close()
	return length


func _discard_part(part: String) -> void:
	if part != "" and FileAccess.file_exists(part):
		DirAccess.remove_absolute(part)


func _merge_into(temp: String, dest: String) -> bool:
	if not DirAccess.dir_exists_absolute(temp):
		return false
	DirAccess.make_dir_recursive_absolute(dest)
	if not _copy_tree(temp, dest):
		return false
	_remove_dir(temp)
	return true


func _copy_tree(src: String, dest: String) -> bool:
	var dir := DirAccess.open(src)
	if dir == null:
		return false
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var from := src.path_join(name)
			var to := dest.path_join(name)
			if dir.current_is_dir():
				DirAccess.make_dir_recursive_absolute(to)
				if not _copy_tree(from, to):
					dir.list_dir_end()
					return false
			else:
				if FileAccess.file_exists(to):
					DirAccess.remove_absolute(to)
				if DirAccess.copy_absolute(from, to) != OK:
					dir.list_dir_end()
					return false
		name = dir.get_next()
	dir.list_dir_end()
	return true


func _manifest_path(game_uid: String) -> String:
	return game_dir(game_uid).path_join("installed.files")


func _write_manifest(game_uid: String, files: PackedStringArray) -> void:
	var out := FileAccess.open(_manifest_path(game_uid), FileAccess.WRITE)
	if out == null:
		return
	var rows: Array = []
	for rel in files:
		rows.append(str(rel))
	out.store_string(JSON.stringify(rows))
	out.close()


func _manifest(game_uid: String) -> PackedStringArray:
	var files: PackedStringArray = []
	if FileAccess.file_exists(_manifest_path(game_uid)):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(_manifest_path(game_uid)))
		if parsed is Array:
			for rel in parsed:
				files.append(str(rel))
	return files


## Removes a folder and the folders in it when no file is left in them.
func _remove_empty_dirs(path: String) -> void:
	for name in DirAccess.get_directories_at(path):
		_remove_empty_dirs(path.path_join(name))
	if _dir_empty(path):
		DirAccess.remove_absolute(path)


func _remove_manifest_files(game_uid: String, target: String) -> bool:
	var path := _manifest_path(game_uid)
	if not FileAccess.file_exists(path):
		return false
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Array):
		return false
	var root := _norm_path(target)
	for rel in parsed:
		var file := _norm_path(root.path_join(str(rel)))
		if file == root or not file.begins_with(root + "/"):
			continue
		DirAccess.remove_absolute(file)
	if _dir_empty(target):
		_remove_dir(target)
	return true


func _dir_empty(path: String) -> bool:
	var dir := DirAccess.open(path)
	if dir == null:
		return true
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			dir.list_dir_end()
			return false
		name = dir.get_next()
	dir.list_dir_end()
	return true


func _swap_dir(temp: String, dest: String) -> bool:
	if not DirAccess.dir_exists_absolute(temp):
		return false
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var backup := dest + ".old"
	_remove_dir(backup)
	var had := DirAccess.dir_exists_absolute(dest)
	if had and DirAccess.rename_absolute(dest, backup) != OK:
		return false
	if DirAccess.rename_absolute(temp, dest) != OK:
		if had:
			DirAccess.rename_absolute(backup, dest)
		return false
	if had:
		_remove_dir(backup)
	return true


## "damaged" is set when a part of the archive is missing.
func zip_declared_sizes(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false}
	var length := file.get_length()
	if length < 22:
		file.close()
		return {"ok": false, "damaged": true}
	var tail_n := mini(length, 22 + 65535)
	file.seek(length - tail_n)
	var tail := file.get_buffer(tail_n)
	var eocd := _find_eocd(tail)
	if eocd < 0 or eocd + 22 > tail.size():
		file.close()
		return {"ok": false, "damaged": true}
	var cd_size := _u32(tail, eocd + 12)
	var cd_off := _u32(tail, eocd + 16)
	if cd_size < 0 or cd_size > MAX_ZIP_DIRECTORY or cd_off < 0 or cd_off == 0xFFFFFFFF or cd_off + cd_size > length:
		file.close()
		return {"ok": false, "damaged": cd_size != 0xFFFFFFFF and cd_off != 0xFFFFFFFF and cd_off + cd_size > length}
	file.seek(cd_off)
	var cd := file.get_buffer(cd_size)
	file.close()
	var pos := 0
	var entries: Array = []
	while pos + 46 <= cd.size():
		if _u32(cd, pos) != 0x02014b50:
			break
		var compressed := _u32(cd, pos + 20)
		var uncompressed := _u32(cd, pos + 24)
		var name_len := _u16(cd, pos + 28)
		var extra_len := _u16(cd, pos + 30)
		var comment_len := _u16(cd, pos + 32)
		var next := pos + 46 + name_len + extra_len + comment_len
		if next > cd.size():
			return {"ok": false}
		if uncompressed == 0xFFFFFFFF or compressed == 0xFFFFFFFF:
			return {"ok": false}
		var name := cd.slice(pos + 46, pos + 46 + name_len).get_string_from_utf8()
		if not name.ends_with("/") and uncompressed == 0:
			# A valid empty deflate stream can occupy several bytes. Its CRC
			# is zero. No data is ever expanded for an empty marker file.
			var method := _u16(cd, pos + 10)
			if _u32(cd, pos + 16) != 0 or not ((method == 0 and compressed == 0) or (method == 8 and compressed > 0)):
				return {"ok": false}
		entries.append({"name": name, "size": uncompressed, "packed": compressed, "at": _u32(cd, pos + 42),
			"method": _u16(cd, pos + 10), "encrypted": _u16(cd, pos + 8) & 1 == 1, "crc": cd.slice(pos + 16, pos + 20)})
		pos = next
	# The end that was found can belong to an archive inside this one.
	return {"ok": true, "entries": entries, "damaged": entries.is_empty() and _u16(tail, eocd + 10) > 0}


## The content of one file, or fewer bytes than the archive says when it is damaged.
## ZIPReader looks through the whole list for each file, which takes hours with many thousand files.
## It needs half the memory, so it still reads the few large ones, and what _unpack cannot read.
func _read_entry(file: FileAccess, entry: Dictionary) -> PackedByteArray:
	var size := int(entry.get("size", 0))
	if size <= _large_file:
		var bytes := _unpack(file, entry)
		if bytes.size() == size:
			return bytes
	var zip := ZIPReader.new()
	return zip.read_file(str(entry.get("name", ""))) if zip.open(file.get_path_absolute()) == OK else PackedByteArray()


func _unpack(file: FileAccess, entry: Dictionary) -> PackedByteArray:
	var size := int(entry.get("size", 0))
	var packed := int(entry.get("packed", 0))
	var method := int(entry.get("method", -1))
	if bool(entry.get("encrypted", false)) or (method != 8 and (method != 0 or packed != size)):
		return PackedByteArray()
	file.seek(int(entry.get("at", 0)))
	var head := file.get_buffer(30)
	if head.size() != 30 or _u32(head, 0) != 0x04034b50:
		return PackedByteArray()
	file.seek(file.get_position() + _u16(head, 26) + _u16(head, 28))
	if packed > file.get_length() - file.get_position():
		return PackedByteArray()
	# With this start and end, the packed data of a ZIP is a gzip file. The engine checks the sum in it.
	var data := PackedByteArray([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
	if method == 8:
		data.append_array(file.get_buffer(packed))
	else:
		# Data that is not packed goes into blocks of at most 65535 bytes.
		for at in range(0, size, 65535):
			var count := mini(65535, size - at)
			var block := PackedByteArray([1 if at + count == size else 0, 0, 0, 0, 0])
			block.encode_u16(1, count)
			block.encode_u16(3, count ^ 0xFFFF)
			data.append_array(block)
			data.append_array(file.get_buffer(count))
	data.append_array(entry["crc"])
	data.resize(data.size() + 4)
	data.encode_u32(data.size() - 4, size)
	return data.decompress(size, FileAccess.COMPRESSION_GZIP)


func _find_eocd(data: PackedByteArray) -> int:
	if data.size() < 22:
		return -1
	var i := data.size() - 22
	while i >= 0:
		if data[i] == 0x50 and data[i + 1] == 0x4b and data[i + 2] == 0x05 and data[i + 3] == 0x06:
			return i
		i -= 1
	return -1


func _u16(data: PackedByteArray, at: int) -> int:
	return data[at] | (data[at + 1] << 8)


func _u32(data: PackedByteArray, at: int) -> int:
	return data[at] | (data[at + 1] << 8) | (data[at + 2] << 16) | (data[at + 3] << 24)


func _remove_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if _job != null and _job.must_leave():
			dir.list_dir_end()
			return
		if name != "." and name != "..":
			var child := path.path_join(name)
			# A link is removed itself. What it points to stays.
			if dir.current_is_dir() and not dir.is_link(child):
				_remove_dir(child)
			else:
				dir.remove(name)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)

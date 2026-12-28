extends SceneTree
## The launcher's own update on Windows: it waits for games and installs, it stays open until the setup closes it,
## and it says so when nothing was updated. No network and no real setup.

var _failed := false
var _starts: Array = []
var _said: Array = []
var _updates: Node
var _installs: Node


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _until(cond: Callable, message: String) -> void:
	var end := Time.get_ticks_msec() + 20000
	while not cond.call() and Time.get_ticks_msec() < end:
		await process_frame
	check(cond.call(), message)


## Stands for a setup that ends without closing the launcher, as after a refused question of Windows.
func _start(path: String, args: PackedStringArray) -> int:
	_starts.append([path, args])
	if OS.get_name() == "Windows":
		return OS.create_process("cmd.exe", ["/d", "/c", "ping -n 3 127.0.0.1 >nul & exit 2"])
	return OS.create_process("/bin/sh", ["-c", "sleep 2; exit 2"])


func _note(version: String) -> void:
	var file := FileAccess.open(_updates.SETUP_NOTE, FileAccess.WRITE)
	file.store_string(JSON.stringify({"version": version}))
	file.close()


func _run() -> void:
	_updates = root.get_node_or_null("LauncherUpdates")
	_installs = root.get_node_or_null("Installs")
	if _updates == null or _installs == null:
		push_error("autoload missing")
		quit(1)
		return
	_updates.status_changed.connect(func (text: String) -> void: _said.append(text))
	var content := "a setup".to_utf8_buffer()
	var item := {"product": "launcher", "latest_version": "9.9.9", "current_version": "0.1.0", "size": content.size(), "sha256": "a setup".sha256_text()}
	var fetch := func (_item: Dictionary, path: String) -> String:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_buffer(content)
		file.close()
		return ""
	_updates._fetch_setup = fetch
	_updates._start_setup = _start
	var old: String = _updates.NOT_UPDATED % _updates.launcher_version()

	# The queue hands over what the download needs.
	var offered := item.merged({"update_available": true, "url": "https://cdn.blazium.online/launcher/9.9.9/a.exe"})
	var queued: Array = _updates.build_update_queue([offered], {})
	check(queued.size() == 1 and queued[0].has_all(["url", "sha256", "size", "latest_version"]), "the queue keeps the download")

	# An install that began behind the question ends first.
	check(bool(_installs._claim_install("game")["ok"]), "an install can start before the setup")
	_updates._busy = true
	_updates._update_with_setup(item)
	await create_timer(0.6).timeout
	check(_starts.is_empty(), "the setup waits for the install")
	check(_said.has(_updates.update_quit_block(true, true)), "the person learns why it waits")
	_installs._release_install("game")
	await _until(func () -> bool: return _starts.size() == 1, "the setup starts after the install")
	check(_updates.setup_running(), "the setup runs")
	check(_said.back() == _updates.SETUP_READY, "the person learns that Windows may ask")
	check(str(_installs._claim_install("game").get("error", "")) == _updates.SETUP_RUNS, "no install starts while the setup runs")
	check(FileAccess.file_exists(_updates.SETUP_NOTE), "the expected version is noted")

	# The setup ended and the launcher is still open.
	await _until(func () -> bool: return not _updates._busy, "the launcher goes on")
	check(_said.back() == old, "the person learns that nothing was updated")
	check(not FileAccess.file_exists(_updates.SETUP_NOTE) and not FileAccess.file_exists(_updates.SETUP_FILE), "nothing stays behind")
	check(bool(_installs._claim_install("game")["ok"]), "installs work again")
	_installs._release_install("game")

	# A file that changed while it waited is not started.
	_updates._fetch_setup = func (_item: Dictionary, path: String) -> String:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string("another")
		file.close()
		return ""
	_updates._busy = true
	_updates._update_with_setup(item)
	await _until(func () -> bool: return not _updates._busy, "a changed file ends the update")
	check(_starts.size() == 1 and str(_said.back()).contains("SHA-256"), "a changed file is not started")

	# The next start, after a setup that failed later.
	_note("9.9.9")
	check(_updates.take_failed_update(), "an older version was not updated")
	check(not _updates.take_failed_update(), "it is said once")
	_note(_updates.launcher_version())
	check(not _updates.take_failed_update(), "the expected version was updated")

	var args: PackedStringArray = _updates.setup_args("C:/Program Files/Blazium/Games")
	check(args.has("/DIR=C:\\Program Files\\Blazium\\Games") and args.has("/LAUNCH") and args.has("/VERYSILENT") and args.has("/NOCLI"), "the setup gets its options")
	check(_updates.setup_url_allowed("https://cdn.blazium.online/launcher/0.2.72/BlaziumLauncher-Setup-0.2.72.exe"), "the games CDN is allowed")
	for url in ["http://cdn.blazium.online/launcher/a.exe", "https://cdn.blazium.online.example.test/launcher/a.exe", "https://cdn.blazium.online/launcher/../a.exe", "https://a@cdn.blazium.online/launcher/a.exe", ""]:
		check(not _updates.setup_url_allowed(url), "refused: %s" % url)
	print("launcher_setup: %s" % ("failed" if _failed else "ok"))
	quit(1 if _failed else 0)

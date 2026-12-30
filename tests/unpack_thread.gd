extends SceneTree
## The window keeps reacting while a download is unpacked, and cancelling or closing the Launcher at any
## point leaves either the old version or the new one, never a mixture.

const GAME := "unpack-game"
const OTHER := "unpack-other"
const MOD := "unpack-mod"
const FILES := 60
const LAUNCH := {true: "Game.exe", false: "Game.x86_64"}
const WAIT := "Wait for the install to finish"

var _failed := false
var _installs: Node
var _percent: Array = []
var _changed: Array = []


func _init() -> void:
	call_deferred("_run")


func check(ok: bool, what: String) -> void:
	if not ok:
		_failed = true
		push_error(what)


func _run() -> void:
	_open()
	for uid in [GAME, OTHER, MOD]:
		_installs._remove_dir(_installs.game_dir(uid))
	await _window_reacts()
	await _two_at_once()
	await _cancel()
	await _close()
	await _mods()
	await _damaged()
	await _page()
	for uid in [GAME, OTHER, MOD]:
		_installs._remove_dir(_installs.game_dir(uid))
	_installs.free()
	print("unpack thread ", "failed" if _failed else "ok")
	quit(1 if _failed else 0)


## A Launcher that was just started.
func _open() -> void:
	# Load after the autoloads are ready. The parent script uses Session.
	_installs = load("res://tests/fixtures/slow_unpack.gd").new()
	_installs.unpacking.connect(func (_uid: String, percent: int) -> void: _percent.append(percent))
	_installs.changed.connect(func (uid: String) -> void: _changed.append(uid))
	root.add_child(_installs)


func _window_reacts() -> void:
	_installs.packages[GAME] = {"body": _archive("one"), "build": "one"}
	_percent.clear()
	var result := {}
	_start(GAME, result)
	var frames := 0
	var longest := 0
	var last := Time.get_ticks_msec()
	while result.is_empty():
		await process_frame
		frames += 1
		longest = maxi(longest, Time.get_ticks_msec() - last)
		last = Time.get_ticks_msec()
	check(bool(result.get("ok", false)), "the game installs: " + str(result))
	# On one thread, all files would be read within one frame, which takes at least 300 ms.
	check(longest < FILES * _installs.file_ms / 2, "the longest pause was %d ms" % longest)
	check(frames > 10, "%d frames during the install" % frames)
	check(not _installs.threads.has(OS.get_main_thread_id()), "no file is read on the main thread")
	var sorted := _percent.duplicate()
	sorted.sort()
	check(_percent.size() > 5 and _percent == sorted and _percent[0] < 30 and _percent[-1] <= 100, "progress goes up: " + str(_percent))
	check(_changed == [GAME], "the change is announced once")
	_is_complete(GAME, "one")


func _two_at_once() -> void:
	_installs.packages[GAME] = {"body": _archive("two"), "build": "two"}
	_installs.packages[OTHER] = {"body": _archive("other"), "build": "other"}
	_installs.most_busy = 0
	var first := {}
	var second := {}
	_start(GAME, first)
	_start(OTHER, second)
	var again: Dictionary = await _installs.install_file(GAME, "file")
	check(str(again.get("error", "")).contains("already installing"), "the same game is not installed twice at once")
	await _until(func () -> bool: return not first.is_empty() and not second.is_empty())
	check(bool(first.get("ok", false)) and bool(second.get("ok", false)), "both install: %s %s" % [first, second])
	check(_installs.most_busy == 1, "one is unpacked after the other")
	_is_complete(GAME, "two")
	_is_complete(OTHER, "other")
	check(not _installs.install_in_progress(), "both are released")


func _cancel() -> void:
	_installs.packages[GAME] = {"body": _archive("three"), "build": "three"}
	var result := {}
	_start(GAME, result)
	await _halfway(GAME)
	check(str(_installs._verified_launch(GAME)).contains(WAIT), "the game does not start while it is replaced")
	var waiting := {}
	_start(OTHER, waiting)
	await process_frame
	await process_frame
	_installs.cancel_download(OTHER)
	await _until(func () -> bool: return not waiting.is_empty())
	check(bool(waiting.get("cancelled", false)) and result.is_empty(), "an install that waits can be cancelled")
	_is_complete(OTHER, "other")
	_installs.cancel_download(GAME)
	await _until(func () -> bool: return not result.is_empty())
	check(bool(result.get("cancelled", false)) and result.get("error") == "Install cancelled", "cancelled: " + str(result))
	_is_complete(GAME, "two")
	result.clear()
	_start(GAME, result)
	await _until(func () -> bool: return not result.is_empty())
	_is_complete(GAME, "three")


func _close() -> void:
	# An update, stopped while it unpacks.
	_installs.packages[GAME] = {"body": _archive("four"), "build": "four"}
	_start(GAME, {})
	await _halfway(GAME)
	_restart()
	_is_complete(GAME, "three")
	# A first install.
	_installs.uninstall(OTHER)
	_installs.packages[OTHER] = {"body": _archive("other"), "build": "other"}
	_start(OTHER, {})
	await _halfway(OTHER)
	_restart()
	check(not _installs.is_installed(OTHER) and _names(OTHER).is_empty(), "nothing is left of a first install: " + str(_names(OTHER)))
	# An update whose files are being put in place is finished, together with its record.
	_installs.packages[GAME] = {"body": _archive("four"), "build": "four"}
	_installs.place_ms = 300
	_start(GAME, {})
	await _until(func () -> bool: return _installs._job != null and _installs._job._placing)
	_restart()
	_is_complete(GAME, "four")


func _mods() -> void:
	_installs.packages[MOD] = {"body": _archive("mod", ["gone.txt"]), "build": "mod", "parent": GAME}
	var result := {}
	_start(MOD, result)
	await _halfway(MOD)
	check(_installs.uninstall(GAME).get("error") == WAIT, "the game of the mod stays")
	check(str(_installs._verified_launch(GAME)).contains(WAIT), "the game does not start with half a mod")
	await _until(func () -> bool: return not result.is_empty())
	var mods: String = _installs.mods_dir(GAME)
	check(bool(result.get("ok", false)) and _installs.mods_of(GAME).has(MOD), "the mod installs: " + str(result))
	check(FileAccess.get_file_as_string(mods.path_join("f/7.txt")) == "mod 7" and FileAccess.file_exists(mods.path_join("gone.txt")), "the mod is in the game")
	_installs.packages[MOD] = {"body": _archive("mod2"), "build": "mod2", "parent": GAME}
	_start(MOD, {})
	await _halfway(MOD)
	check(_installs.set_mod_on(GAME, MOD, false).get("error") == WAIT, "a mod is not turned off while it is replaced")
	_restart()
	check(FileAccess.get_file_as_string(mods.path_join("f/7.txt")) == "mod 7", "closing keeps the old mod")
	check(not DirAccess.dir_exists_absolute(mods + ".partial"), "nothing is left beside the mods")
	_installs.packages[MOD] = {"body": _archive("mod2"), "build": "mod2", "parent": GAME}
	result.clear()
	_start(MOD, result)
	await _until(func () -> bool: return not result.is_empty())
	check(FileAccess.get_file_as_string(mods.path_join("f/7.txt")) == "mod2 7" and not FileAccess.file_exists(mods.path_join("gone.txt")), "the mod is updated")
	check(bool(_installs.set_mod_on(GAME, MOD, false).get("ok", false)), "the mod can be turned off")
	_is_complete(GAME, "four")


func _damaged() -> void:
	var whole := _archive("five")
	for keep in [30, whole.size() / 2, whole.size() - 1]:
		for uid in [GAME, MOD]:
			_installs.packages[uid] = {"body": whole.slice(0, keep), "build": "five", "parent": GAME if uid == MOD else ""}
			var result: Dictionary = await _installs.install_file(uid, "file")
			var text := str(result.get("error", ""))
			check(text == "The archive is damaged. The creator has to upload a corrected build.", "%s cut to %d bytes: %s" % [uid, keep, text])
	_is_complete(GAME, "four")
	# ZIP64 is not damaged. The sizes in the end of the archive are set to the ZIP64 marker.
	var large := whole.duplicate()
	for at in range(large.size() - 10, large.size() - 2):
		large[at] = 0xFF
	_installs.packages[GAME] = {"body": large}
	var refused: Dictionary = await _installs.install_file(GAME, "file")
	check(str(refused.get("error", "")).begins_with("This ZIP format cannot be installed"), "ZIP64 keeps its reason: " + str(refused))


## The page of the install shows it. Other installs do not write on this page.
func _page() -> void:
	var main: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var bar := ProgressBar.new()
	bar.name = "InstallBar"
	main._body.add_child(bar)
	main._install_uid = GAME
	root.get_node("Installs").unpacking.emit(GAME, 42)
	root.get_node("Installs").unpacking.emit(OTHER, 7)
	check(main._status.text == "Unpacking (42%)" and bar.value == 42.0, "the page shows the progress: " + main._status.text)
	main.free()


func _start(uid: String, result: Dictionary) -> void:
	result.merge(await _installs.install_file(uid, "file"))


func _halfway(uid: String) -> void:
	await _until(func () -> bool: return _installs._job != null and _installs._job.game_uid == uid and _installs._job.percent() >= 30)


func _until(done: Callable) -> void:
	var give_up := Time.get_ticks_msec() + 30000
	while not done.call():
		if Time.get_ticks_msec() > give_up:
			check(false, "waited too long")
			return
		await process_frame


## Closes the Launcher in the middle of what it does and opens it again.
func _restart() -> void:
	var before := Time.get_ticks_msec()
	root.remove_child(_installs)
	_installs.free()
	check(Time.get_ticks_msec() - before < 5000, "closing took %d ms" % (Time.get_ticks_msec() - before))
	_open()


func _is_complete(uid: String, build: String) -> void:
	var game: String = _installs.game_dir(uid).path_join("game")
	check(_installs.is_installed(uid) and _installs.read_record(uid).get("build_id") == build, "%s is installed as %s" % [uid, build])
	check(FileAccess.get_file_as_string(game.path_join(LAUNCH[OS.get_name() == "Windows"])) == build, "%s has the launch file of %s" % [uid, build])
	for n in FILES:
		check(FileAccess.get_file_as_string(game.path_join("f/%d.txt" % n)) == "%s %d" % [build, n], "%s, file %d of %s" % [uid, n, build])
	check(_installs._verified_launch(uid).get("ok", false), "%s can be started" % uid)
	var names := _names(uid)
	names.erase("mods")
	check(names == ["game", "installed.json", "installed.path"], "%s: only the game is there, not %s" % [uid, names])


func _names(uid: String) -> Array:
	var folder: String = _installs.game_dir(uid)
	var names := Array(DirAccess.get_directories_at(folder)) + Array(DirAccess.get_files_at(folder))
	names.sort()
	return names


func _archive(text: String, more: Array = []) -> PackedByteArray:
	var path: String = _installs.root_dir().path_join("unpack-test.zip")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var zip := ZIPPacker.new()
	zip.open(path)
	zip.start_file(LAUNCH[OS.get_name() == "Windows"])
	zip.write_file(text.to_utf8_buffer())
	for n in FILES:
		zip.start_file("f/%d.txt" % n)
		zip.write_file(("%s %d" % [text, n]).to_utf8_buffer())
	for name in more:
		zip.start_file(name)
		zip.write_file("x".to_utf8_buffer())
	zip.close()
	var body := FileAccess.get_file_as_bytes(path)
	DirAccess.remove_absolute(path)
	return body

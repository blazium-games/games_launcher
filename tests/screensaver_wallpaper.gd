extends SceneTree

## Windows screensavers (.scr) and live wallpapers (.exe) through the launcher's install path.

var _failures := 0


func _init() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	if not ok:
		_failures += 1
		push_error("FAIL: " + label)


func _run() -> void:
	var installs: Node = root.get_node("Installs")

	# A screensaver is the launch file of a Windows archive, and a Linux build never picks it.
	_check(installs.choose_launch_name(PackedStringArray(["DVD Dash.scr", "readme.txt"]), "", "windows") == "DVD Dash.scr",
		"a lone .scr is the Windows launch file")
	_check(installs.choose_launch_name(PackedStringArray(["setup.exe", "saver.scr"]), "", "windows") == "",
		"an .exe and a .scr with no hint is ambiguous")
	_check(installs.choose_launch_name(PackedStringArray(["setup.exe", "saver.scr"]), "saver.scr", "windows") == "saver.scr",
		"the entry hint picks the .scr")
	_check(installs.choose_launch_name(PackedStringArray(["DVD Dash.scr"]), "", "linux") == "",
		"a .scr is not a Linux launch file")
	_check(installs._launch_candidate("Wallpaper.EXE", "windows"), "an uppercase .EXE is still a Windows candidate")

	# A screensaver runs full screen with /s. A wallpaper .exe gets no extra arguments.
	_check(installs.is_screensaver_file("DVD DASH.SCR"), "an uppercase .SCR is a screensaver")
	_check(not installs.is_screensaver_file("wallpaper.exe"), "an .exe is not a screensaver")
	_check(installs.launch_args("C:/games/DVD Dash.scr") == PackedStringArray(["/s"]),
		"a screensaver launches with /s")
	_check(installs.launch_args("C:/games/wallpaper.exe").is_empty(), "a wallpaper .exe launches with no arguments")

	# The verified launch path accepts an installed .scr and refuses it once its bytes change.
	var uid := "screensaver-test-game"
	var dir: String = installs.game_dir(uid)
	DirAccess.make_dir_recursive_absolute(dir)
	var exe: String = dir.path_join("DVD Dash.scr")
	var file := FileAccess.open(exe, FileAccess.WRITE)
	file.store_string("installed screensaver bytes")
	file.close()
	var sha: String = installs._file_sha256(exe)
	installs._write_record(uid, {"title": "DVD Dash"}, exe, sha)
	installs._write_text(installs._marker(uid), exe)

	_check(installs.is_installed(uid), "the marker marks the install")
	_check(installs.is_screensaver(uid), "an installed .scr is a screensaver")
	var check: Dictionary = installs._verified_launch(uid)
	_check(bool(check.get("ok", false)) and str(check.get("exe", "")) == exe,
		"an unchanged .scr passes the verified launch check")

	file = FileAccess.open(exe, FileAccess.WRITE)
	file.store_string("swapped after install")
	file.close()
	check = installs._verified_launch(uid)
	_check(not bool(check.get("ok", false)) and str(check.get("error", "")).contains("changed after install"),
		"a .scr changed after install is refused")

	installs.uninstall(uid)
	_check(not installs.is_installed(uid), "uninstall removes the test game")

	if _failures > 0:
		quit(1)
		return
	print("screensaver_wallpaper: all checks passed")
	quit(0)

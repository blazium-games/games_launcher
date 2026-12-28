extends SceneTree
## blazium-cli install, repair and update helpers: where it goes, which downloads are allowed, and how a
## copy or a download is proven good. Offline.

const Tools := preload("res://scripts/cli_tools.gd")

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	_paths()
	_catalog()
	_files()
	_status()
	if _failed:
		quit(1)
		return
	print("cli_tools ok")
	quit(0)


func _paths() -> void:
	check(Tools.user_dir("Windows", "C:\\Users\\a\\AppData\\Local", "") == "C:/Users/a/AppData/Local/Blazium/bin", "Windows installs under the person's own app data")
	check(Tools.user_dir("Windows", "", "") == "", "no app data folder means no install folder")
	check(Tools.user_dir("Linux", "", "/home/a") == "/home/a/.local/bin", "Linux installs under ~/.local/bin")
	check(Tools.exe_name("Windows") == "blazium-cli.exe" and Tools.exe_name("Linux") == "blazium-cli", "executable names")
	check(Tools.on_path("C:/Users/a/AppData/Local/Blazium/bin", "C:\\Windows;c:\\users\\A\\appdata\\local\\blazium\\bin\\;D:\\x", "Windows"), "PATH matching ignores case and a trailing slash on Windows")
	check(not Tools.on_path("/home/a/.local/bin", "/usr/bin:/bin", "Linux"), "a folder that is not listed is not on PATH")
	check(Tools.on_path("/home/a/.local/bin", "/usr/bin:/home/a/.local/bin", "Linux"), "a listed folder is on PATH")
	check(Tools.parse_version("blazium-cli version 0.1.25\n") == "0.1.25", "version is read from the tool's answer")
	check(Tools.parse_version("blazium-cli version v0.2.0 (abc)") == "0.2.0", "a leading v and a build suffix are dropped")
	check(Tools.parse_version("something else") == "" and Tools.parse_version("") == "", "an unknown answer has no version")
	var script: String = Tools.add_path_script("C:/Users/o'brien/AppData/Local/Blazium/bin")
	check(script.contains("o''brien") and script.contains("'User'") and not script.contains("'Machine'"), "the PATH change quotes the folder and only touches the user's own PATH")


func _catalog() -> void:
	var sha := "b989881bc92f996ec0163c022d618cd7e2d17799c4db49fe4c1255accf3b5c96"
	var good := {"latest": "0.1.25", "versions": {"0.1.25": {"downloads": [
		{"platform": "windows", "arch": "x86_64", "download_url": "https://cdn.blazium.app/cli/windows/x86_64/0.1.25/blazium-cli.exe", "sha256": sha, "size": 45657824},
		{"platform": "linux", "arch": "x86_64", "download_url": "https://cdn.blazium.app/cli/linux/x86_64/0.1.25/blazium-cli", "sha256": "nothex", "size": 10},
	]}}}
	var asset: Dictionary = Tools.asset_for(good, "windows", "x86_64")
	check(str(asset.get("version", "")) == "0.1.25" and str(asset.get("sha256", "")) == sha, "the catalog download is found")
	check(str(asset.get("github_url", "")) == "https://github.com/blazium-games/blazium-cli/releases/download/v0.1.25/blazium-cli-windows-x86_64.exe", "the GitHub fallback names the same release asset")
	check(Tools.sources(asset).size() == 2 and Tools.sources(asset)[0].begins_with("https://cdn.blazium.app/"), "the CDN is tried first, then GitHub")
	check(Tools.asset_for(good, "linux", "x86_64").is_empty(), "an entry without a valid checksum is not offered")
	check(Tools.asset_for(good, "windows", "arm64").is_empty(), "a system with no download gets none")
	var evil := good.duplicate(true)
	evil["versions"]["0.1.25"]["downloads"][0]["download_url"] = "https://evil.example/blazium-cli.exe"
	check(Tools.asset_for(evil, "windows", "x86_64").is_empty(), "a download from another host is refused")
	check(not Tools.allowed_url("http://cdn.blazium.app/cli/x") and not Tools.allowed_url("https://cdn.blazium.app/cli/../x") and not Tools.allowed_url("https://user@cdn.blazium.app/cli/x"), "plain http, dot-dot and userinfo are refused")
	var huge := good.duplicate(true)
	huge["versions"]["0.1.25"]["downloads"][0]["size"] = Tools.MAX_BYTES + 1
	check(Tools.asset_for(huge, "windows", "x86_64").is_empty(), "an oversized download is refused")


func _files() -> void:
	var dir := "user://cli_tools_test"
	DirAccess.make_dir_recursive_absolute(dir)
	var source := dir.path_join("source.bin")
	var target := dir.path_join("bin").path_join("blazium-cli.exe")
	var file := FileAccess.open(source, FileAccess.WRITE)
	file.store_string("pretend executable")
	file.close()
	var sha := FileAccess.get_sha256(source)
	var size := "pretend executable".length()
	check(Tools.check_file(source, sha, size) == "", "a matching file passes")
	check(Tools.check_file(source, "sha256:" + sha, size) == "", "a sha256: prefix is accepted")
	check(Tools.check_file(source, "0".repeat(64), size).contains("SHA-256"), "a wrong checksum is named")
	check(Tools.check_file(source, sha, size + 1).contains("bytes"), "a wrong size is named")
	check(Tools.check_file(dir.path_join("none"), sha, 0).contains("missing"), "a missing file is named")
	var first: Dictionary = Tools.install_copy(source, target, "Windows")
	check(bool(first.get("ok", false)) and FileAccess.get_sha256(target) == sha, "the copy is in place and identical")
	check(not FileAccess.file_exists(target + ".part"), "no temporary file is left")
	var again: Dictionary = Tools.install_copy(source, target, "Windows")
	check(bool(again.get("ok", false)) and FileAccess.file_exists(target + ".old"), "a repair keeps the previous copy as .old")
	check(not bool(Tools.install_copy(dir.path_join("absent"), target, "Windows").get("ok", true)), "a missing bundled copy is a clear failure")
	for name in [target, target + ".old", source]:
		DirAccess.remove_absolute(name)
	DirAccess.remove_absolute(dir.path_join("bin"))
	DirAccess.remove_absolute(dir)


func _status() -> void:
	var updates: Node = root.get_node("LauncherUpdates")
	var status: Dictionary = updates.cli_status()
	for key in ["state", "path", "version", "bundled", "user_path", "user_dir", "on_path", "busy"]:
		check(status.has(key), "cli_status has %s" % key)
	check(str(status["state"]) in ["ready", "broken", "user_copy_only", "missing"], "cli_status state is one of the known words")
	check(updates.cli_lines(status).size() >= 2, "the panel has something to say")
	check(updates.cli_lines({"state": "missing"})[0].contains("not installed"), "a missing tool says so")
	updates._ensure_dialog()
	check(not updates._dialog.exclusive, "the launcher's window can be closed while an update question is open")
	check(updates.friendly_update_error(updates.CLI_MISSING + "x").contains("Command line tools"), "the missing-tool message points at the panel")

extends Node
## Launch update prompts. "Not now" lasts until the next relaunch.
## A launcher update skips separate CLI and crash reporter prompts, because the installer ships both.

signal status_changed(message: String)
## The blazium-cli install, repair or update finished, or the panel should read the state again.
signal cli_changed

const CliTools := preload("res://scripts/cli_tools.gd")
const CliProcess := preload("res://scripts/cli_process.gd")
const LabPolicy := preload("res://scripts/lab_policy.gd")

const PORTABLE_UPDATE := "Download a new copy to update."
const PORTABLE_PAGE := "https://blazium.games/app"
const PRODUCT_ORDER := ["launcher", "cli", "crash_reporter"]
const PRODUCT_LABELS := {
	"launcher": "BlaziumLauncher",
	"cli": "blazium-cli",
	"crash_reporter": "Blazium Crash Reporter",
}

## Starts the raw error when blazium-cli itself is missing, followed by the folder that was searched.
const CLI_MISSING := "cli missing: "

## Where the launcher's own setup may come from, the size it may have, and where it waits.
const SETUP_SOURCES := ["https://cdn.blazium.online/launcher/", "https://github.com/blazium-games/games_launcher/releases/download/"]
const SETUP_MAX_BYTES := 500 * 1024 * 1024
const SETUP_FILE := "user://launcher-setup.exe"
## Holds the version that a started setup should bring. A launcher that is older at its next start was not updated.
const SETUP_NOTE := "user://launcher-update.json"

const SETUP_READY := "The update is ready. Windows may ask for permission. The launcher then closes and opens again."
const SETUP_RUNS := "The launcher is being updated. Try again when it has opened again."
const NOT_UPDATED := "The launcher was not updated. This is still version %s. To try again, open your profile and choose Check for updates."

var _dismissed: Dictionary = {}
var _queue: Array = []
var _products: Array = []
var _busy: bool = false
var _quit_when_idle: bool = false
var _setup_pid := -1
var _not_updated := ""
## Tests replace these two.
var _fetch_setup: Callable = _download_setup
var _start_setup: Callable = OS.create_process
var _dialog: ConfirmationDialog
var _pending: Dictionary = {}
var _last_summary: String = ""
var _last_error: String = ""
var _launcher_includes_cli: bool = false
var _launcher_includes_crash_reporter: bool = false
var _cli_busy: bool = false


func _exit_tree() -> void:
	CliProcess.close_all()


func get_last_summary() -> String:
	return _last_summary


func clear_dismissals() -> void:
	_dismissed.clear()


func launcher_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", ""))


func _version_parts(text: String) -> Array:
	var raw := text.strip_edges()
	if raw.is_empty():
		return []
	if raw.begins_with("v") and raw.length() > 1 and raw.substr(1, 1).is_valid_int():
		raw = raw.substr(1)
	var core := raw.split("-")[0].split("+")[0]
	var parts: Array = []
	for piece in core.split("."):
		if piece.is_empty() or not piece.is_valid_int():
			return []
		parts.append(int(piece))
	return parts


func compare_versions(a: String, b: String) -> int:
	var pa := _version_parts(a)
	var pb := _version_parts(b)
	if pa.is_empty() or pb.is_empty():
		return -2
	var width := pa.size()
	if pb.size() > width:
		width = pb.size()
	for i in width:
		var av := 0
		var bv := 0
		if i < pa.size():
			av = int(pa[i])
		if i < pb.size():
			bv = int(pb[i])
		if av < bv:
			return -1
		if av > bv:
			return 1
	return 0


func _has_hash(item: Dictionary) -> bool:
	var digest := str(item.get("sha256", "")).strip_edges().to_lower()
	if digest.begins_with("sha256:"):
		digest = digest.trim_prefix("sha256:")
	if digest.length() != 64:
		return false
	for i in digest.length():
		var ch := digest.unicode_at(i)
		var hex := (ch >= 48 and ch <= 57) or (ch >= 97 and ch <= 102)
		if not hex:
			return false
	return true


func update_is_upgrade(latest: String, current: String) -> bool:
	if latest.strip_edges().is_empty() or current.strip_edges().is_empty():
		return false
	return compare_versions(latest, current) == 1


func _version_floor(item: Dictionary) -> String:
	var current := str(item.get("current_version", "")).strip_edges()
	if current.is_empty() and str(item.get("product", "")) == "launcher":
		current = launcher_version()
	return current


func install_dir() -> String:
	return OS.get_executable_path().get_base_dir()


func is_portable_copy() -> bool:
	return OS.get_name() == "Linux" and FileAccess.file_exists(
		OS.get_executable_path().get_base_dir().path_join(".blazium-appimage")
	)


func launcher_update_outstanding(products: Array) -> bool:
	return _find_product_status(products, "launcher") != null


func build_update_queue(products: Array, dismissed: Dictionary, portable: bool = false) -> Array:
	var launcher_outstanding := launcher_update_outstanding(products) and not dismissed.has("launcher")
	var queue: Array = []
	for name in PRODUCT_ORDER:
		if (name == "cli" or name == "crash_reporter") and (launcher_outstanding or portable):
			continue
		if dismissed.has(name):
			continue
		var item: Variant = _find_product_status(products, name)
		if item == null:
			continue
		queue.append(item)
	return queue


func prompt_title(product: String) -> String:
	return Locale.say("{0} Update Available", [str(PRODUCT_LABELS.get(product, product))])


func prompt_body(product: String, latest: String, current: String, ask: String = "Update now?") -> String:
	var label := str(PRODUCT_LABELS.get(product, product))
	var cur := current if not current.is_empty() else "(unknown)"
	return Locale.say("{0} {1} is available (current {2}). {3}", [label, latest, cur, ask], [3])


## True when this computer's policy leaves launcher, blazium-cli and crash reporter updates to its administrator.
## Game updates are not covered.
func updates_managed() -> bool:
	return LabPolicy.updates_disabled()


func check_and_prompt(clear_session_dismissals: bool = false) -> void:
	if _busy:
		return
	# No check, no prompt and no status line: nothing here may be updated on this computer.
	if updates_managed():
		_last_summary = LabPolicy.UPDATES_OFF
		return
	if clear_session_dismissals:
		clear_dismissals()
	_busy = true
	if take_failed_update():
		# Ask again at the next start or when the person chooses it, not at once.
		_dismissed["launcher"] = true
		_not_updated = Locale.say("The launcher was not updated. This is still version {0}. To try again, open your profile and choose Check for updates.", [launcher_version()])
	status_changed.emit("Checking for updates…")
	var data: Variant = await _run(PackedStringArray([
		"update", "check",
		"--product", "launcher,cli,crash_reporter",
		"--current", launcher_version(),
		"--install-root", install_dir(),
	]))
	if data == null:
		_last_summary = friendly_update_error(_last_error if not _last_error.is_empty() else "Update check skipped")
		_say_summary()
		_busy = false
		return
	var products: Array = []
	if typeof(data) == TYPE_DICTIONARY:
		var p = data.get("products", [])
		if typeof(p) == TYPE_ARRAY:
			products = p
	_launcher_includes_cli = (
		launcher_update_outstanding(products) and _find_product_status(products, "cli") != null
	)
	_launcher_includes_crash_reporter = (
		launcher_update_outstanding(products) and _find_product_status(products, "crash_reporter") != null
	)
	_products = products
	_queue = build_update_queue(products, _dismissed, is_portable_copy())
	if _queue.is_empty():
		_last_summary = check_status_summary(products, _queue)
		_say_summary()
		_busy = false
		return
	_last_summary = "%d update(s) available" % _queue.size()
	status_changed.emit(_last_summary)
	_show_next()


## The last line of a check. That the launcher was not updated is more important than the rest.
func _say_summary() -> void:
	if _not_updated != "":
		_last_summary = _not_updated
		_not_updated = ""
	status_changed.emit(_last_summary)


func _find_product_status(products: Array, name: String) -> Variant:
	for item in products:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		if str(item.get("product", "")) != name:
			continue
		if not bool(item.get("update_available", false)):
			continue
		if not str(item.get("error", "")).is_empty():
			continue
		if not update_is_upgrade(str(item.get("latest_version", "")), _version_floor(item)):
			continue
		if not _has_hash(item):
			continue
		return item
	return null


func _ensure_dialog() -> void:
	if _dialog != null and is_instance_valid(_dialog):
		return
	_dialog = ConfirmationDialog.new()
	_dialog.size.x = 600
	# The engine ignores the X of a window that has an exclusive window open.
	_dialog.exclusive = false
	_dialog.title = "Update Available"
	_dialog.ok_button_text = "Update"
	_dialog.get_ok_button().theme_type_variation = "FilledButton"
	_dialog.cancel_button_text = "Not now"
	_dialog.confirmed.connect(_on_accepted)
	_dialog.canceled.connect(_on_declined)
	get_tree().root.add_child(_dialog)


func _show_next() -> void:
	if _queue.is_empty():
		_busy = false
		_say_summary()
		return
	_pending = _queue.pop_front()
	var product := str(_pending.get("product", ""))
	var cur := str(_pending.get("current_version", ""))
	var latest := str(_pending.get("latest_version", ""))
	var package := product == "launcher" and packaged_update_block(install_dir(), OS.get_name()) != ""
	var body := prompt_body(product, latest, cur, GET_PACKAGE) if package else prompt_body(product, latest, cur)
	var pieces: Array = [body]
	if product == "launcher" and _launcher_includes_cli:
		pieces.append("\nThis launcher update includes the latest blazium-cli.")
	if product == "launcher" and _launcher_includes_crash_reporter:
		pieces.append("\nThis launcher update includes the latest Blazium Crash Reporter.")
	body = Locale.glue(pieces)
	_ensure_dialog()
	_dialog.title = prompt_title(product)
	_dialog.ok_button_text = "Open download page" if package else "Update"
	if product == "launcher" and is_portable_copy():
		_dialog.ok_button_text = "Linux x86_64 (AppImage)"
		body = Locale.glue([latest, "\n", PORTABLE_UPDATE, "\n", PORTABLE_PAGE])
	_dialog.dialog_text = body
	_dialog.dialog_autowrap = true
	_dialog.popup_centered()
	# Windows keeps only an exclusive window in front of its parent. Ask the system for that alone.
	if not _dialog.is_embedded():
		DisplayServer.window_set_exclusive(_dialog.get_window_id(), true)


func _on_declined() -> void:
	var product := str(_pending.get("product", ""))
	if not product.is_empty():
		_dismissed[product] = true
		_last_summary = Locale.say("Skipped {0} until next relaunch", [str(PRODUCT_LABELS.get(product, product))])
		status_changed.emit(_last_summary)
		if product == "launcher":
			_queue = build_update_queue(_products, _dismissed, is_portable_copy())
	_pending = {}
	call_deferred("_show_next")


func _on_accepted() -> void:
	if updates_managed():
		_pending = {}
		_queue.clear()
		_busy = false
		return
	var product := str(_pending.get("product", ""))
	var latest := str(_pending.get("latest_version", ""))
	if not update_is_upgrade(latest, _version_floor(_pending)):
		_last_summary = "Refusing a downgrade"
		status_changed.emit(_last_summary)
		_pending = {}
		call_deferred("_show_next")
		return
	if is_portable_copy() and product in ["launcher", "cli", "crash_reporter"]:
		_last_summary = PORTABLE_UPDATE
		status_changed.emit(_last_summary)
		_pending = {}
		OS.shell_open(PORTABLE_PAGE)
		call_deferred("_show_next")
		return
	status_changed.emit(Locale.say("Updating {0}…", [str(PRODUCT_LABELS.get(product, product))]))
	var ok := false
	match product:
		"launcher":
			var blocked := packaged_update_block(install_dir(), OS.get_name())
			if blocked != "":
				_open_app_page()
				_last_summary = blocked
				status_changed.emit(_last_summary)
				_dismissed["launcher"] = true
				_queue = build_update_queue(_products, _dismissed, is_portable_copy())
				_pending = {}
				call_deferred("_show_next")
				return
			if OS.get_name() == "Windows":
				await _update_with_setup(_pending)
				return
			# blazium-cli update apply --product launcher --current <version> --install-root <Games> --launch
			var r: Variant = await _run(PackedStringArray([
				"update", "apply", "--product", "launcher",
				"--current", launcher_version(),
				"--install-root", install_dir(),
				"--launch",
			]))
			ok = r != null
			if not ok:
				_last_summary = friendly_update_error(_last_error)
				status_changed.emit(_last_summary)
				_dismissed["launcher"] = true
				_queue = build_update_queue(_products, _dismissed, is_portable_copy())
				_pending = {}
				call_deferred("_show_next")
				return
			var waiting := update_quit_block(Installs.any_running(), Installs.install_in_progress())
			if waiting != "":
				_quit_when_idle = true
				_last_summary = waiting
				status_changed.emit(_last_summary)
				set_process(true)
				return
			_last_summary = "Launcher installer launched; quitting…"
			status_changed.emit(_last_summary)
			get_tree().quit()
			return
		"cli":
			var r: Variant = await _run(PackedStringArray(["update", "apply", "--product", "cli"]))
			ok = r != null
			if ok:
				_last_summary = "blazium-cli updated to %s" % latest
			else:
				_last_summary = friendly_update_error(_last_error)
		"crash_reporter":
			var r: Variant = await _run(PackedStringArray([
				"update", "apply", "--product", "crash_reporter",
				"--install-root", install_dir(),
			]))
			ok = r != null
			if ok:
				_last_summary = "Blazium Crash Reporter updated to %s" % latest
			else:
				_last_summary = friendly_update_error(_last_error)
		_:
			_last_summary = "Unknown product %s" % product
	status_changed.emit(_last_summary)
	_pending = {}
	call_deferred("_show_next")


## Updates the launcher with its Windows setup. The setup closes the launcher itself, after Windows allowed it, and opens
## it again. So the launcher stays open until then, and nothing is lost when the person says no.
func _update_with_setup(item: Dictionary) -> void:
	var file := ProjectSettings.globalize_path(SETUP_FILE)
	var sha := str(item.get("sha256", ""))
	var size := int(item.get("size", 0))
	var problem: String = await _fetch_setup.call(item, file)
	var told := false
	while problem == "" and update_quit_block(Installs.any_running(), Installs.install_in_progress()) != "":
		if not told:
			told = true
			_last_summary = update_quit_block(true, true)
			status_changed.emit(_last_summary)
		await get_tree().create_timer(0.25).timeout
	if problem == "":
		# Checked right before the start, because the file may have waited for a game to end.
		problem = CliTools.check_file(file, sha, size)
	if problem == "":
		problem = Locale.say("The launcher was not updated. This is still version {0}. To try again, open your profile and choose Check for updates.", [launcher_version()])
		var note := FileAccess.open(SETUP_NOTE, FileAccess.WRITE)
		if note != null:
			note.store_string(JSON.stringify({"version": str(item.get("latest_version", ""))}))
			note.close()
		_setup_pid = int(_start_setup.call(file, setup_args(install_dir())))
		if _setup_pid > 0:
			_last_summary = SETUP_READY
			status_changed.emit(_last_summary)
			while setup_running():
				await get_tree().process_frame
		_setup_pid = -1
		take_failed_update()
	# Still here, so the setup did not get as far as closing the launcher.
	_not_updated = problem
	_dismissed["launcher"] = true
	_queue = build_update_queue(_products, _dismissed)
	_pending = {}
	_show_next.call_deferred()


## True from the start of the setup until it ends. No game or install may start then, because the setup closes the launcher.
func setup_running() -> bool:
	return _setup_pid > 0 and OS.is_process_running(_setup_pid)


func setup_args(folder: String) -> PackedStringArray:
	return PackedStringArray(["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-", "/NOCLI", "/DIR=" + folder.replace("/", "\\"), "/LAUNCH"])


func setup_url_allowed(url: String) -> bool:
	if url.contains("@") or url.contains(" ") or url.contains("..") or url.contains("\\"):
		return false
	return SETUP_SOURCES.any(func (prefix: String) -> bool: return url.begins_with(prefix))


## An empty string when the checked setup is in place, otherwise what to tell the person. The download ends with the launcher.
func _download_setup(item: Dictionary, file: String) -> String:
	var url := str(item.get("url", "")).strip_edges()
	var size := int(item.get("size", 0))
	if not setup_url_allowed(url) or size <= 0 or size > SETUP_MAX_BYTES:
		return friendly_update_error("catalog")
	var got := await _http(url, file, 3600.0)
	if not bool(got.get("ok", false)):
		return friendly_update_error("network is unreachable" if int(got.get("code", 0)) == 0 else "http %d" % int(got["code"]))
	return CliTools.check_file(file, str(item.get("sha256", "")), size)


## True once when a setup was started and this is still an older version. Also removes what the setup left.
func take_failed_update() -> bool:
	if FileAccess.file_exists(SETUP_FILE):
		DirAccess.remove_absolute(SETUP_FILE)
	if not FileAccess.file_exists(SETUP_NOTE):
		return false
	var note: Variant = JSON.parse_string(FileAccess.get_file_as_string(SETUP_NOTE))
	DirAccess.remove_absolute(SETUP_NOTE)
	return note is Dictionary and update_is_upgrade(str(note.get("version", "")), launcher_version())


func resolve_cli() -> String:
	var found := resolve_cli_in(install_dir(), OS.get_name())
	if found != "" and found.get_base_dir() != install_dir() and not _cli_answers(found):
		# A copy outside the launcher's own folder is used only when it says what it is.
		found = ""
	if found == "":
		# The copy that Command line tools put in the person's own folder, when it answers.
		var mine := cli_target()
		if mine != "" and FileAccess.file_exists(mine) and _cli_answers(mine):
			return mine
	return found


## Where the update tool may be. The launcher's own folder comes first. On Windows the shared Blazium folder
## the installer also fills (the parent of Games) comes after it. PATH and system folders are never searched.
func cli_candidates(exe_dir: String, os_name: String) -> PackedStringArray:
	var out := PackedStringArray()
	if exe_dir.is_empty():
		return out
	var name := "blazium-cli.exe" if os_name == "Windows" else "blazium-cli"
	out.append(exe_dir.path_join(name))
	out.append(exe_dir.path_join("bin").path_join(name))
	if os_name == "Windows":
		var parent := exe_dir.get_base_dir()
		if parent != "" and parent != exe_dir and parent.get_file().to_lower() == "blazium":
			out.append(parent.path_join(name))
	return out


func resolve_cli_in(exe_dir: String, os_name: String) -> String:
	for path in cli_candidates(exe_dir, os_name):
		if FileAccess.file_exists(path):
			return path
	return ""


func _cli_answers(path: String) -> bool:
	var output: Array = []
	var code := OS.execute(path, PackedStringArray(["--version"]), output, true, false)
	return code == 0 and not output.is_empty() and str(output[0]).strip_edges().begins_with("blazium-cli version")

func _run(args: PackedStringArray) -> Variant:
	_last_error = ""
	var bin := resolve_cli()
	if bin.is_empty():
		_last_error = "%s%s" % [CLI_MISSING, install_dir()]
		return null
	var argv: PackedStringArray = ["--json"]
	argv.append_array(args)
	var tool := CliProcess.new()
	if not tool.start(bin, argv):
		_last_error = "could not start %s" % bin
		return null
	while tool.running():
		await get_tree().process_frame
	return _parse(tool.text(), tool.code)


func _parse(text: String, code: int) -> Variant:
	text = text.strip_edges()
	if text.is_empty():
		_last_error = "empty CLI output (exit %d)" % code
		return null
	var payload := _extract_last_json(text)
	if payload.is_empty():
		payload = text
	var data: Variant = null
	if payload.begins_with("{") or payload.begins_with("["):
		data = JSON.parse_string(payload)
	if data == null:
		_last_error = "failed to parse JSON: %s" % text.substr(0, 200)
		return null
	if typeof(data) == TYPE_DICTIONARY and data.has("error"):
		_last_error = str(data["error"])
		if code != 0:
			return null
	if code != 0 and (typeof(data) != TYPE_DICTIONARY or not data.get("ok", false)):
		if _last_error.is_empty():
			_last_error = "CLI exit %d" % code
		return null
	return data


func _extract_last_json(text: String) -> String:
	var last := ""
	var i := 0
	while i < text.length():
		var ch := text[i]
		if ch == "{" or ch == "[":
			var end := _json_end(text, i)
			if end >= i:
				last = text.substr(i, end - i + 1)
				i = end + 1
				continue
		i += 1
	return last


func _json_end(text: String, start: int) -> int:
	var open_ch := text[start]
	var close_ch := "}" if open_ch == "{" else "]"
	var depth := 0
	var in_str := false
	var escape := false
	for i in range(start, text.length()):
		var ch := text[i]
		if in_str:
			if escape:
				escape = false
			elif ch == "\\":
				escape = true
			elif ch == "\"":
				in_str = false
			continue
		if ch == "\"":
			in_str = true
			continue
		if ch == open_ch:
			depth += 1
		elif ch == close_ch:
			depth -= 1
			if depth == 0:
				return i
	return -1


func product_check_notes(products: Array) -> PackedStringArray:
	var notes := PackedStringArray()
	for item in products:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var name := str(item.get("product", ""))
		var label := str(PRODUCT_LABELS.get(name, name))
		var err := str(item.get("error", "")).strip_edges()
		if err != "":
			notes.append("Couldn't check %s: %s" % [label, err])
			continue
		if bool(item.get("update_available", false)) and not _has_hash(item):
			notes.append("Couldn't check %s: update skipped: catalog entry has no checksum" % label)
	return notes


func check_status_summary(products: Array, queue: Array) -> String:
	if queue.size() > 0:
		return "%d update(s) available" % queue.size()
	var notes := product_check_notes(products)
	if notes.size() > 0:
		return "\n".join(notes)
	return "All products up to date"


## What went wrong, in words that say what to do. The reason the tool gave is kept in `update_error_kind`
## and in the log; it is never used to guess that the tool is missing.
func update_error_kind(raw: String) -> String:
	var text := raw.strip_edges()
	var low := text.to_lower()
	if text.begins_with(CLI_MISSING):
		return "tool_missing"
	if text.is_empty() or text == "Update check skipped":
		return "unknown"
	if text.begins_with("empty CLI"):
		return "empty"
	if text.begins_with("failed to parse JSON"):
		return "unreadable"
	for needle in ["unknown flag", "unknown command", "unknown product", "flag provided but not defined", "usage:"]:
		if low.find(needle) >= 0:
			return "tool_old"
	for needle in ["dial tcp", "no such host", "connection refused", "connection reset", "timeout", "timed out", "deadline exceeded", "unreachable", "tls:", "eof", "network is", "proxyconnect", "i/o"]:
		if low.find(needle) >= 0:
			return "network"
	for needle in ["manifest", "catalog", "launcher.json", "checksum", "sha256", "http 4", "http 5", "status 4", "status 5", "not in hub", "no hub download", "empty "]:
		if low.find(needle) >= 0:
			return "catalog"
	if low.begins_with("cli exit"):
		return "failed"
	return "other"


func friendly_update_error(raw: String) -> String:
	var text := raw.strip_edges()
	match update_error_kind(text):
		"tool_missing":
			var where := text.trim_prefix(CLI_MISSING)
			if where == "":
				return "The update tool (blazium-cli) was not found. Open Command line tools in your profile and choose Repair."
			return Locale.say("The update tool (blazium-cli) was not found in {0}. Open Command line tools in your profile and choose Repair.", [where])
		"unknown":
			return "No update information is available yet. Try again in a few minutes."
		"empty":
			return "The update tool returned nothing. Try again later."
		"unreadable":
			return "The update tool returned a response that could not be read. Try again later."
		"tool_old":
			return "The update tool is too old for this launcher. Open Command line tools in your profile and choose Update."
		"network":
			return "Could not reach the update service. Check your connection and try again."
		"catalog":
			return "The update catalog is missing or invalid right now. Try again later."
		"failed":
			return "The update tool failed. Try again later."
	return text

## The .deb is in no package source, so "apt upgrade" does not find a new one. The person downloads it.
const APP_PAGE := "https://blazium.games/app"
const GET_PACKAGE := "Download the new .deb file from blazium.games/app and install it. Then start the launcher again."


func packaged_update_block(exe_dir: String, os_name: String) -> String:
	if os_name == "Windows":
		return ""
	var clean := exe_dir.replace("\\", "/")
	if clean == "/opt/blazium/games" or clean.begins_with("/opt/blazium/games/"):
		return GET_PACKAGE
	return ""


func _open_app_page() -> void:
	External.open(APP_PAGE)


func update_quit_block(running: bool, installing: bool) -> String:
	if running or installing:
		return "A game is running or an install is in progress. The update will apply when that finishes."
	return ""


func _process(_delta: float) -> void:
	if not _quit_when_idle:
		set_process(false)
		return
	if update_quit_block(Installs.any_running(), Installs.install_in_progress()) != "":
		return
	_quit_when_idle = false
	get_tree().quit()

## --- Command line tools -------------------------------------------------------------------------------

func cli_busy() -> bool:
	return _cli_busy


## Where Install puts blazium-cli for this person. No administrator is needed.
func cli_target() -> String:
	var os_name := OS.get_name()
	var dir := CliTools.user_dir(os_name, OS.get_environment("LOCALAPPDATA"), OS.get_environment("HOME"))
	return "" if dir.is_empty() else dir.path_join(CliTools.exe_name(os_name))


func _cli_version(path: String) -> String:
	var output: Array = []
	var code := OS.execute(path, PackedStringArray(["--version"]), output, true, false)
	if code != 0 or output.is_empty():
		return ""
	return CliTools.parse_version(str(output[0]))


## True when a folder on PATH holds blazium-cli, so a terminal finds it by name.
func cli_on_path() -> bool:
	var os_name := OS.get_name()
	var sep := ";" if os_name == "Windows" else ":"
	var exe := CliTools.exe_name(os_name)
	for dir in OS.get_environment("PATH").split(sep, false):
		if FileAccess.file_exists(str(dir).path_join(exe)):
			return true
	return false


## Everything the panel and the `cli_status` tool say about blazium-cli. Reads only; it changes nothing.
func cli_status() -> Dictionary:
	var os_name := OS.get_name()
	var exe := CliTools.exe_name(os_name)
	var found := resolve_cli()
	var bundled := install_dir().path_join(exe)
	var target := cli_target()
	var mine := target != "" and FileAccess.file_exists(target)
	var user_dir := target.get_base_dir() if target != "" else ""
	var user_on_path := CliTools.on_path(user_dir, OS.get_environment("PATH"), os_name)
	var version := _cli_version(found) if found != "" else ""
	var user_version := _cli_version(target) if mine else ""
	var state := "missing"
	if found != "" and version != "":
		state = "ready"
	elif found != "":
		state = "broken"
	elif mine:
		state = "user_copy_only"
	return {
		"state": state,
		"path": found,
		"version": version,
		"bundled": FileAccess.file_exists(bundled),
		"user_path": target if mine else "",
		"user_version": user_version,
		"user_dir": user_dir,
		"on_path": cli_on_path(),
		"user_dir_on_path": user_on_path,
		"last_update": _last_summary,
		"busy": _cli_busy,
	}


## One line each for the panel.
func cli_lines(status: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	if updates_managed():
		var state := str(status.get("state", ""))
		if state == "ready" or state == "user_copy_only":
			lines.append("The command line tools are installed on this computer.")
		else:
			lines.append("Ask your administrator if you need the command line tools.")
		return lines
	match str(status.get("state", "")):
		"ready":
			lines.append(Locale.say("blazium-cli {0} is installed at {1}", [status.get("version", ""), status.get("path", "")]))
		"broken":
			lines.append(Locale.say("blazium-cli was found at {0} but did not answer. Choose Repair.", [status.get("path", "")]))
		"user_copy_only":
			lines.append(Locale.say("blazium-cli {0} is installed for you at {1}", [status.get("user_version", ""), status.get("user_path", "")]))
		_:
			lines.append("blazium-cli is not installed. Choose Install.")
	if str(status.get("user_path", "")) != "" and str(status.get("state", "")) != "user_copy_only":
		lines.append(Locale.say("Your own copy: {0} ({1})", [status.get("user_path", ""), status.get("user_version", "")]))
	if bool(status.get("on_path", false)):
		lines.append("A terminal finds it by name.")
	else:
		lines.append("A terminal does not find it by name yet. Choose Add to PATH.")
	return lines


## Installs or repairs blazium-cli for this person: the copy that came with the launcher when there is one,
## otherwise a download from the CDN, then GitHub, checked against the catalog's SHA-256 either way.
func install_cli() -> Dictionary:
	if updates_managed():
		return {"ok": false, "error": LabPolicy.UPDATES_OFF}
	if _cli_busy:
		return {"ok": false, "error": "Another command line tools job is running."}
	var os_name := OS.get_name()
	var target := cli_target()
	if target == "":
		return {"ok": false, "error": "Could not work out where to install blazium-cli."}
	_cli_busy = true
	cli_changed.emit()
	var bundled := install_dir().path_join(CliTools.exe_name(os_name))
	var result: Dictionary
	if FileAccess.file_exists(bundled):
		result = CliTools.install_copy(bundled, target, os_name)
		if bool(result.get("ok", false)):
			result["source"] = "bundled"
	else:
		result = await _download_cli(target, os_name)
	if bool(result.get("ok", false)):
		var version := _cli_version(target)
		if version == "":
			result = {"ok": false, "error": "blazium-cli was copied but did not answer. Try Repair again."}
		else:
			result["version"] = version
	_cli_busy = false
	_last_summary = ("blazium-cli %s installed at %s" % [result.get("version", ""), target]) if bool(result.get("ok", false)) else str(result.get("error", "Install failed"))
	status_changed.emit(_last_summary)
	cli_changed.emit()
	return result


func _download_cli(target: String, os_name: String) -> Dictionary:
	var platform := CliTools.platform_name(os_name)
	var arch := CliTools.arch_name(Engine.get_architecture_name())
	var listing := await _http(CliTools.CATALOG_URL)
	var catalog: Variant = JSON.parse_string(str(listing.get("text", ""))) if bool(listing.get("ok", false)) else null
	if not (catalog is Dictionary):
		return {"ok": false, "error": "Could not read the blazium-cli catalog. Check your connection and try again."}
	var asset := CliTools.asset_for(catalog, platform, arch)
	if asset.is_empty():
		return {"ok": false, "error": "The catalog has no checked download of blazium-cli for this system."}
	DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	var part := target + ".part"
	var last := "No download source answered."
	for url in CliTools.sources(asset):
		if FileAccess.file_exists(part):
			DirAccess.remove_absolute(part)
		var got := await _http(url, part)
		if not bool(got.get("ok", false)):
			last = "Could not download from %s (HTTP %d)." % [url.get_slice("/", 2), int(got.get("code", 0))]
			continue
		var problem := CliTools.check_file(part, str(asset["sha256"]), int(asset["size"]))
		if problem != "":
			last = problem
			DirAccess.remove_absolute(part)
			continue
		var placed := CliTools.promote(part, target, os_name)
		if bool(placed.get("ok", false)):
			placed["source"] = url.get_slice("/", 2)
			placed["version"] = str(asset["version"])
		return placed
	if FileAccess.file_exists(part):
		DirAccess.remove_absolute(part)
	return {"ok": false, "error": last}


func _http(url: String, file: String = "", seconds: float = 180.0) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = seconds
	if file != "":
		http.download_file = file
	add_child(http)
	if http.request(url) != OK:
		http.queue_free()
		return {"ok": false, "code": 0}
	var done: Array = await http.request_completed
	http.queue_free()
	var okay := int(done[0]) == HTTPRequest.RESULT_SUCCESS and int(done[1]) == 200
	return {"ok": okay, "code": int(done[1]), "text": (done[3] as PackedByteArray).get_string_from_utf8() if file == "" else ""}


## Updates blazium-cli with its own `update apply`, which checks the SHA-256 and uses the CDN with GitHub as the
## fallback. When the tool is missing or too old to do that, a repair brings it back instead.
func update_cli() -> Dictionary:
	if updates_managed():
		return {"ok": false, "error": LabPolicy.UPDATES_OFF}
	if is_portable_copy():
		return {"ok": false, "error": PORTABLE_UPDATE + " " + PORTABLE_PAGE}
	if _cli_busy:
		return {"ok": false, "error": "Another command line tools job is running."}
	if resolve_cli() == "":
		return await install_cli()
	_cli_busy = true
	cli_changed.emit()
	var checked: Variant = await _run(PackedStringArray(["update", "check", "--product", "cli", "--install-root", install_dir()]))
	var result := {"ok": false, "error": friendly_update_error(_last_error)}
	if checked != null:
		var item: Variant = _find_product_status((checked as Dictionary).get("products", []), "cli")
		if item == null:
			result = {"ok": true, "message": "blazium-cli is up to date.", "updated": false}
		else:
			var applied: Variant = await _run(PackedStringArray(["update", "apply", "--product", "cli"]))
			if applied != null:
				result = {"ok": true, "message": "blazium-cli updated to %s." % str(item.get("latest_version", "")), "updated": true}
			else:
				result = {"ok": false, "error": friendly_update_error(_last_error)}
	_cli_busy = false
	_last_summary = str(result.get("message", result.get("error", "")))
	status_changed.emit(_last_summary)
	cli_changed.emit()
	return result


## Adds this person's blazium-cli folder to their own PATH. Windows only; elsewhere it says what to add.
func add_cli_to_path() -> Dictionary:
	var target := cli_target()
	var dir := target.get_base_dir() if target != "" else ""
	if dir.is_empty() or not FileAccess.file_exists(target):
		return {"ok": false, "error": "Install blazium-cli first."}
	if OS.get_name() != "Windows":
		return {"ok": false, "error": "Add this line to your shell profile: export PATH=\"%s:$PATH\"" % dir}
	var output: Array = []
	var code := OS.execute("powershell.exe", PackedStringArray(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", CliTools.add_path_script(dir)]), output, true, false)
	if code != 0:
		return {"ok": false, "error": "Windows did not accept the change to your PATH."}
	cli_changed.emit()
	return {"ok": true, "message": "Added %s to your PATH. Open a new terminal to use it." % dir.replace("/", "\\")}

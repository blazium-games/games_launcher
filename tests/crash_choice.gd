extends SceneTree
## The choice for crash reports of the launcher: off until a yes, kept, and off on a shared computer.

const CrashChoice := preload("res://scripts/crash_choice.gd")
const LabPolicy := preload("res://scripts/lab_policy.gd")

var _failed := false


class FakeHost:
	extends RefCounted
	var restricted: Variant = false

	func is_authenticated() -> bool:
		return true

	func get_user_settings() -> Dictionary:
		return {"success": true, "data": {"telemetry_restricted": restricted}}

	func get_profile() -> Dictionary:
		return {"success": true, "data": {"username": "student"}}


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	var folder := OS.get_user_data_dir()
	var stamp := Time.get_ticks_usec()
	LabPolicy.use_for_tests({}, folder.path_join("shared-test-%d" % stamp))
	CrashChoice.use_for_tests(folder.path_join("crash-choice-test-%d" % stamp))
	check(not ProjectSettings.get_setting(CrashChoice.ENABLED), "the project starts with crash reports off")
	CrashChoice.choose(false)
	var main: Control = load("res://scripts/main.gd").new()
	root.add_child(main)
	await process_frame
	root.get_node("Session").use_host_for_tests(null)

	for page in ["login", "profile"]:
		main._show(page, {})
		var box: CheckBox = _find(main, "CrashReports")
		check(box != null and not box.button_pressed and not box.disabled, "%s: off until the person says yes" % page)
		check(box.text == "If the launcher crashes, open a window where I decide whether to send a crash report", "%s: says what happens" % page)
		box.button_pressed = true
		check(CrashChoice.allowed(), "%s: a yes is saved" % page)
		check(ProjectSettings.get_setting(CrashChoice.ENABLED), "%s: the engine gets the yes" % page)
		main._show(page, {})
		box = _find(main, "CrashReports")
		check(box.button_pressed, "%s: the page shows the yes" % page)
		box.button_pressed = false
		check(not CrashChoice.allowed(), "%s: a no is saved" % page)
		check(not ProjectSettings.get_setting(CrashChoice.ENABLED), "%s: the engine gets the no" % page)

	# A crash file of the last run. Without a yes it is deleted, with a yes it waits for the crash window.
	var crashes := CrashReporter.get_crash_directory()
	DirAccess.make_dir_recursive_absolute(crashes)
	var dump := crashes.path_join("choice-test.dmp")
	_write(dump)
	CrashChoice.at_start()
	check(not FileAccess.file_exists(dump), "without a yes the crash file is deleted at the next start")
	CrashChoice.choose(true)
	_write(dump)
	CrashChoice.at_start()
	check(FileAccess.file_exists(dump), "with a yes the crash file waits for the person")
	CrashChoice.choose(false)
	check(not FileAccess.file_exists(dump), "a later no deletes it")

	CrashChoice.choose(true)
	main._show("login", {})
	(_find(main, "SharedComputer") as CheckBox).button_pressed = true
	var shared: CheckBox = _find(main, "CrashReports")
	check(not CrashChoice.allowed() and shared.disabled and not shared.button_pressed, "sharing the computer turns crash reports off at once")
	check((_find(main, "CrashReportsHint") as Label).visible, "the page says why")
	CrashChoice.choose(true)
	check(not CrashChoice.allowed(), "a shared computer takes no yes")
	(_find(main, "SharedComputer") as CheckBox).button_pressed = false
	check(not (_find(main, "CrashReports") as CheckBox).disabled and not CrashChoice.allowed(), "the choice is free again and still off")

	CrashChoice.choose(true)
	LabPolicy.use_for_tests({"shared_computer": true})
	check(not CrashChoice.allowed(), "a policy of the administrator wins over a yes")
	CrashChoice.at_start()
	LabPolicy.use_for_tests({})
	check(not CrashChoice.allowed(), "a policy of the administrator removes the yes at the next start")

	# A student account without a confirmation of age. The host turns the answer of the service into this.
	var session := root.get_node("Session")
	var host := FakeHost.new()
	session.use_host_for_tests(host)
	CrashChoice.choose(true)
	_write(dump)
	host.restricted = true
	session._on_login_state(4, "")
	check(not CrashChoice.allowed() and not ProjectSettings.get_setting(CrashChoice.ENABLED), "a restricted account sends no crash reports")
	check(not FileAccess.file_exists(dump), "the crash file that waits is deleted at once")
	CrashChoice.choose(true)
	check(not CrashChoice.allowed(), "a restricted account takes no yes")
	main._show("profile", {})
	var off: CheckBox = _find(main, "CrashReports")
	var why: Label = _find(main, "CrashReportsHint")
	check(off.disabled and not off.button_pressed and why.visible and why.text == CrashChoice.RESTRICTED, "the page says why")
	for unclear: Variant in [null, "false", 0]:
		host.restricted = unclear
		session._validate_restored()
		check(CrashChoice.restricted(), "without a clear answer the last one stays")
	session.sign_out()
	check(CrashChoice.restricted(), "signing out does not turn reports on")
	host.restricted = false
	session._on_login_state(4, "")
	check(not CrashChoice.restricted() and CrashChoice.allowed(), "the person's own yes is back for an unrestricted account")
	CrashChoice.choose(false)

	session.use_host_for_tests(null)
	LabPolicy.reset_for_tests()
	CrashChoice.use_for_tests("")
	print("crash_choice: %s" % ("failed" if _failed else "ok"))
	quit(1 if _failed else 0)


func _write(path: String) -> void:
	FileAccess.open(path, FileAccess.WRITE).store_string("MDMP")


func _find(node: Node, wanted: String) -> Node:
	return node.find_child(wanted, true, false)

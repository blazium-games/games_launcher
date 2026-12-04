extends SceneTree
## The launcher's local MCP port is guarded by a per-run bearer that export builds read from a project setting.

const Bearer := preload("res://scripts/local_bearer.gd")

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	ProjectSettings.set_setting(Bearer.REQUIRE, false)
	ProjectSettings.set_setting(Bearer.SETTING, "")
	var first: String = Bearer.current()
	var second: String = Bearer.current()
	check(bool(ProjectSettings.get_setting(Bearer.REQUIRE)), "asking for the bearer turns the check on even when the exported project lacks the setting")
	check(first.begins_with("jamcp-"), "the bearer carries the jamcp- prefix")
	check(first.length() == 6 + 32, "the bearer is 128 random bits in hex")
	check(first == second, "the bearer stays the same for the whole run")
	check(str(ProjectSettings.get_setting(Bearer.SETTING)) == first, "the server reads the same value from the project setting")
	ProjectSettings.set_setting(Bearer.SETTING, "")
	check(Bearer.current() != first, "an emptied setting gets a fresh value, never an empty one")
	if _failed:
		quit(1)
		return
	print("local_bearer ok")
	quit(0)



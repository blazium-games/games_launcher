extends SceneTree
## The single-instance port is fixed for users. The test-only environment override must accept only a valid unprivileged port.

const SingleInstance := preload("res://scripts/single_instance_port.gd")

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _run() -> void:
	check(SingleInstance.port_from_env("") == SingleInstance.DEFAULT_PORT, "an unset override keeps the default port")
	check(SingleInstance.port_from_env("39300") == 39300, "a valid override is used")
	check(SingleInstance.port_from_env(" 39301 ") == 39301, "surrounding spaces are ignored")
	check(SingleInstance.port_from_env("80") == SingleInstance.DEFAULT_PORT, "a privileged port is refused")
	check(SingleInstance.port_from_env("70000") == SingleInstance.DEFAULT_PORT, "a port above 65535 is refused")
	check(SingleInstance.port_from_env("abc") == SingleInstance.DEFAULT_PORT, "a non-number is refused")
	check(SingleInstance.port_from_env("39300x") == SingleInstance.DEFAULT_PORT, "a trailing character is refused")
	check(SingleInstance.DEFAULT_PORT == 39219, "the default port did not change")
	if _failed:
		quit(1)
		return
	print("single_instance_port ok")
	quit(0)

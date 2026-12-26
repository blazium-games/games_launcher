extends SceneTree
## Running a command line tool without a thread: its output, its exit code, and closing while it runs.

const CliProcess := preload("res://scripts/cli_process.gd")

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _tool(posix: String, windows: String) -> CliProcess:
	var tool := CliProcess.new()
	var started := tool.start("cmd.exe", ["/d", "/c", windows]) if OS.get_name() == "Windows" else tool.start("/bin/sh", ["-c", posix])
	check(started, "the tool starts")
	return tool


func _wait(tool: CliProcess) -> void:
	var until := Time.get_ticks_msec() + 20000
	while tool.running() and Time.get_ticks_msec() < until:
		await process_frame
	check(not tool.running(), "the tool ends")


func _run() -> void:
	var tool := _tool("echo out; echo err >&2; exit 3", "echo out& echo err 1>&2& exit 3")
	await _wait(tool)
	check(tool.code == 3, "the exit code arrives, got %d" % tool.code)
	check(tool.text().contains("out") and tool.text().contains("err"), "both outputs arrive")

	tool = _tool("exit 0", "exit 0")
	await _wait(tool)
	check(tool.code == 0 and tool.text().is_empty(), "a quiet success")

	# More than a pipe holds.
	tool = _tool("i=0; while [ $i -lt 20000 ]; do echo 0123456789; i=$((i+1)); done", "for /l %i in (1,1,20000) do @echo 0123456789")
	await _wait(tool)
	check(tool.text().count("0123456789") == 20000, "a long output arrives complete, got %d lines" % tool.text().count("0123456789"))

	check(_left_over().is_empty(), "no output file stays behind")

	# Still running when the program closes. This crashed with a thread.
	tool = _tool("sleep 2", "ping -n 3 127.0.0.1 >nul")
	await create_timer(0.3).timeout
	check(tool.running(), "the last tool still runs")
	CliProcess.close_all()
	check(_left_over().is_empty(), "closing removes the output file of a running tool")
	print("cli_process: %s" % ("failed" if _failed else "ok"))
	quit(1 if _failed else 0)


func _left_over() -> Array:
	return Array(DirAccess.get_files_at(OS.get_user_data_dir())).filter(func (name: String) -> bool: return name.begins_with("cli-output-"))

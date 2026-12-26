extends RefCounted
## One run of blazium-cli without a thread. A thread that still waits for the tool when the launcher
## closes uses freed memory, and the launcher crashes. Here the launcher asks once per frame, so it can
## close at any time. The tool then goes on by itself.

## Exit code of the tool. It counts once running() is false.
var code := 1

const PREFIX := "cli-output-"
const STALE_SEC := 24 * 3600

## Output files of runs that have not ended.
static var _open: Dictionary = {}

var _pid := -1
var _pipes: Array[FileAccess] = []
var _file := ""
var _bytes := PackedByteArray()


func start(bin: String, args: PackedStringArray) -> bool:
	if OS.get_name() == "Windows":
		var pipe := OS.execute_with_pipe(bin, args)
		if pipe.is_empty():
			return false
		_pid = int(pipe["pid"])
		_pipes = [pipe["stdio"], pipe["stderr"]]
		return true
	# execute_with_pipe() of this engine also closes file number 0 here, so the output goes through a file.
	_drop_stale()
	_file = OS.get_user_data_dir().path_join("%s%d-%d" % [PREFIX, OS.get_process_id(), get_instance_id()])
	_open[_file] = true
	var argv: PackedStringArray = ["-c", "umask 077; out=\"$1\"; shift; exec \"$@\" >\"$out\" 2>&1", "sh", _file, bin]
	argv.append_array(args)
	_pid = OS.create_process("/bin/sh", argv)
	return _pid > 0


## Call once per frame until it is false.
func running() -> bool:
	if _pid <= 0:
		return false
	var alive := OS.is_process_running(_pid)
	# A full pipe stops the tool, so it is emptied while the tool runs.
	for pipe in _pipes:
		var ready := pipe.get_length()
		if ready > 0:
			_bytes.append_array(pipe.get_buffer(ready))
	if alive:
		return true
	code = OS.get_process_exit_code(_pid)
	if code > 255 and OS.get_name() != "Windows":
		# The engine keeps the raw wait status here.
		code = code >> 8
	_pid = -1
	_pipes.clear()
	if not _file.is_empty():
		_bytes = FileAccess.get_file_as_bytes(_file)
		DirAccess.remove_absolute(_file)
		_open.erase(_file)
	return false


func text() -> String:
	return _bytes.get_string_from_utf8()


## Call when the launcher closes: removes the output files of tools that still run.
static func close_all() -> void:
	for path: String in _open:
		DirAccess.remove_absolute(path)
	_open.clear()


## A tool that had just started can write its file after close_all(). The next day it goes.
static func _drop_stale() -> void:
	var folder := OS.get_user_data_dir()
	for name in DirAccess.get_files_at(folder):
		var path := folder.path_join(name)
		if name.begins_with(PREFIX) and Time.get_unix_time_from_system() - FileAccess.get_modified_time(path) > STALE_SEC:
			DirAccess.remove_absolute(path)

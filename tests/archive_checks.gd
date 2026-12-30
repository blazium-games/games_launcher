extends SceneTree
## Small archives that no honest tool would write. What can be installed is installed, without files that
## belong somewhere else. What cannot be installed gets a reason and leaves the previous copy alone.

const TWICE := "two different files with the same name"
const NAME := "a name that Windows cannot store"

var _failed := false


func _init() -> void:
	call_deferred("_run")


func check(ok: bool, what: String) -> void:
	if not ok:
		_failed = true
		push_error(what)


## Each case is a name, the files of the archive, and the files that get installed or the reason why nothing is.
func cases(windows: bool) -> Array:
	return [
		["parent folder", [["../escape.txt", "x"]], {}],
		["parent folder further in", [["a/../../escape.txt", "x"]], {}],
		["parent folder with backslashes", [["..\\escape.txt", "x"]], {}],
		["absolute path", [["/escape.txt", "x"]], {}],
		["network path", [["\\\\host\\share\\escape.txt", "x"]], {}],
		["drive letter", [["C:/escape.txt", "x"]], {}],
		["second stream", [["a.txt", "1"], ["a.txt:hidden", "x"]], {"a.txt": "1"}],
		["device", [["CON", "x"]], NAME if windows else {"CON": "x"}],
		["device with an ending", [["a/nul.txt", "x"]], NAME if windows else {"a/nul.txt": "x"}],
		["character that Windows does not allow", [["what?.txt", "x"]], NAME if windows else {"what?.txt": "x"}],
		["same name twice", [["a.txt", "1"], ["a.txt", "2"]], {"a.txt": "1"}],
		["same name twice, packed", [["a.txt", "1".repeat(5000)], ["a.txt", "2".repeat(5000)]], {"a.txt": "1".repeat(5000)}],
		["same name twice, the second is empty", [["a.txt", "1"], ["a.txt", ""]], {"a.txt": ""}],
		["same name twice, other size", [["a.txt", "1"], ["a.txt", "22"]], TWICE],
		["same name in other letters", [["a.txt", "1"], ["A.TXT", "22"]], {"a.txt": "22"} if windows else {"a.txt": "1", "A.TXT": "22"}],
		["larger than it says", [["a.txt", "x".repeat(5000), 5]], "damaged"],
		["smaller than it says", [["a.txt", "x", 5000]], "damaged"],
		["unknown method", [["a.txt", "x", 5, 0x81A4, 12]], "damaged"],
		["packed file", [["a.txt", "x".repeat(5000)]], {"a.txt": "x".repeat(5000)}],
		["huge", [["a.txt", "x", 600 * 1024 * 1024]], "512 MiB per-file limit"],
		["link", [["link", "../..", -1, 0xA1FF]], {"link": "../.."}],
		["file below a link", [["link", "../..", -1, 0xA1FF], ["link/x.txt", "x"]], "Could not"],
		["dot and space at the end", [["a.txt", "1"], ["a.txt.", "2"], ["b.txt ", "3"]], {"a.txt": "1", "a.txt.": "2", "b.txt ": "3"}],
		["dots, spaces and folders", [["a/", ""], ["./Con sole.txt", "x"], ["d/.hidden", "x"], ["com10", "x"]],
			{"Con sole.txt": "x", "d/.hidden": "x", "com10": "x"}],
	]


func _run() -> void:
	var installs: Node = root.get_node("Installs")
	var dir: String = installs.game_dir("archive-checks")
	installs._remove_dir(dir)
	DirAccess.make_dir_recursive_absolute(dir)
	for item in cases(OS.get_name() == "Windows"):
		var name := str(item[0])
		var folder := dir.path_join("case")
		installs._remove_dir(folder)
		var game := folder.path_join("deep/game")
		DirAccess.make_dir_recursive_absolute(game)
		_text(game.path_join("old.txt"), "previous copy")
		var archive := folder.path_join("deep/test.zip")
		_zip(archive, [["Game.exe", "game"]] + item[1])
		var ok: bool = installs._extract_zip(archive, game)
		var reason := str(installs._archive_error)
		if item[2] is String:
			check(not ok and reason.contains(item[2]), "%s: installed %s, the reason is \"%s\"" % [name, ok, reason])
			check(contents(game) == {"old.txt": "previous copy"}, name + ": the installed game is kept")
		else:
			var expected: Dictionary = {"Game.exe": "game"}.merged(item[2])
			check(ok and contents(game) == expected, "%s: installed %s %s, %s" % [name, ok, contents(game).keys(), reason])
		check(_names(folder) == ["deep"], "%s: outside %s" % [name, _names(folder)])
		check(_names(folder.path_join("deep")) == ["game", "test.zip"], "%s: beside the game %s" % [name, _names(folder.path_join("deep"))])

	for large in [100, 10000]:
		installs._large_file = large
		_zip(dir.path_join("size.zip"), [["a/packed.txt", "xy".repeat(2000)], ["stored.txt", "z".repeat(500)]])
		check(installs._extract_zip(dir.path_join("size.zip"), dir.path_join("size")), "a file above and below %d bytes" % large)
		check(FileAccess.get_file_as_string(dir.path_join("size/a/packed.txt")) == "xy".repeat(2000), "packed content, %d" % large)
		check(FileAccess.get_file_as_string(dir.path_join("size/stored.txt")) == "z".repeat(500), "stored content, %d" % large)
	_mod_says_why(installs)
	_links_are_not_followed(installs, dir)
	installs._remove_dir(dir)
	print("archive checks ", "failed" if _failed else "ok")
	quit(1 if _failed else 0)


## The reason reaches the person who installs a mod, not only the one who installs a game.
func _mod_says_why(installs: Node) -> void:
	var parent: String = installs.game_dir("archive-parent")
	var mod: String = installs.game_dir("archive-mod")
	DirAccess.make_dir_recursive_absolute(parent)
	DirAccess.make_dir_recursive_absolute(mod)
	_text(parent.path_join("installed.path"), parent.path_join("game.exe"))
	_zip(mod.path_join("source.zip"), [["a.txt", "1"], ["a.txt", "22"]])
	var body := FileAccess.get_file_as_bytes(mod.path_join("source.zip"))
	var result: Dictionary = installs._store({
		"game_uid": "archive-mod", "dest": mod.path_join("mod.zip"), "overlay": true, "parent_uid": "archive-parent",
		"overlay_dir": installs._overlay_dir("archive-parent", "mods/test"), "checksum": installs._sha256_hex(body),
	}, {"code": 200, "body": body})
	check(str(result.get("error", "")).contains(TWICE), "mod reason: " + str(result))
	installs._remove_dir(parent)
	installs._remove_dir(mod)


## Removing a game removes a link in its folder, never what the link points to.
func _links_are_not_followed(installs: Node, dir: String) -> void:
	var saves := dir.path_join("saves")
	var game := dir.path_join("linked")
	DirAccess.make_dir_recursive_absolute(saves)
	DirAccess.make_dir_recursive_absolute(game)
	_text(saves.path_join("save.txt"), "mine")
	var link := game.path_join("saves")
	if OS.get_name() == "Windows":
		OS.execute("cmd.exe", ["/c", "mklink", "/J", link.replace("/", "\\"), saves.replace("/", "\\")])
	else:
		OS.execute("ln", ["-s", saves, link])
	check(FileAccess.file_exists(link.path_join("save.txt")), "the test link works")
	installs._remove_dir(game)
	check(not DirAccess.dir_exists_absolute(game), "the game folder is gone")
	check(FileAccess.file_exists(saves.path_join("save.txt")), "the linked folder keeps its files")


## Every file below a folder with its text.
func contents(folder: String) -> Dictionary:
	var found := {}
	var dir := DirAccess.open(folder)
	# Linux hides names that start with a dot.
	dir.include_hidden = true
	for file in dir.get_files():
		found[file] = FileAccess.get_file_as_string(folder.path_join(file))
	for sub in dir.get_directories():
		var below := contents(folder.path_join(sub))
		for file in below:
			found[sub.path_join(file)] = below[file]
	return found


func _names(folder: String) -> Array:
	var names := Array(DirAccess.get_directories_at(folder)) + Array(DirAccess.get_files_at(folder))
	names.sort()
	return names


func _text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


## Writes a ZIP by hand: each file is [name, text, claimed size or -1, Unix mode, method].
## Files of more than 1000 bytes are packed.
func _zip(path: String, files: Array) -> void:
	var out := StreamPeerBuffer.new()
	var list := StreamPeerBuffer.new()
	for item in files:
		var name := str(item[0]).to_utf8_buffer()
		var body := str(item[1]).to_utf8_buffer()
		var size := int(item[2]) if item.size() > 2 and int(item[2]) >= 0 else body.size()
		var mode := int(item[3]) if item.size() > 3 else 0x81A4
		var checksum := _crc32(body)
		var method := 0
		if body.size() > 1000:
			method = 8
			var gzip := body.compress(FileAccess.COMPRESSION_GZIP)
			body = gzip.slice(10, gzip.size() - 8)
		if item.size() > 4:
			method = int(item[4])
		var at := out.get_position()
		out.put_u32(0x04034b50)
		list.put_u32(0x02014b50)
		list.put_u16(0x0314)
		for peer in [out, list]:
			peer.put_u16(20)
			peer.put_u16(0x0800)
			peer.put_u16(method)
			peer.put_u32(0x00210000)
			peer.put_u32(checksum)
			peer.put_u32(body.size())
			peer.put_u32(size)
			peer.put_u16(name.size())
			peer.put_u16(0)
		list.put_data(PackedByteArray([0, 0, 0, 0, 0, 0]))
		list.put_u32(mode << 16)
		list.put_u32(at)
		out.put_data(name)
		out.put_data(body)
		list.put_data(name)
	var start := out.get_position()
	out.put_data(list.data_array)
	out.put_u32(0x06054b50)
	out.put_u32(0)
	out.put_u16(files.size())
	out.put_u16(files.size())
	out.put_u32(list.get_size())
	out.put_u32(start)
	out.put_u16(0)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(out.data_array)
	file.close()


func _crc32(body: PackedByteArray) -> int:
	var crc := 0xFFFFFFFF
	for byte in body:
		crc ^= byte
		for _bit in 8:
			crc = (crc >> 1) ^ (0xEDB88320 if crc & 1 else 0)
	return crc ^ 0xFFFFFFFF

extends SceneTree
## The list of the mods of a game: turning one off takes its files away from the game,
## and two mods never replace each other's files.

const GAME := "switch-game"
const HAT := "switch-hat"
const CAR := "switch-car"

var _failed := false
var installs: Node


func _init() -> void:
	call_deferred("_run")


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


func _put(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


## Runs the real last step of an install with a ZIP that holds these files.
func _install(uid: String, folder: String, files: Dictionary) -> Dictionary:
	var dest: String = installs.game_dir(uid).path_join("download.zip")
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	var made := OS.get_user_data_dir().path_join("made.zip")
	var packer := ZIPPacker.new()
	packer.open(made)
	for name in files:
		packer.start_file(name)
		packer.write_file(str(files[name]).to_utf8_buffer())
		packer.close_file()
	packer.close()
	var body := FileAccess.get_file_as_bytes(made)
	return installs._store({
		"game_uid": uid, "dest": dest, "overlay": true, "parent_uid": GAME, "title": uid.to_upper(),
		"overlay_dir": installs._overlay_dir(GAME, folder), "checksum": installs._sha256_hex(body),
	}, {"code": 200, "body": body})


## How far apart two colors are for the eye, from 1 to 21.
func _contrast(a: Color, b: Color) -> float:
	var light := a.srgb_to_linear().get_luminance() + 0.05
	var dark := b.srgb_to_linear().get_luminance() + 0.05
	return maxf(light, dark) / minf(light, dark)


## A switch must be seen when it is off, and its state must not depend on the color alone.
func _switch_is_visible() -> void:
	var brand: GDScript = load("res://scripts/brand.gd")
	var theme: Theme = brand.theme()
	check(theme.get_color("checkbox_checked_color", "CheckBox") == brand.WHITE and theme.get_color("checkbox_unchecked_color", "CheckBox") == brand.WHITE, "nothing tints a check box")
	for state in ["", "_disabled"]:
		var on := theme.get_icon("checked" + state, "CheckBox").get_image()
		var off := theme.get_icon("unchecked" + state, "CheckBox").get_image()
		for card: Color in [brand.BG, brand.RAISED, brand.FIELD, brand.FIELD_HOVER]:
			check(_contrast(on.get_pixel(9, 1), card) >= 3.0 and _contrast(off.get_pixel(9, 1), card) >= 3.0, "the frame of a check box is visible")
		check(_contrast(on.get_pixel(8, 12), on.get_pixel(4, 5)) >= 3.0, "the tick is visible on its box")
		check(off.get_pixel(9, 9).a == 0.0, "an empty check box is empty")
	check(theme.get_color("button_checked_color", "CheckButton") == brand.WHITE and theme.get_color("button_unchecked_color", "CheckButton") == brand.WHITE, "nothing tints the switch")
	for kind in ["", "_mirrored"]:
		var on := theme.get_icon("checked" + kind, "CheckButton").get_image()
		var off := theme.get_icon("unchecked" + kind, "CheckButton").get_image()
		check(on.get_size() == Vector2i(44, 24) and off.get_size() == on.get_size(), "the switch has its size in both states")
		for image: Image in [on, off]:
			check(_contrast(image.get_pixel(22, 1), brand.FIELD) >= 3.0, "the frame of the switch is visible")
		var left := off.get_pixel(12, 12).a > 0.9
		check(left != (off.get_pixel(32, 12).a > 0.9) and left == (kind == ""), "an off switch has its knob on one side")
		check(on.get_pixel(32 if left else 12, 12).is_equal_approx(brand.WHITE), "an on switch has its knob on the other side")


func _run() -> void:
	_switch_is_visible()
	installs = root.get_node("Installs")
	var game: String = installs.game_dir(GAME)
	var exe := game.path_join("game").path_join("game.exe")
	_put(exe, "game")
	_put(game.path_join("installed.path"), exe)
	_put(game.path_join("mods/own.pck"), "put here by the player")
	var hat := game.path_join("mods/hat/hat.pck")
	var part := game.path_join("mods/hat/more/part.txt")

	check(_install(HAT, "mods/hat", {"hat.pck": "1", "more/part.txt": "p"}).get("ok", false), "the first mod installs")
	check(Array(installs.mods_of(GAME)) == [HAT], "the game lists its mod")
	check(installs.is_mod(HAT) and not installs.is_mod(GAME), "a mod is not a game")
	check(installs.launch(HAT).get("ok") == false, "a mod cannot be started")
	check(installs.mod_on(HAT), "a new mod is on")

	check(installs.set_mod_on(GAME, HAT, false).get("ok", false), "the mod turns off")
	check(not installs.mod_on(HAT) and not DirAccess.dir_exists_absolute(hat.get_base_dir()), "the game finds nothing of a mod that is off")
	check(FileAccess.file_exists(game.path_join("mods/own.pck")), "a file of the player stays")
	check(Array(installs.mods_of(GAME)) == [HAT], "a mod that is off stays in the list")

	# An update while it is off, without the file of the old version.
	check(_install(HAT, "mods/hat", {"hat.pck": "2"}).get("ok", false), "a mod that is off can be updated")
	check(not installs.mod_on(HAT) and not FileAccess.file_exists(hat), "the update keeps it off")
	check(installs.set_mod_on(GAME, HAT, true).get("ok", false), "the mod turns on again")
	check(FileAccess.get_file_as_string(hat) == "2" and not FileAccess.file_exists(part), "it comes back in the new version only")

	# Another mod with a file of the same name.
	var clash := _install(CAR, "mods", {"hat/HAT.pck": "car"})
	check(str(clash.get("error", "")).contains(HAT.to_upper()), "the message names the other mod")
	check(FileAccess.get_file_as_string(hat) == "2", "the file of the first mod is not replaced")
	installs.set_mod_on(GAME, HAT, false)
	check(_install(CAR, "mods", {"hat/hat.pck": "car"}).get("ok", false), "it installs when the first mod is off")
	check(installs.set_mod_on(GAME, HAT, true).get("ok") == false and not installs.mod_on(HAT), "the first mod stays off then")
	installs.uninstall(HAT)
	check(FileAccess.get_file_as_string(hat) == "car", "removing a mod that is off leaves the files of others")

	# A file that the player put in the way is never replaced, and nothing is left half moved.
	installs.set_mod_on(GAME, CAR, false)
	_put(hat, "player")
	check(installs.set_mod_on(GAME, CAR, true).get("ok") == false, "a file in the way stops the switch")
	check(FileAccess.get_file_as_string(hat) == "player" and not installs.mod_on(CAR), "the file in the way stays")

	installs._procs[GAME] = OS.get_process_id()
	check(str(installs.set_mod_on(GAME, CAR, true).get("error", "")) == "Close the game first", "not while the game runs")
	installs._procs.erase(GAME)
	check(installs.set_mod_on("another-game", CAR, true).get("ok") == false, "only through its own game")

	installs.uninstall(GAME)
	check(not installs.is_installed(CAR) and not DirAccess.dir_exists_absolute(installs.game_dir(CAR)), "the mods go with the game")
	if not _failed:
		print("mod switch ok")
	quit(1 if _failed else 0)

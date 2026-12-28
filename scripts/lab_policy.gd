extends RefCounted
## Managed policy for a shared or lab computer. An administrator writes one file at a fixed path that the
## launcher only reads:
##
##   Windows  C:/ProgramData/Blazium Games/Launcher/lab.cfg
##   Linux    /etc/blazium-games/launcher/lab.cfg
##
## The file is a Godot ConfigFile with a [lab] section of plain booleans (true or false, no quotes):
##
##   [lab]
##   shared_computer=true   ; no kept sign-in, no saved chat or library, nothing carried to the next person
##   disable_updates=true   ; no launcher, blazium-cli or crash reporter update checks or installs
##   hide_store=true        ; no Home shelves, search, buying or key redeeming
##   hide_wallet=true       ; no Wallet page, top-ups or spending balance
##   disable_chat=true      ; no chat connection, chat window, chat links or invites
##
##   games_folder="D:/Lab/Packages" ; optional read-only local package source managed by IT
##
## No file means the launcher behaves as it always has. A key that is missing, misspelled or not a boolean
## is left off and named in "problems". Only the administrator should be able to change the file; see
## docs/lab-policy.md for the folder permissions.
##
## Players may also opt in to shared mode before signing in. This never writes the administrator file.

const SECTION := "lab"
const WINDOWS_PATH := "C:/ProgramData/Blazium Games/Launcher/lab.cfg"
const LINUX_PATH := "/etc/blazium-games/launcher/lab.cfg"
const KEYS := ["shared_computer", "disable_updates", "hide_store", "hide_wallet", "disable_chat"]

const STORE_OFF := "The store is turned off on this computer."
const WALLET_OFF := "The wallet and purchases are turned off on this computer."
const CHAT_OFF := "Chat is turned off on this computer."
const UPDATES_OFF := "Updates on this computer are managed by its administrator."

## Pages each option closes. "home" is not here: with the store hidden Home opens the library instead.
const STORE_PAGES := ["search", "checkout", "redeem"]
const WALLET_PAGES := ["wallet", "topup", "checkout"]
## blazium:// hosts (after UriRouter.parse) each option closes.
const STORE_ROUTES := ["search", "buy", "redeem"]
const WALLET_ROUTES := ["wallet", "buy"]
const CHAT_ROUTES := ["chat_friend", "chat_game"]
## Player MCP tools each option refuses.
const STORE_TOOLS := ["search", "quote", "purchase", "redeem"]
const WALLET_TOOLS := ["purchase", "top_up_link"]
const CHAT_TOOLS := ["open_chat", "send_message", "invite", "join_channel"]

## The policy the running launcher uses, read once. Tests replace it with use_for_tests.
static var _active: Dictionary = {}
static var _loaded: bool = false
static var _choice_path := ""
static var _personal_shared := false
static var _choice_failed := false


## The fixed file for an operating system, or "" where the launcher reads no policy.
static func policy_path(os_name: String) -> String:
	match os_name:
		"Windows":
			return WINDOWS_PATH
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			return LINUX_PATH
	return ""


## Every option off: what the launcher does with no policy file.
static func defaults() -> Dictionary:
	var options := {"games_folder": ""}
	for key in KEYS:
		options[key] = false
	return options


## Reads one policy file. Returns {"found": bool, "path": String, "options": {key: bool}, "problems": [String]}.
static func read_file(path: String) -> Dictionary:
	var out := {"found": false, "path": path, "options": defaults(), "problems": []}
	if path.is_empty() or not FileAccess.file_exists(path):
		return out
	out["found"] = true
	var cfg := ConfigFile.new()
	var err := cfg.load(path)
	if err != OK:
		out["problems"].append("The policy file could not be read (error %d). No options are on." % err)
		return out
	var parsed := from_config(cfg)
	out["options"] = parsed["options"]
	out["problems"].append_array(parsed["problems"])
	return out


## The options in a loaded ConfigFile. Only real booleans count; "true" in quotes or 1 is a problem, not on.
static func from_config(cfg: ConfigFile) -> Dictionary:
	var options := defaults()
	var problems: Array = []
	if not cfg.has_section(SECTION):
		problems.append("The policy file has no [%s] section. No options are on." % SECTION)
		return {"options": options, "problems": problems}
	for key in cfg.get_section_keys(SECTION):
		var value: Variant = cfg.get_value(SECTION, key)
		if key == "games_folder":
			if typeof(value) == TYPE_STRING and valid_folder(str(value), OS.get_name()):
				options[key] = str(value).replace("\\", "/").trim_suffix("/")
			else:
				problems.append("games_folder must be a local absolute folder. Shared packages are off.")
			continue
		if not KEYS.has(key):
			problems.append("Unknown option %s is ignored." % key)
			continue
		if typeof(value) != TYPE_BOOL:
			problems.append("Option %s must be true or false without quotes. It is left off." % key)
			continue
		options[key] = value
	for section in cfg.get_sections():
		if section != SECTION:
			problems.append("Section [%s] is ignored." % section)
	return {"options": options, "problems": problems}


## Never look up packages on remote shares, at the filesystem root or in a
## Godot virtual directory. IT controls this value, never the signed-in account.
static func valid_folder(raw: String, system: String) -> bool:
	var path := raw.replace("\\", "/").trim_suffix("/")
	if path.is_empty() or path != path.strip_edges() or path.contains("//"):
		return false
	if system == "Windows":
		if path.length() < 4 or path.substr(1, 2) != ":/" or not path[0].to_lower() in "abcdefghijklmnopqrstuvwxyz":
			return false
		path = path.substr(3)
	else:
		if not path.begins_with("/"):
			return false
		path = path.substr(1)
	if path.contains(":") or path.contains("\n") or path.contains("\r"):
		return false
	for segment in path.split("/"):
		if segment.is_empty() or segment.ends_with(".") or segment.ends_with(" "):
			return false
	return true


static func games_folder() -> String:
	return str(active().get("games_folder", ""))


## The policy for this computer. Read from the fixed path the first time it is asked for.
static func active() -> Dictionary:
	if not _loaded:
		var read := read_file(policy_path(OS.get_name()))
		for problem in read["problems"]:
			push_warning("Launcher policy %s: %s" % [read["path"], problem])
		_active = read["options"]
		_load_choice(OS.get_user_data_dir().path_join("shared-computer"))
		_loaded = true
	return _active


## Test seam: the running launcher uses these options until reset_for_tests. Missing keys are off.
static func use_for_tests(options: Dictionary, choice_path: String = "") -> void:
	var merged := defaults()
	for key in KEYS:
		if options.has(key):
			merged[key] = bool(options[key])
	if valid_folder(str(options.get("games_folder", "")), OS.get_name()):
		merged["games_folder"] = str(options["games_folder"])
	_active = merged
	_load_choice(choice_path)
	_loaded = true


static func reset_for_tests() -> void:
	_active = {}
	_load_choice("")
	_loaded = false


static func on(options: Dictionary, key: String) -> bool:
	return bool(options.get(key, false))


static func shared_by_admin() -> bool:
	return on(active(), "shared_computer")


static func shared_computer() -> bool:
	return shared_by_admin() or _personal_shared


## An empty directory records the choice before the first sign-in. It survives a forced quit.
## It contains no account details. Disabling the choice can only remove an empty directory.
static func _load_choice(path: String) -> void:
	_choice_path = path
	_choice_failed = false
	_personal_shared = not path.is_empty() and DirAccess.dir_exists_absolute(path)


## A failed opt-in must also block sign-in from other entry points until the player retries.
static func choice_failed() -> bool:
	return _choice_failed


static func set_shared_choice(enabled: bool) -> bool:
	if shared_by_admin():
		return enabled
	_choice_failed = enabled
	if _choice_path.is_empty():
		return false
	var saved := DirAccess.dir_exists_absolute(_choice_path)
	if enabled and not saved:
		if DirAccess.make_dir_absolute(_choice_path) != OK:
			return false
	elif not enabled and saved:
		if DirAccess.remove_absolute(_choice_path) != OK:
			return false
	_personal_shared = enabled
	_choice_failed = false
	return true


static func updates_disabled() -> bool:
	return on(active(), "disable_updates")


static func store_hidden() -> bool:
	return on(active(), "hide_store")


static func wallet_hidden() -> bool:
	return on(active(), "hide_wallet")


static func chat_disabled() -> bool:
	return on(active(), "disable_chat")


## Buying and donating need both the store and the wallet.
static func may_buy(options: Dictionary) -> bool:
	return not on(options, "hide_store") and not on(options, "hide_wallet")


## The page Home opens: the library when the store is hidden.
static func home_page(options: Dictionary) -> String:
	return "library" if on(options, "hide_store") else "home"


## The top navigation, without the entries the policy hides.
static func nav_items(options: Dictionary) -> Array:
	var items: Array = []
	for item in [["Home", "home"], ["Browse", "search"], ["Library", "library"], ["Wallet", "wallet"], ["Friends", "friends"], ["Profile", "profile"]]:
		if item[1] in ["home", "search"] and on(options, "hide_store"):
			continue
		if item[1] == "wallet" and on(options, "hide_wallet"):
			continue
		items.append(item)
	return items


## Why a page is closed, or "" when it may open.
static func page_block(options: Dictionary, page: String) -> String:
	if on(options, "hide_store") and STORE_PAGES.has(page):
		return STORE_OFF
	if on(options, "hide_wallet") and WALLET_PAGES.has(page):
		return WALLET_OFF
	return ""


## Why a parsed blazium:// route is closed, or "" when it may open.
static func route_block(options: Dictionary, host: String) -> String:
	if on(options, "hide_store") and STORE_ROUTES.has(host):
		return STORE_OFF
	if on(options, "hide_wallet") and WALLET_ROUTES.has(host):
		return WALLET_OFF
	if on(options, "disable_chat") and CHAT_ROUTES.has(host):
		return CHAT_OFF
	return ""


## Why a player MCP tool is refused, or "" when it may run.
static func tool_block(options: Dictionary, tool_name: String) -> String:
	if on(options, "hide_store") and STORE_TOOLS.has(tool_name):
		return STORE_OFF
	if on(options, "hide_wallet") and WALLET_TOOLS.has(tool_name):
		return WALLET_OFF
	if on(options, "disable_chat") and CHAT_TOOLS.has(tool_name):
		return CHAT_OFF
	return ""


## What an agent may read about the policy: the options only, never the path's contents beyond them.
static func summary(options: Dictionary) -> Dictionary:
	var out := {}
	for key in KEYS:
		out[key] = on(options, key)
	return out

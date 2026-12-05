extends Node
## Loopback remote_control on port 39220. Own token in launcher_remote.json. Eval stays off.

const DEFAULT_PORT := 39220
const OwnerOnlyFile := preload("res://scripts/owner_only_file.gd")
const LocalBearer := preload("res://scripts/local_bearer.gd")

var host: String = "127.0.0.1"
var port: int = DEFAULT_PORT
var token: String = ""
var config_path: String = ""
var ensure_only: bool = false


func _ready() -> void:
	for arg in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		var text := str(arg)
		if text == "--ensure-launcher-remote":
			ensure_only = true
	call_deferred("_bootstrap")


func _bootstrap() -> void:
	config_path = _user_path()
	_ensure_file()
	_apply_settings()
	if ensure_only:
		get_tree().quit(0)
		return
	_start()
	_register()
	_publish_mcp_bearer()


func _user_path() -> String:
	if OS.get_name() == "Windows":
		var base := OS.get_environment("APPDATA")
		if base.is_empty():
			base = OS.get_environment("USERPROFILE").path_join("AppData").path_join("Roaming")
		return base.path_join("blazium").path_join("launcher_remote.json")
	var home := OS.get_environment("HOME")
	if home.is_empty():
		home = OS.get_environment("USERPROFILE")
	return home.path_join(".config").path_join("blazium").path_join("launcher_remote.json")


func should_register_user_scheme(os_name: String, uid: int) -> bool:
	if os_name == "Windows":
		return false
	return uid > 0


func register_user_scheme() -> void:
	var uid := 1
	if OS.get_name() != "Windows":
		var output: Array = []
		if OS.execute("id", PackedStringArray(["-u"]), output, true) == 0 and output.size() > 0:
			uid = int(str(output[0]).strip_edges())
	if not should_register_user_scheme(OS.get_name(), uid):
		return
	OS.execute("xdg-mime", PackedStringArray(["default", "blazium-games-uri.desktop", "x-scheme-handler/blazium"]), [], true)


func _valid(path: String) -> bool:
	var parsed = _read_owner_only(path)
	return not str(parsed.get("token", "")).is_empty()


func _read_owner_only(path: String) -> Dictionary:
	var body := OwnerOnlyFile.read(path)
	if body.strip_edges().is_empty():
		return {}
	var raw = JSON.parse_string(body)
	return raw if raw is Dictionary else {}


func _ensure_file() -> void:
	var parsed := _read_owner_only(config_path)
	token = str(parsed.get("token", "")).strip_edges()
	if token.is_empty():
		token = _random_token()
	host = "127.0.0.1"
	port = DEFAULT_PORT
	_write_file(int(parsed.get("created_unix", Time.get_unix_time_from_system())))


func _write_file(created_unix: int) -> void:
	var payload := {
		"host": host,
		"port": port,
		"token": token,
		"executable": OS.get_executable_path(),
		"created_unix": created_unix,
	}
	var bearer := mcp_bearer()
	if not bearer.is_empty():
		payload["mcp_token"] = bearer
	if not OwnerOnlyFile.write(config_path, JSON.stringify(payload, "\t")):
		push_warning("launcher_remote.json could not be written owner-only")


## The MCP endpoint on this port wants its own per-launch bearer, not the remote token. Without it
## in the owner-only file no agent could ever connect.
func mcp_bearer() -> String:
	# Only an editor build checks the executor's bearer. An export build checks the project setting, even when the class is present.
	if not OS.has_feature("editor") or not ClassDB.class_exists("JustAMCPToolExecutor") or not ClassDB.can_instantiate("JustAMCPToolExecutor"):
		return LocalBearer.current()
	var executor = ClassDB.instantiate("JustAMCPToolExecutor")
	if executor == null:
		return ""
	var bearer := str(executor.call("instance_bearer"))
	if executor is RefCounted:
		return bearer
	executor.free()
	return bearer


func _publish_mcp_bearer() -> void:
	if mcp_bearer().is_empty():
		return
	var parsed := _read_owner_only(config_path)
	_write_file(int(parsed.get("created_unix", Time.get_unix_time_from_system())))


## The server reuses an HTTP listener that is already open, so it can end up on a port other than
## the one asked for. The file must name the port that is really listening, or no client can connect.
func advertised_port(configured: int, actual: int) -> int:
	if actual > 0 and actual <= 65535:
		return actual
	return configured


func _random_token() -> String:
	var crypto := Crypto.new()
	return crypto.generate_random_bytes(32).hex_encode()


func _apply_settings() -> void:
	ProjectSettings.set_setting("blazium/remote_control/server_enabled", true)
	ProjectSettings.set_setting("blazium/remote_control/allow_runtime", true)
	ProjectSettings.set_setting("blazium/remote_control/server_port", port)
	ProjectSettings.set_setting("blazium/remote_control/bind_address", host)
	ProjectSettings.set_setting("blazium/remote_control/token", token)
	ProjectSettings.set_setting("blazium/remote_control/allow_eval", false)


func _start() -> void:
	if not Engine.has_singleton("RemoteControlServer"):
		return
	var server = Engine.get_singleton("RemoteControlServer")
	if server.has_method("set_token"):
		server.set_token(token)
	if server.has_method("start") and not (server.has_method("is_started") and bool(server.is_started())):
		server.start()
	if server.has_method("get_port"):
		var actual := advertised_port(port, int(server.get_port()))
		if actual != port:
			port = actual
			var parsed := _read_owner_only(config_path)
			_write_file(int(parsed.get("created_unix", Time.get_unix_time_from_system())))


func _register() -> void:
	if not Engine.has_singleton("RemoteControlRegistry"):
		return
	var registry = Engine.get_singleton("RemoteControlRegistry")
	if not registry.has_method("register_command"):
		return
	registry.register_command("ping", Callable(self, "_ping"), "Liveness")
	registry.register_command("focus", Callable(self, "_focus"), "Focus the launcher")
	registry.register_command("open_uri", Callable(self, "_open_uri"), "Forward a blazium:// URI")
	registry.register_command("launcher_state", Callable(self, "_launcher_state"), "Read current launcher state without secrets")
	registry.register_command("uri_check", Callable(self, "_uri_check"), "Validate a blazium:// URI without navigating")


func _ping(_args: Dictionary) -> Dictionary:
	return {"ok": true, "pong": true}


func _focus(_args: Dictionary) -> Dictionary:
	Shell.focus_window()
	return {"ok": true, "focused": true}


func _open_uri(args: Dictionary) -> Dictionary:
	var uri := str(args.get("uri", ""))
	if not uri.begins_with("blazium://"):
		return {"ok": false, "error": "uri required"}
	UriRouter.open_uri(uri)
	return {"ok": true, "uri": uri}


func _launcher_state(_args: Dictionary) -> Dictionary:
	var mcp := get_node_or_null("/root/PlayerMcp")
	if mcp == null or not mcp.has_method("launcher_state_snapshot"):
		return {"ok": false, "error": "PlayerMcp unavailable"}
	return mcp.call("launcher_state_snapshot")


func _uri_check(args: Dictionary) -> Dictionary:
	var uri := str(args.get("uri", "")).strip_edges()
	if uri.is_empty():
		return {"ok": false, "error": "uri is required"}
	var mcp := get_node_or_null("/root/PlayerMcp")
	if mcp == null or not mcp.has_method("uri_check_snapshot"):
		return {"ok": false, "error": "PlayerMcp unavailable"}
	return mcp.call("uri_check_snapshot", uri)

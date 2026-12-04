extends RefCounted
## The per-run bearer for the launcher's local MCP port in export builds, which have no executor class
## to make one. The server compares the Authorization header with this project setting (see
## require_local_bearer in project.godot) and refuses everything until the setting is filled.

const SETTING := "blazium/justamcp/local_bearer"
const REQUIRE := "blazium/justamcp/require_local_bearer"


## The editor leaves a setting out of the exported project when it equals the default the editor registers,
## and the export build has no such default, so the launcher turns the check on itself at start.
static func require() -> void:
	ProjectSettings.set_setting(REQUIRE, true)


static func current() -> String:
	require()
	if ProjectSettings.has_setting(SETTING):
		var value := str(ProjectSettings.get_setting(SETTING))
		if not value.is_empty():
			return value
	var crypto := Crypto.new()
	var made := "jamcp-" + crypto.generate_random_bytes(16).hex_encode()
	ProjectSettings.set_setting(SETTING, made)
	return made

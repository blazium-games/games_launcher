extends RefCounted
## Pure helpers for the "Command line tools" panel: where blazium-cli lives for one person, which
## downloads are allowed, and how a copy or a download is proven good. Nothing here touches the network
## or the registry; LauncherUpdates does that and calls these to decide and to check.

const CATALOG_URL := "https://cdn.blazium.app/cli/cli.json"
const CDN_PREFIX := "https://cdn.blazium.app/cli/"
const GITHUB_PREFIX := "https://github.com/blazium-games/blazium-cli/releases/download/"
## Nothing bigger than this is accepted as a blazium-cli download.
const MAX_BYTES := 200 * 1024 * 1024


static func platform_name(os_name: String) -> String:
	return "windows" if os_name == "Windows" else "linux"


static func arch_name(engine_arch: String) -> String:
	match engine_arch:
		"x86_64":
			return "x86_64"
		"x86_32":
			return "x86_32"
	return engine_arch


static func exe_name(os_name: String) -> String:
	return "blazium-cli.exe" if os_name == "Windows" else "blazium-cli"


## Where "Install" puts the tool: a folder only this person can write, so no administrator is needed.
static func user_dir(os_name: String, local_app_data: String, home: String) -> String:
	if os_name == "Windows":
		if local_app_data.strip_edges().is_empty():
			return ""
		return local_app_data.replace("\\", "/").path_join("Blazium").path_join("bin")
	if home.strip_edges().is_empty():
		return ""
	return home.path_join(".local").path_join("bin")


## True when `dir` is one of the folders in a PATH string. Case does not matter on Windows.
static func on_path(dir: String, path_env: String, os_name: String) -> bool:
	if dir.is_empty():
		return false
	var sep := ";" if os_name == "Windows" else ":"
	var want := _norm(dir, os_name)
	for part in path_env.split(sep, false):
		if _norm(part, os_name) == want:
			return true
	return false


static func _norm(path: String, os_name: String) -> String:
	var text := path.strip_edges().replace("\\", "/")
	while text.length() > 1 and text.ends_with("/"):
		text = text.substr(0, text.length() - 1)
	return text.to_lower() if os_name == "Windows" else text


## "blazium-cli version 0.1.25" gives "0.1.25". Anything else gives an empty string.
static func parse_version(output: String) -> String:
	var line := output.strip_edges().split("\n")[0].strip_edges()
	var head := "blazium-cli version "
	if not line.begins_with(head):
		return ""
	var version := line.substr(head.length()).strip_edges().split(" ")[0]
	if version.begins_with("v"):
		version = version.substr(1)
	return version if not version.is_empty() and version.substr(0, 1).is_valid_int() else ""


static func is_sha256(text: String) -> bool:
	var digest := text.strip_edges().to_lower()
	if digest.begins_with("sha256:"):
		digest = digest.trim_prefix("sha256:")
	if digest.length() != 64:
		return false
	for i in digest.length():
		var ch := digest.unicode_at(i)
		if not ((ch >= 48 and ch <= 57) or (ch >= 97 and ch <= 102)):
			return false
	return true


static func clean_sha256(text: String) -> String:
	var digest := text.strip_edges().to_lower()
	return digest.trim_prefix("sha256:")


## The newest download for this system from the catalog, or an empty dictionary when it has none or the
## entry has no usable checksum. `{version, url, sha256, size, github_url}`.
static func asset_for(catalog: Dictionary, platform: String, arch: String) -> Dictionary:
	var latest := str(catalog.get("latest", "")).strip_edges()
	var versions: Variant = catalog.get("versions", {})
	if latest.is_empty() or not (versions is Dictionary) or not versions.has(latest):
		return {}
	var entry: Variant = versions[latest]
	if not (entry is Dictionary):
		return {}
	var downloads: Variant = entry.get("downloads", [])
	if not (downloads is Array):
		return {}
	for item in downloads:
		if not (item is Dictionary):
			continue
		if str(item.get("platform", "")) != platform or str(item.get("arch", "")) != arch:
			continue
		var url := str(item.get("download_url", "")).strip_edges()
		if not allowed_url(url) or not is_sha256(str(item.get("sha256", ""))):
			continue
		var size := int(item.get("size", 0))
		if size <= 0 or size > MAX_BYTES:
			continue
		return {
			"version": latest,
			"url": url,
			"sha256": clean_sha256(str(item["sha256"])),
			"size": size,
			"github_url": github_url(latest, platform, arch),
		}
	return {}


static func github_url(version: String, platform: String, arch: String) -> String:
	if version.is_empty() or not version.substr(0, 1).is_valid_int():
		return ""
	var suffix := ".exe" if platform == "windows" else ""
	return "%sv%s/blazium-cli-%s-%s%s" % [GITHUB_PREFIX, version, platform, arch, suffix]


## Only the engine CDN and the project's own GitHub releases are download sources.
static func allowed_url(url: String) -> bool:
	if not url.begins_with("https://") or url.contains("@") or url.contains(" ") or url.contains(".."):
		return false
	return url.begins_with(CDN_PREFIX) or url.begins_with(GITHUB_PREFIX)


## Where to try, in order: the CDN, then GitHub for the same bytes. Both must match the same checksum.
static func sources(asset: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for key in ["url", "github_url"]:
		var url := str(asset.get(key, ""))
		if allowed_url(url) and not out.has(url):
			out.append(url)
	return out


## An empty string when the file is what the catalog says, otherwise the reason it is not.
static func check_file(path: String, sha256: String, size: int) -> String:
	if not FileAccess.file_exists(path):
		return "The download is missing."
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return "The download could not be read."
	var length := file.get_length()
	file.close()
	if size > 0 and length != size:
		return "The download is %d bytes, not the %d that were expected." % [length, size]
	if FileAccess.get_sha256(path).to_lower() != clean_sha256(sha256):
		return "The download does not match its SHA-256 checksum."
	return ""


## Copies `source` to `target` through a temporary file next to it, proves the copy has the same SHA-256,
## then puts it in place. A failed copy leaves the old file alone.
static func install_copy(source: String, target: String, os_name: String) -> Dictionary:
	if not FileAccess.file_exists(source):
		return {"ok": false, "error": "The bundled copy was not found next to the launcher."}
	var want := FileAccess.get_sha256(source).to_lower()
	var folder := target.get_base_dir()
	if DirAccess.make_dir_recursive_absolute(folder) != OK and not DirAccess.dir_exists_absolute(folder):
		return {"ok": false, "error": "Could not create %s." % folder}
	var part := target + ".part"
	if FileAccess.file_exists(part):
		DirAccess.remove_absolute(part)
	if DirAccess.copy_absolute(source, part) != OK:
		return {"ok": false, "error": "Could not copy the tool into %s." % folder}
	if FileAccess.get_sha256(part).to_lower() != want:
		DirAccess.remove_absolute(part)
		return {"ok": false, "error": "The copy did not match the original, so it was discarded."}
	return promote(part, target, os_name)


## Puts a checked file in place, keeping the one it replaces as `.old` until the next install.
static func promote(part: String, target: String, os_name: String) -> Dictionary:
	if os_name != "Windows":
		OS.execute("chmod", PackedStringArray(["755", part]))
	if FileAccess.file_exists(target):
		var backup := target + ".old"
		if FileAccess.file_exists(backup):
			DirAccess.remove_absolute(backup)
		DirAccess.rename_absolute(target, backup)
	if DirAccess.rename_absolute(part, target) != OK:
		DirAccess.remove_absolute(part)
		return {"ok": false, "error": "Could not put the tool in place. Close anything using it and try again."}
	return {"ok": true, "path": target, "sha256": FileAccess.get_sha256(target).to_lower()}


## PowerShell that adds `dir` to this person's PATH once. Only the user's own environment is touched.
static func add_path_script(dir: String) -> String:
	var folder := dir.replace("/", "\\").replace("'", "''")
	return "$d = '%s'; $p = [Environment]::GetEnvironmentVariable('Path', 'User'); if ($null -eq $p) { $p = '' }; $parts = $p -split ';' | Where-Object { $_ -ne '' }; if ($parts -notcontains $d) { [Environment]::SetEnvironmentVariable('Path', (($parts + $d) -join ';'), 'User') }" % folder

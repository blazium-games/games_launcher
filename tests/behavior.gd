extends SceneTree

var _failed := false


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var updates: Node = root.get_node_or_null("LauncherUpdates")
	var router: Node = root.get_node_or_null("UriRouter")
	var installs: Node = root.get_node_or_null("Installs")
	var single: Node = root.get_node_or_null("SingleInstance")
	var session: Node = root.get_node_or_null("Session")
	var external: Node = root.get_node_or_null("External")
	if updates == null or router == null or installs == null or single == null or session == null or external == null:
		push_error("autoload missing")
		quit(1)
		return
	# These checks assume no host, which is what the stock engine gives. The Blazium editor registers a real one.
	session.use_host_for_tests(null)
	_launcher_updates(updates)
	_uri(router)
	_channels(installs)
	_checksums(installs)
	_commands(single, external)
	_session(session)
	_install_safety(installs, session)
	_chat_and_wallet(session)
	_sweep(installs, session, updates, router)
	if _failed:
		quit(1)
		return
	print("behavior ok")
	quit(0)


func check(cond: bool, message: String) -> void:
	if not cond:
		_failed = true
		push_error(message)


## The launcher as the .deb installs it: the question opens the download page and starts no update.
func _package_question() -> void:
	var script := GDScript.new()
	script.source_code = """extends "res://scripts/launcher_updates.gd"
var opened := 0
var ran := 0
func install_dir() -> String:
	return "/opt/blazium/games"
func _open_app_page() -> void:
	opened += 1
func _run(_args: PackedStringArray) -> Variant:
	ran += 1
	return null
"""
	check(script.reload() == OK, "the package launcher compiles")
	var package: Node = script.new()
	root.add_child(package)
	package._queue = [{"product": "launcher", "update_available": true, "latest_version": "9999.0.0", "current_version": "0.1.0", "sha256": "ab".repeat(32)}]
	package._show_next()
	check(package._dialog.dialog_text == "BlaziumLauncher 9999.0.0 is available (current 0.1.0). Download the new .deb file from blazium.games/app and install it. Then start the launcher again.", "the question says how to update, got %s" % package._dialog.dialog_text)
	check(package._dialog.ok_button_text == "Open download page", "the button opens the page")
	package._on_accepted()
	check(package.opened == 1 and package.ran == 0, "the page opens once and blazium-cli does not start")
	check(package.get_last_summary() == package.GET_PACKAGE, "the status repeats what to do")
	package._dialog.queue_free()
	package.queue_free()


func _launcher_updates(updates: Node) -> void:
	var products: Array = [
		{"product": "launcher", "update_available": true, "latest_version": "0.2.0", "current_version": "0.1.0", "sha256": "ab".repeat(32)},
		{"product": "cli", "update_available": true, "latest_version": "0.2.0", "current_version": "0.1.0", "sha256": "ab".repeat(32)},
		{"product": "crash_reporter", "update_available": true, "latest_version": "0.2.0", "current_version": "0.1.0", "sha256": "ab".repeat(32)},
	]
	var queue: Array = updates.build_update_queue(products, {})
	check(queue.size() == 1 and str(queue[0].get("product", "")) == "launcher", "launcher update skips bundled tools")
	var dismissed := {"launcher": true}
	var portable: Array = updates.build_update_queue(products, {}, true)
	check(portable.size() == 1 and portable[0].product == "launcher", "portable update is a single download")
	check(updates.build_update_queue(products, dismissed, true).is_empty(), "no separate updates inside a portable image")
	check(updates.packaged_update_block("/home/test/Games", "Linux") == "", "unpackaged Linux is unchanged")
	check(updates.packaged_update_block("C:/Games", "Windows") == "", "Windows setup is unchanged")
	var skipped: Array = updates.build_update_queue(products, dismissed)
	check(skipped.size() == 2, "dismissed launcher still offers cli and crash reporter")
	check(str(skipped[0].get("product", "")) == "cli" and str(skipped[1].get("product", "")) == "crash_reporter", "bundled tools follow a declined launcher update")
	var downgrade = updates._find_product_status([
		{"product": "cli", "update_available": true, "latest_version": "0.1.0", "current_version": "0.2.0"},
	], "cli")
	check(downgrade == null, "downgrade is not an update")
	var unsigned = updates._find_product_status([
		{"product": "cli", "update_available": true, "latest_version": "0.3.0", "current_version": "0.1.0"},
	], "cli")
	check(unsigned == null, "update without a hash is refused")
	check(not updates.update_is_upgrade("1.0.0", "1.2.0"), "older is not an upgrade")
	check(not updates.update_is_upgrade("1.2.0", "1.2.0"), "same version is not an upgrade")
	check(updates.update_is_upgrade("1.2.0", "1.0.0"), "newer is an upgrade")
	check(not updates.update_is_upgrade("1.2.0", ""), "missing floor is not an upgrade")
	check(updates._parse("", 1) == null, "empty cli output")
	var parsed = updates._parse("noise\n{\"ok\": true, \"products\": []}", 0)
	check(typeof(parsed) == TYPE_DICTIONARY and bool(parsed.get("ok", false)), "parse last json")
	check(updates._parse("{\"error\": \"nope\"}", 1) == null, "cli error")
	var root := OS.get_user_data_dir().path_join("cli-resolve-test")
	var parent := root.path_join("parent")
	var install := parent.path_join("Games")
	DirAccess.make_dir_recursive_absolute(install)
	DirAccess.remove_absolute(install.path_join("blazium-cli.exe"))
	DirAccess.remove_absolute(install.path_join("bin").path_join("blazium-cli"))
	var decoy := FileAccess.open(parent.path_join("blazium-cli.exe"), FileAccess.WRITE)
	decoy.store_string("nope")
	decoy.close()
	check(updates.resolve_cli_in(install, "Windows") == "", "parent cli must not be used")
	check(updates.resolve_cli_in(parent, "Linux") == "", "windows name is not a linux cli")
	var real := FileAccess.open(install.path_join("blazium-cli.exe"), FileAccess.WRITE)
	real.store_string("yes")
	real.close()
	check(updates.resolve_cli_in(install, "Windows") == install.path_join("blazium-cli.exe"), "install dir cli")
	var nested := install.path_join("bin")
	DirAccess.make_dir_recursive_absolute(nested)
	var linux := FileAccess.open(nested.path_join("blazium-cli"), FileAccess.WRITE)
	linux.store_string("yes")
	linux.close()
	check(updates.resolve_cli_in(install, "Linux") == nested.path_join("blazium-cli"), "bin cli")


func _uri(router: Node) -> void:
	var uid := "12345678-1234-1234-1234-123456789abc"
	var dev: Dictionary = router.parse("blazium://install/%s?channel=dev" % uid)
	check(bool(dev.get("ok", false)) and str(dev.get("channel", "")) == "dev", "dev channel")
	var custom: Dictionary = router.parse("blazium://install/%s?channel=Custom" % uid)
	check(bool(custom.get("ok", false)) and str(custom.get("channel", "")) == "custom", "custom channel")
	var alpha: Dictionary = router.parse("blazium://install/%s?channel=alpha" % uid)
	check(bool(alpha.get("ok", false)) and str(alpha.get("channel", "")) == "alpha", "alpha channel")
	var beta: Dictionary = router.parse("blazium://install/%s?channel=beta" % uid)
	check(bool(beta.get("ok", false)) and str(beta.get("channel", "")) == "beta", "beta channel")
	var bad: Dictionary = router.parse("blazium://install/%s?channel=nightly" % uid)
	check(not bool(bad.get("ok", false)), "unknown channel")
	var plain: Dictionary = router.parse("blazium://install/%s" % uid)
	check(bool(plain.get("ok", false)) and str(plain.get("channel", "")) == "", "install without channel")
	var library: Dictionary = router.parse("blazium://library")
	check(bool(library.get("ok", false)) and str(library.get("host", "")) == "library", "library route")
	var broken: Dictionary = router.parse("https://example.com")
	check(not bool(broken.get("ok", false)), "non blazium link")


func _channels(installs: Node) -> void:
	var rows: Array = [
		{"file_uid": "beta-file", "os": "windows", "channel": "beta", "downloadable": true, "latest": true, "build_id": "b1"},
		{"file_uid": "stable-file", "os": "windows", "channel": "stable", "downloadable": true, "latest": true, "build_id": "b2"},
		{"file_uid": "dev-file", "os": "linux", "channel": "dev", "downloadable": true, "latest": true, "build_id": "b3"},
	]
	check(installs.resolve_channel("", "") == "stable", "empty channel defaults to stable")
	check(installs.resolve_channel("", "beta") == "beta", "player channel is kept")
	check(installs.resolve_channel("dev", "stable") == "dev", "explicit dev")
	check(installs.resolve_channel("nightly", "") == "", "unknown channel rejected")
	check(installs.pick_from_rows(rows, "stable", "windows") == "stable-file", "stable not beta")
	check(installs.pick_from_rows(rows, "beta", "windows") == "beta-file", "beta when asked")
	check(installs.pick_from_rows(rows, "dev", "windows") == "", "dev file is not windows")
	var with_demo: Array = [
		{"file_uid": "demo-app", "app": "demo", "os": "windows", "channel": "stable", "downloadable": true, "latest": true},
		{"file_uid": "demo-mark", "app": "", "is_demo": true, "os": "windows", "channel": "stable", "downloadable": true, "latest": true},
	]
	check(installs.pick_from_rows(with_demo, "stable", "windows") == "demo-app", "a game with only a demo installs the demo")
	with_demo.append({"file_uid": "full-old", "app": "", "os": "windows", "channel": "stable", "downloadable": true, "latest": false})
	check(installs.pick_from_rows(with_demo, "stable", "windows") == "full-old", "the full game before a newer demo")
	with_demo.append({"file_uid": "full", "app": "", "os": "windows", "channel": "stable", "downloadable": true, "latest": true})
	check(installs.pick_from_rows(with_demo, "stable", "windows") == "full", "the newest full game before the demo")
	check(installs.plan_update({"file_uid": "full", "channel": "stable"}, {"files": with_demo}, "windows").is_empty(), "the demo is no update for the full game")
	check(installs.plan_update({"file_uid": "demo-app", "channel": "stable"}, {"files": with_demo}, "windows").get("file_uid") == "full", "an installed demo gets the full game as its update")
	check(installs.pick_from_rows([{"file_uid": "tool", "app": "hub", "os": "windows", "channel": "stable", "downloadable": true, "latest": true}] + with_demo, "stable", "windows") == "tool", "another app is not a demo")
	var legacy: Dictionary = installs.plan_update({}, {"channel": "", "files": rows}, "windows")
	check(str(legacy.get("file_uid", "")) == "stable-file", "legacy install updates on stable")
	var same: Dictionary = installs.plan_update({"file_uid": "stable-file", "channel": "stable"}, {"files": rows}, "windows")
	check(same.is_empty(), "current file is not an update")
	var beta_offer: Dictionary = installs.plan_update({"file_uid": "old", "channel": "beta", "build_id": "old"}, {"files": rows}, "windows")
	check(str(beta_offer.get("file_uid", "")) == "beta-file" and str(beta_offer.get("channel", "")) == "beta", "beta install stays on beta")
	var alpha_rows: Array = rows.duplicate()
	alpha_rows.append({"file_uid": "alpha-file", "os": "windows", "channel": "alpha", "downloadable": true, "latest": true, "build_id": "b4"})
	var followed: Dictionary = installs.plan_update({"file_uid": "stable-file", "channel": "stable"}, {"channel": "alpha", "files": alpha_rows}, "windows")
	check(str(followed.get("file_uid", "")) == "alpha-file" and str(followed.get("channel", "")) == "alpha", "a follow of alpha offers that channel")
	var alpha_web: Array = [{"file_uid": "alpha-web", "os": "web", "channel": "alpha", "downloadable": true, "latest": true}]
	check(installs.browser_instead(alpha_web, "windows"), "an alpha web build plays in the browser")
	var alpha_desktop: Array = [{"file_uid": "alpha-win", "os": "windows", "channel": "alpha", "downloadable": true, "latest": true}, {"file_uid": "alpha-web", "os": "web", "channel": "alpha", "downloadable": true, "latest": true}]
	check(not installs.browser_instead(alpha_desktop, "windows"), "an alpha desktop file is a download")
	check(str(beta_offer.get("build_id", "")) == "b1", "update carries the build id")
	var web_only: Array = [{"file_uid": "web-file", "os": "web", "channel": "stable", "downloadable": true, "latest": true}]
	check(installs.pick_from_rows(web_only, "stable", "windows") == "", "a web row is never downloaded")
	check(installs.browser_instead(web_only, "windows"), "a web-only game plays in the browser")
	check(not installs.browser_instead(rows, "windows"), "a windows download is not browser-only")
	root.get_node("Session").remember_owner("game-1", "Studio")
	var link: String = installs.browser_url("game-1")
	check(link == "https://studio.blazium.games/game-1#play" and root.get_node("External").allowed(link), "the store can start a browser session by game id")


func _checksums(installs: Node) -> void:
	var game := "checksum-test"
	var dir: String = installs.game_dir(game)
	DirAccess.make_dir_recursive_absolute(dir)
	var dest := dir.path_join("game.bin")
	var body := "payload".to_utf8_buffer()
	var empty: Dictionary = installs._store({
		"game_uid": game,
		"dest": dest,
		"overlay": false,
	}, {"code": 200, "body": body})
	check(not bool(empty.get("ok", false)) and not FileAccess.file_exists(dest), "empty checksum fails closed")
	var bad: Dictionary = installs._store({
		"game_uid": game,
		"dest": dest,
		"overlay": false,
		"checksum": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
	}, {"code": 200, "body": body})
	check(not bool(bad.get("ok", false)) and not FileAccess.file_exists(dest), "checksum mismatch")
	var good: Dictionary = installs._store({
		"game_uid": game,
		"dest": dest,
		"overlay": false,
		"checksum": "sha256:" + _sha(body),
		"file_uid": "f1",
		"build_id": "b1",
		"channel": "stable",
	}, {"code": 200, "body": body})
	check(bool(good.get("ok", false)) and FileAccess.file_exists(dest), "matching checksum installs")
	var rec: Dictionary = installs.read_record(game)
	check(str(rec.get("file_uid", "")) == "f1", "record stores file_uid")
	check(str(rec.get("build_id", "")) == "b1", "record stores build_id")
	check(str(rec.get("channel", "")) == "stable", "record stores channel")
	installs.uninstall(game)


func _commands(single: Node, external: Node) -> void:
	var empty: PackedStringArray = PackedStringArray()
	check(single.command_message(empty) == "SHOW", "no args shows")
	var link: PackedStringArray = PackedStringArray(["--flag", "blazium://library"])
	check(single.command_message(link) == "blazium://library", "uri forwarded")
	var long := "blazium://" + "a".repeat(2048)
	var huge: PackedStringArray = PackedStringArray([long])
	check(single.command_message(huge) == "SHOW", "overlong uri ignored")
	var nonce: PackedByteArray = Crypto.new().generate_random_bytes(32)
	var hello: String = single.greeting("secret", nonce, 50000)
	check(hello.find("secret") < 0, "greeting does not carry the token")
	check(single.verify_greeting("secret", hello, 50000) == nonce, "matching greeting verifies")
	check(single.verify_greeting("other", hello, 50000).is_empty(), "greeting without the token is refused")
	check(single.verify_greeting("secret", hello, 50001).is_empty(), "greeting for another connection is refused")
	check(single.verify_greeting("secret", "", 50000).is_empty(), "silent listener is refused")
	var sealed: String = single.seal("secret", nonce, "blazium://library")
	check(sealed.find("library") < 0 and sealed.find("secret") < 0, "envelope hides the link and token")
	check(single.open_envelope("secret", nonce, sealed) == "blazium://library", "matching envelope opens")
	check(single.open_envelope("secret", nonce, single.seal("secret", nonce, "SHOW")) == "SHOW", "sealed show opens")
	check(single.open_envelope("other", nonce, sealed) == "", "wrong token is ignored")
	var other_nonce: PackedByteArray = Crypto.new().generate_random_bytes(32)
	check(single.open_envelope("secret", other_nonce, sealed) == "", "replayed envelope is ignored")
	check(single.open_envelope("secret", nonce, "secret SHOW") == "", "plaintext command is ignored")
	check(single.open_envelope("secret", nonce, sealed.substr(0, sealed.length() - 2) + "00") == "", "tampered envelope is ignored")
	check(single.seal("secret", nonce, "rm -rf") == "", "only allowed commands are sealed")
	check(external.allowed("https://blazium.games/login"), "service host opens")
	check(external.allowed("blazium://library"), "blazium scheme opens")
	check(not external.allowed("https://evil.example/login"), "other hosts stay closed")
	check(not external.allowed("http://blazium.games/login"), "plain http stays closed")
	check(external.allowed("https://blazium.games/connect/0b3a2c5e-1111-4222-8333-444455556666"), "the sign-in page opens")
	check(external.allowed("https://login.blazium.online/platforms/0b3a2c5e-1111-4222-8333-444455556666"), "the sign-in service's own page opens")
	check(not external.allowed("https://login.blazium.online.evil.example/x"), "a look-alike of the sign-in service stays closed")
	check(not external.allowed("https://cdn.blazium.online/x"), "the rest of blazium.online stays closed")


const SIGN_IN_LINK := "https://blazium.games/connect/0b3a2c5e-1111-4222-8333-444455556666"


## Every moment of a sign-in has words, and a link the person can use when no browser opened.
func _routine_status(session: Node) -> void:
	check(session.is_routine_update_status("All products up to date"), "up to date is routine")
	check(session.is_routine_update_status("Checking for updates…"), "checking is routine")
	check(not session.is_routine_update_status("2 update(s) available"), "an available update is not routine")
	check(not session.is_routine_update_status("The update catalog is missing or invalid right now. Try again later."), "an update problem is not routine")


func _free_games(session: Node) -> void:
	check(session.price_is_free({"price_cents": 0}), "a zero price is free")
	check(session.price_is_free({"data": {"game": {"price_cents": 0, "name": "Retro Snake"}}}), "a zero price inside the listing is free")
	check(not session.price_is_free({"price_cents": 500}), "a price is not free")
	var nested := {"asset": {"name": "Legends SRD Tactics", "username": "nextborngames"}, "builds": []}
	check(session.overview_text(nested, ["name"]) == "Legends SRD Tactics", "the game name is read from under asset")
	check(session.overview_text(nested, ["username", "developer"]) == "nextborngames", "the owner is read from under asset")
	check(session.overview_text({"name": "Flat"}, ["name"]) == "Flat", "a flat overview still works")
	check(session.overview_text({}, ["name"]) == "", "an empty overview has no name")
	check(session.overview_text({"success": false, "error": "x", "name": "no"}, ["name"]) == "", "a failed overview has no name")
	check(not session.price_is_free({}), "an empty answer is never free")
	check(not session.price_is_free({"success": false, "error": "Game not found"}), "a failed lookup is never free")
	check(not session.price_is_free({"name": "No price field"}), "a listing without a price is never free")
	check(not session.price_is_free({"price_cents": null}), "a null price is never free")


func _login_views(session: Node) -> void:
	var idle: Dictionary = session.login_view(0, "", "", "", 0, false, "")
	check(str(idle["button"]) == "Sign in" and idle["link"] == "" and idle["lines"].is_empty() and not bool(idle["cancel"]), "idle shows the Sign in button only")
	var connecting: Dictionary = session.login_view(1, "", "", "", 0, false, "")
	check(str(connecting["lines"][0]).find("Contacting") == 0 and bool(connecting["cancel"]) and str(connecting["button"]) == "", "connecting says so and can be cancelled")
	check(str(session.login_view(2, "", "", "", 0, false, "")["lines"][0]).find("Contacting") == 0, "waiting for the id reads as connecting")
	var opened: Dictionary = session.login_view(3, SIGN_IN_LINK, "ABCD-EFGH", "https://blazium.games/connect", 600, true, "")
	check(opened["link"] == SIGN_IN_LINK, "the link is always on the page")
	check(str(opened["lines"][0]).find("Finish signing in in your browser") == 0, "an opened browser says to finish there")
	check(opened["code"] == "ABCD-EFGH" and str(opened["lines"][1]).find("https://blazium.games/connect") >= 0 and str(opened["lines"][1]).find("ABCD-EFGH") >= 0, "the short code and where to type it are shown")
	check(str(opened["lines"][2]).find("10 minutes") >= 0, "the lifetime is shown in minutes")
	check(str(opened["button"]) == "Get a new link" and bool(opened["cancel"]), "a waiting sign-in can get a new link or be cancelled")
	var blocked: Dictionary = session.login_view(3, SIGN_IN_LINK, "", "", 0, false, "")
	check(blocked["link"] == SIGN_IN_LINK and str(blocked["lines"][0]).find("could not open your browser") >= 0, "when no browser opened the page says so and still shows the link")
	check(blocked["code"] == "" and blocked["lines"].size() == 1, "no code and no lifetime means no extra lines")
	var minute: Dictionary = session.login_view(3, SIGN_IN_LINK, "", "", 30, true, "")
	check(str(minute["lines"][1]).find("1 minutes") >= 0, "a short lifetime rounds up to a minute")
	var no_where: Dictionary = session.login_view(3, SIGN_IN_LINK, "ABCD", "", 0, false, "")
	check(str(no_where["lines"][1]).find("ABCD") >= 0, "a code without an address still names the code")
	var held: Dictionary = session.login_view(3, SIGN_IN_LINK, "ABCD", "", 600, true, "", "Accept the updated terms in your browser to finish signing in.")
	check(held["lines"].has("Accept the updated terms in your browser to finish signing in.") and str(held["button"]) == "Get a new link", "a sign-in held for a website step says which step and stays waiting")
	check(session.login_view(3, SIGN_IN_LINK, "", "", 0, true, "", "   ")["lines"].size() == 1, "a blank notice adds no line")
	var failed: Dictionary = session.login_view(5, SIGN_IN_LINK, "ABCD", "", 600, true, "The sign-in link expired. Try again.")
	check(failed["lines"] == ["The sign-in link expired. Try again."] and str(failed["button"]) == "Try again" and failed["link"] == "", "a failure shows only the reason and Try again")
	check(session.login_view(5, "", "", "", 0, false, "  ")["button"] == "Sign in", "blank error text is not an error")
	# Without the host a sign-in says so at once instead of waiting for a timeout.
	session.start_login()
	check(str(session.login_error).find("not available") >= 0 and session.login_state == 5, "no host means an immediate, readable failure")
	check(str(session.current_login_view()["button"]) == "Try again", "the page offers Try again after that failure")
	# Signed-out status shows no account and no token, whatever was left in memory.
	session.profile = {"username": "someone", "uid": "u1", "display_name": "Someone", "jwt": "must-not-show"}
	var status: Dictionary = session.status()
	check(not bool(status["signed_in"]) and str(status["username"]) == "" and str(status["uid"]) == "", "signed-out status hides the account")
	check(not str(status).contains("must-not-show"), "status never carries a token")
	session.sign_out()
	check(session.profile.is_empty() and session.login_error == "" and session.login_state == 0, "signing out clears the account and the error")
	check(session.login_url == "" and session.login_code == "" and not session.browser_opened, "signing out clears any sign-in link")


func _session(session: Node) -> void:
	var wrapped: Dictionary = session.payload({"success": true, "data": {"name": "a"}})
	check(str(wrapped.get("name", "")) == "a", "payload unwraps data")
	var raw: Dictionary = session.payload({"success": false, "error": "no"})
	check(bool(raw.get("success", true)) == false, "payload keeps failures")
	check(session.ok({"name": "a"}), "ok accepts a body")
	check(not session.ok({}), "ok rejects empty")
	check(not session.ok({"success": false}), "ok rejects failure")
	check(not session.ok({"error": "x"}), "ok rejects error")


func _install_safety(installs: Node, session: Node) -> void:
	var uid := "12345678-1234-1234-1234-123456789abc"
	check(installs.install_dest(uid, "../../evil.exe") == installs._norm_path(installs.game_dir(uid).path_join("evil.exe")), "filename is reduced to a basename")
	check(installs.update_allowed(true, true), "an owned install is offered updates")
	check(not installs.update_allowed(true, false), "an install the live library no longer lists gets no update offer")
	check(installs.update_allowed(false, false), "a cached or failed library does not hide updates")
	check(installs.update_allowed(false, true), "an owned install keeps its offer without a live library")
	check(installs.prompt_state(false, false, true, true, "", "") == "install", "a new owned game offers Install")
	check(installs.prompt_state(false, false, false, true, "", "") == "buy", "a game that is not owned and not free says to buy")
	check(installs.prompt_state(true, false, true, true, "stable", "") == "installed", "an installed game with no update says it is installed")
	check(installs.prompt_state(true, true, true, true, "stable", "stable") == "update", "an installed game with a newer file offers Update")
	check(installs.prompt_state(true, false, true, true, "stable", "beta") == "switch", "a link naming another channel offers the switch")
	check(installs.prompt_state(true, false, true, true, "stable", "stable") == "installed", "the same channel is not a switch")
	check(installs.prompt_state(true, false, false, true, "stable", "") == "revoked", "an install the live library dropped is revoked")
	check(installs.prompt_state(true, false, false, false, "stable", "") == "installed", "a cached library does not revoke an install")
	check(installs.install_dest(uid, "..") == "", "dotdot filename is rejected")
	check(installs.install_dest(uid, "C:/Windows/notepad.exe") == installs._norm_path(installs.game_dir(uid).path_join("notepad.exe")), "drive path stays in the game folder")
	check(not bool(installs.parse_download_url("http://cdn.example/a").get("ok", false)), "plain http download is rejected")
	check(not bool(installs.parse_download_url("httpsfoo/a").get("ok", false)), "https prefix is not a scheme")
	var https: Dictionary = installs.parse_download_url("https://cdn.example/a/b")
	check(bool(https.get("ok", false)) and str(https.get("host", "")) == "cdn.example" and str(https.get("path", "")) == "/a/b", "https download target")
	check(installs.download_stalled(0, 0, 20000, 15000, 100000), "idle download stalls")
	check(not installs.download_stalled(0, 19000, 20000, 15000, 100000), "fresh bytes are not a stall")
	check(installs.download_stalled(0, 1000, 60000, 15000, 50000), "overall download deadline")
	check(not installs.file_in_listing({"files": []}, "nope"), "missing file is not in the listing")
	check(installs.file_in_listing({"files": [{"file_uid": "abc"}]}, "abc"), "listed file belongs to the game")
	installs._procs["running-game"] = OS.get_process_id()
	var running: Dictionary = installs.install_file("running-game", "file")
	check(not bool(running.get("ok", false)) and str(running.get("error", "")).find("running") >= 0, "install while running is refused")
	installs._procs.erase("running-game")
	installs._installing["busy-game"] = true
	var busy: Dictionary = installs.install_file("busy-game", "file")
	check(not bool(busy.get("ok", false)) and str(busy.get("error", "")).find("installing") >= 0, "concurrent install is refused")
	installs._installing.erase("busy-game")

	var game := "short-write"
	var dir: String = installs.game_dir(game)
	DirAccess.make_dir_recursive_absolute(dir)
	var dest := dir.path_join("game.bin")
	var old := FileAccess.open(dest, FileAccess.WRITE)
	old.store_string("old-build")
	old.close()
	var part := dest + ".part"
	var partial := FileAccess.open(part, FileAccess.WRITE)
	partial.store_string("x")
	partial.close()
	check(not installs._commit_part(part, dest, 10), "short write is not committed")
	check(FileAccess.get_file_as_string(dest) == "old-build", "short write keeps the previous build")
	check(not installs.is_installed(game), "short write is not marked installed")
	var body := "payload".to_utf8_buffer()
	var outside: String = str(installs.game_dir(game)).path_join("..").path_join("escaped.exe")
	var escaped: Dictionary = installs._store({
		"game_uid": game,
		"dest": outside,
		"checksum": "sha256:" + _sha(body),
		"file_uid": "f1",
		"channel": "stable",
	}, {"code": 200, "body": body})
	check(not bool(escaped.get("ok", false)) and not installs.is_installed(game), "escaped dest is not installed")
	check(not FileAccess.file_exists(outside), "escaped dest is not written")

	_archive_boundaries(installs, dir)
	var marker_archive := dir.path_join("empty-marker.zip")
	var marker_pack := ZIPPacker.new()
	check(marker_pack.open(marker_archive) == OK, "open empty marker fixture")
	check(marker_pack.start_file("Content/Keep.txt") == OK, "add empty marker")
	check(marker_pack.close_file() == OK, "finish empty marker")
	check(marker_pack.start_file("run.exe") == OK, "add sample entry")
	check(marker_pack.write_file("fixture".to_utf8_buffer()) == OK, "write sample entry")
	check(marker_pack.close_file() == OK and marker_pack.close() == OK, "close marker fixture")
	var marker_target := dir.path_join("with-marker")
	check(installs._extract_zip(marker_archive, marker_target, 7, true, "run.exe"), "empty compressed marker consumes no expanded budget")
	check(FileAccess.file_exists(marker_target.path_join("Content/Keep.txt")), "empty file retained")
	check(FileAccess.get_file_as_bytes(marker_target.path_join("Content/Keep.txt")).is_empty(), "marker remains empty")
	var zip_dir := dir.path_join("overlay")
	DirAccess.make_dir_recursive_absolute(zip_dir)
	var keep := FileAccess.open(zip_dir.path_join("keep.txt"), FileAccess.WRITE)
	keep.store_string("stay")
	keep.close()
	var zip_path := dir.path_join("mod.zip")
	var packer := ZIPPacker.new()
	check(packer.open(zip_path) == OK, "zip opens")
	packer.start_file("readme.txt")
	packer.write_file("hello".to_utf8_buffer())
	packer.close_file()
	packer.close()
	check(not installs._extract_zip(zip_path, zip_dir, 4), "oversize declared entry is refused")
	check(FileAccess.get_file_as_string(zip_dir.path_join("keep.txt")) == "stay", "failed extract leaves the folder")
	check(not FileAccess.file_exists(zip_dir.path_join("readme.txt")), "failed extract does not leave partial files")
	var chunk_limit: int = installs.MAX_UNCOMPRESSED
	var game_limit: int = installs.MAX_GAME_EXPANDED
	check(installs.archive_size_error(chunk_limit, game_limit - chunk_limit, game_limit) == "", "ten separate 512 MiB files fit the game budget")
	check(installs.archive_size_error(chunk_limit + 1, 0, game_limit).contains("512 MiB"), "a single oversized file still fails")
	check(installs.archive_size_error(1, game_limit, game_limit).contains("direct download"), "the aggregate game limit explains how to continue")
	check(installs.archive_size_error(1, chunk_limit, chunk_limit) != "", "mod overlay budget stays unchanged")
	installs._free_override = 4
	check(not installs._extract_zip(zip_path, zip_dir, 8), "insufficient unpack space fails before placement")
	check(installs._archive_error.contains("Free up space"), "the player can act on the free space error")
	installs._free_override = -1
	check(not installs._extract_zip(zip_path, zip_dir, 8, true, ""), "a ZIP with no launch file cannot replace the previous game")
	check(FileAccess.get_file_as_string(zip_dir.path_join("keep.txt")) == "stay", "missing launch file keeps the old game")
	check(not DirAccess.dir_exists_absolute(zip_dir + ".partial"), "rejected files are discarded")
	installs.uninstall(game)

	session.invalidate_library()
	session._scripted = {}
	var now := int(Time.get_unix_time_from_system())
	session.write_library_cache({"library": [{"game_uid": uid, "name": "Offline"}]}, now)
	check(session.owns(uid), "owned game launches from the cached library")
	var offline_dir: String = installs.game_dir(uid)
	DirAccess.make_dir_recursive_absolute(offline_dir)
	var marker := FileAccess.open(installs._marker(uid), FileAccess.WRITE)
	marker.store_string(offline_dir.path_join("missing.exe"))
	marker.close()
	var offline: Dictionary = installs.launch(uid)
	check(str(offline.get("error", "")) == "Installed file is missing", "offline launch is not blocked as unowned")
	session.note_live_library({"library": []})
	check(installs.revoked_game_uids().has(uid), "revoked install stays listed")
	var blocked: Dictionary = installs.launch(uid)
	check(str(blocked.get("error", "")) == "You do not own this game", "revoked install does not launch")
	installs.uninstall(uid)
	check(not installs.is_installed(uid), "revoked install can be uninstalled")
	check(not installs.revoked_game_uids().has(uid), "uninstalled revoke is gone")
	session.note_live_library({"library": [{"game_uid": uid}]})
	DirAccess.make_dir_recursive_absolute(offline_dir)
	var bad_marker := FileAccess.open(installs._marker(uid), FileAccess.WRITE)
	bad_marker.store_string(installs.root_dir().path_join("..").path_join("evil.exe"))
	bad_marker.close()
	var outside_launch: Dictionary = installs.launch(uid)
	check(str(outside_launch.get("error", "")).find("outside") >= 0, "launch refuses a marker outside the game folder")
	installs.uninstall(uid)


func _chat_and_wallet(session: Node) -> void:
	var uid := "12345678-1234-1234-1234-123456789abc"
	var other := "abcdefab-abcd-abcd-abcd-abcdefabcdef"
	var irc: Node = root.get_node("IrcClient")
	check(irc.privmsg_line("#a" + String.chr(13) + "\nJOIN #b", "hi") == "", "crlf target is rejected")
	check(not irc.target_ok("nick name"), "spaces are rejected in targets")
	check(irc.game_join_line("uid" + String.chr(13) + "\nQUIT") == "", "crlf game id is rejected")
	check(irc.game_join_line(uid) == "GAMEJOIN " + uid, "valid game join")
	check(irc.game_channel("d5cb8ee0-9598-49d1-9ce9-2ed98acd1610") == "#gd0080d6342b727a3", "a game channel is #g plus 16 hex digits of the uid hash")
	var real_pages := {"game:d5cb8ee0-9598-49d1-9ce9-2ed98acd1610": {"index": 0}}
	check(irc.bind_joined_channel(real_pages, "#gd0080d6342b727a3") == "game:d5cb8ee0-9598-49d1-9ce9-2ed98acd1610", "the real channel name binds to its game tab")
	var sasl: PackedByteArray = Marshalls.base64_to_raw(irc.sasl_plain("puck", "tok"))
	check(sasl == PackedByteArray([0, 112, 117, 99, 107, 0, 116, 111, 107]), "SASL PLAIN carries a NUL before the name and before the token")
	var spoof: Dictionary = irc.parse_line(":nick!u@h PRIVMSG me :x JOIN #y 904 z")
	check(str(spoof.get("command", "")) == "PRIVMSG", "join text is not the command")
	check(not irc.server_numeric(spoof, "904"), "privmsg is not a numeric")
	check(irc.join_channel_from(":nick!u@h PRIVMSG me :hi JOIN #fake") == "", "join inside text is ignored")
	check(irc.join_channel_from(":nick!u@h JOIN #game-" + uid) == "#game-" + uid, "join command is a whole token")
	var numeric: Dictionary = irc.parse_line(":irc.blazium.online 903 me :ok")
	check(irc.server_numeric(numeric, "903"), "server numeric matches the command")
	irc.connected = false
	irc._cap_sent = true
	irc.nick = "me"
	irc._on_line(":nick!u@h PRIVMSG me : 903 ")
	check(not irc.connected, "chat text does not finish login")
	irc._on_line(":irc.blazium.online 903 me :ok")
	check(irc.connected, "server 903 finishes login")
	irc._active_joins.clear()
	irc._active_joins.append(uid)
	irc.note_disconnect()
	check(not irc.connected and not irc._cap_sent, "disconnect clears registration")
	check(irc._pending_joins.has(uid), "disconnect keeps joins to send again")
	check(irc._retry_msec > 0, "disconnect schedules a reconnect")
	check(irc.backoff_seconds(1) == 1.0 and irc.backoff_seconds(3) == 4.0, "reconnect backs off")
	irc._raw = PackedByteArray()
	check(irc.push_bytes(PackedByteArray([0xC3])).is_empty(), "split utf-8 waits for the rest")
	var lines: PackedStringArray = irc.push_bytes(PackedByteArray([0xA9, 10]))
	check(lines.size() == 1 and lines[0] == "é", "bytes are decoded per line")
	check(irc.play_invite_uid("#other", "PLAY:" + uid, true) == "", "play invite from another channel is ignored")
	check(irc.play_invite_uid("friend", "PLAY:" + uid, false) == "", "play invite from a stranger is ignored")
	check(irc.play_invite_uid("friend", "PLAY:" + uid, true) == uid, "play invite from a friend pm is kept")
	check(irc.play_invite_uid("friend", "PLAY:not-a-uid", true) == "", "play invite uid must be a uuid")
	var pages := {"game:" + uid: {}, "game:" + other: {}}
	check(irc.bind_joined_channel(pages, "#game-" + other) == "game:" + other, "join binds the matching game tab")
	check(str(pages["game:" + other].get("channel", "")) == "#game-" + other, "tab stores the joined channel")
	check(str(pages["game:" + uid].get("channel", "")) == "", "the other tab is left alone")
	check(not irc.can_open_tab(20) and irc.can_open_tab(19), "open tabs are capped")
	irc.connected = false
	irc._cap_sent = false
	irc._sasl_sent = false
	irc._tls = null
	irc._pending_joins.clear()
	irc._active_joins.clear()
	irc._retry_msec = 0
	irc._attempt = 0
	irc.set_process(false)

	var key := str(session.purchase_key("game", "donation", 500))
	check(key == str(session.purchase_key("game", "donation", 500)) and key != "", "confirm reuses one idempotency key")
	check(str(session.purchase_key("game", "donation", 700)) != key, "a different amount gets its own key")
	check(key.find("game") >= 0 and key.find("donation") >= 0 and key.find("500") >= 0, "key is scoped to the quote")
	check(session.card_top_up_cents(60000, 0, 50000) == -1, "top-up over the cap is refused")
	check(session.card_top_up_cents(60000, 20000, 50000) == 40000, "top-up cap is the payment, not the balance")
	check(session.card_top_up_cents(40000, 10000, 50000) == 30000, "top-up covers the shortfall")
	check(session.card_top_up_cents(999, 700, 50000) == 500, "shortfall below the minimum is raised to 500")
	check(not session.can_show_purchase({}), "empty overview is not a buy button")
	check(session.can_show_purchase({"name": "A", "price_cents": 100}), "a quote body can be purchased")
	check(session.purchase_confirm_text(1234, "pay") == "Total $12.34. pay", "confirm shows the quoted cents")
	var scope := str(session.purchase_scope("game", "donation", 500))
	check(session.begin_purchase(scope), "purchase can start")
	check(not session.begin_purchase(scope), "a second confirm waits")
	session.end_purchase(scope)
	session.clear_purchase_key("game", "donation", 500)
	check(str(session.purchase_key("game", "donation", 500)) != key, "a settled purchase does not reuse its key")

	session._host_log = []
	session._scripted = {
		"get_library": {"success": true, "data": {"library": []}},
		"get_game_overview": {"success": true, "data": {"name": "N", "username": "dev", "price_cents": 100}},
		"get_game_changelog": {"success": true, "data": {"changelogs": []}},
	}
	session.invalidate_library()
	var snap: Dictionary = session.listing(uid)
	var libraries := 0
	var shelves := 0
	var overviews := 0
	for call in session._host_log:
		if str(call) == "get_library":
			libraries += 1
		elif str(call) == "get_shelf":
			shelves += 1
		elif str(call) == "get_game_overview":
			overviews += 1
	check(libraries == 1 and shelves == 0 and overviews == 1, "listing does not fan out across shelves")
	check(str(snap.get("overview", {}).get("name", "")) == "N", "listing returns the overview")
	session._scripted = {}
	session._host_log = []
	session.invalidate_library()


func _sweep(installs: Node, session: Node, updates: Node, router: Node) -> void:
	var uid := "12345678-1234-1234-1234-123456789abc"
	check(session.card_fee_cents(1000, 290, 30) == 61, "card fee grosses up 2.9 percent plus 30 cents")
	var charge: String = session.card_checkout_text(1000)
	check(charge.find(session.format_cents(1061)) >= 0 and charge.find("processing fee") >= 0, "card confirm shows the fee and the full charge")
	check(session.top_up_min_cents() == 500 and session.top_up_max_cents() == 50000, "add funds stays inside 500 to 50000 cents")
	session.apply_payment_options({"min_cents": 500, "max_cents": 50000, "fee_bps": 290, "fee_fixed_cents": 30})
	check(session.top_up_poll_action(41, false) == "wait", "a slow card payment keeps waiting")
	check(session.top_up_poll_action(41, true) == "done", "a settled payment can stop")
	var summary: PackedStringArray = session.wallet_summary({"balance_cents": 1234, "credit_cents": 200})
	check(str(summary[0]).find("$10.34") >= 0 and str(summary[1]).find("$2.00") >= 0, "wallet shows dollars, available, and credit")
	check(str(summary[2]).find("Refunds go to your account balance") >= 0, "wallet names the refund rule")
	check(session.error_text({"error": {"message": "nope"}}) == "nope", "dictionary errors show their message")
	check(session.session_expired({"error": {"code": 4018, "message": "This login is too old to refresh; sign in again"}}), "an expired refresh is recognized")
	check(session.login_failure_text(0, "denied") == "denied", "a failed sign-in keeps the host error")
	for waiting_state in [0, 1, 2, 3]:
		check(session.login_failure_text(waiting_state, "") == "", "state %d with no error is not a failed sign-in" % waiting_state)
	check(session.login_in_progress(1) and session.login_in_progress(2) and session.login_in_progress(3), "connecting and waiting for the browser are in progress")
	check(not session.login_in_progress(0) and not session.login_in_progress(4) and not session.login_in_progress(5), "idle, signed in and failed are not in progress")
	check(session.login_failure_text(5, "") == "Sign-in did not finish. Try again.", "a failed sign-in with no text still says so")
	check(session.login_failure_text(5, "Blazium host is not available") == "Sign-in did not finish. Try again.", "a missing host reads as an unfinished sign-in")
	check(session.login_failure_text(5, "Connection timeout") == "Connection timeout", "a timeout keeps its text")
	check(session.login_failure_text(4, "") == "", "a signed-in state has no failure text")
	check(session.login_heading().find("Sign in") >= 0, "sign-in has a heading")
	_login_views(session)
	_free_games(session)
	_routine_status(session)
	check(not session.session_expired({"error": {"message": "disk full"}}), "other errors are not an expired login")
	var notes: PackedStringArray = updates.product_check_notes([
		{"product": "launcher", "update_available": true, "error": "catalog unreachable"},
	])
	check(notes.size() == 1 and str(notes[0]).find("All products up to date") < 0 and str(notes[0]).find("catalog unreachable") >= 0, "a check error is not reported as up to date")
	check(updates.check_status_summary([{"product": "cli", "update_available": true, "error": "offline"}], []) != "All products up to date", "empty queue with an error is not up to date")
	var escaped: Variant = updates._parse("log\n{\"error\": \"say \\\"hi\\\"\"}", 0)
	check(typeof(escaped) == TYPE_DICTIONARY and str(escaped.get("error", "")).find("hi") >= 0, "json with an escaped quote still parses")
	check(updates.friendly_update_error("failed to parse JSON: {").find("could not be read") >= 0, "update parse errors are readable")
	# Each cause gets its own words. "not found" from the tool is the catalog, never a missing tool.
	var missing_text: String = updates.friendly_update_error(updates.CLI_MISSING + "C:/Games")
	check(missing_text.find("was not found in C:/Games") >= 0 and missing_text.find("Repair") >= 0, "a missing update tool names the folder and the way out")
	check(updates.update_error_kind("hub manifest not found") == "catalog", "a catalog that is not found is a catalog problem")
	check(updates.friendly_update_error("hub manifest not found").find("not installed") < 0, "a catalog problem does not blame the install")
	check(updates.update_error_kind("empty manifest at https://cdn.blazium.online/launcher/launcher.json") == "catalog", "an empty catalog is a catalog problem")
	check(updates.update_error_kind("HTTP 404 for https://cdn.blazium.online/launcher/launcher.json") == "catalog", "a 404 is a catalog problem")
	check(updates.update_error_kind("Get \"https://cdn.blazium.online/x\": dial tcp: lookup cdn.blazium.online: no such host") == "network", "no host is a network problem")
	check(updates.update_error_kind("Get \"https://x\": context deadline exceeded") == "network", "a timeout is a network problem")
	check(updates.friendly_update_error("dial tcp 1.2.3.4:443: connectex: refused").find("Could not reach") == 0, "a network problem says the service could not be reached")
	check(updates.update_error_kind("unknown flag: --install-root") == "tool_old", "an unknown flag means an old tool")
	check(updates.friendly_update_error("unknown flag: --install-root").find("too old") >= 0, "an old tool is named")
	check(updates.update_error_kind("") == "unknown" and updates.friendly_update_error("Update check skipped").find("No update information") == 0, "nothing at all is said plainly")
	check(updates.friendly_update_error("CLI exit 2").find("failed") >= 0, "a failed run is said plainly")
	check(updates.friendly_update_error("something new").find("something new") >= 0, "an unknown reason is shown rather than hidden")
	var cand: PackedStringArray = updates.cli_candidates("C:/Program Files/Blazium/Games", "Windows")
	check(cand.size() == 3 and cand[0].ends_with("Games/blazium-cli.exe") and cand[2] == "C:/Program Files/Blazium/blazium-cli.exe", "the shared Blazium folder is the last place for the update tool, got %s" % [cand])
	check(updates.cli_candidates("D:/dev/engine/bin", "Windows").size() == 2, "an unrelated parent folder is never searched")
	check(updates.cli_candidates("/opt/blazium/games", "Linux").size() == 2, "Linux looks only in the install folder")
	check(updates.packaged_update_block("/opt/blazium/games", "Linux") == updates.GET_PACKAGE, "a Linux package install names the .deb and where to get it")
	check(updates.packaged_update_block("C:/Program Files/Blazium/Games", "Windows") == "", "Windows updates itself")
	check(root.get_node("External").allowed(updates.APP_PAGE), "the download page may be opened")
	check(updates.prompt_body("launcher", "0.2.0", "0.1.0") == "BlaziumLauncher 0.2.0 is available (current 0.1.0). Update now?", "the question elsewhere stays")
	if OS.get_name() == "Linux":
		_package_question()
	check(updates.update_quit_block(true, false).find("running") >= 0, "a running game delays the update quit")
	check(updates.update_quit_block(false, false) == "", "an idle launcher can quit for an update")
	check(installs.http_failure_text(0).contains("firewall"), "a lost connection is not download failed 0")
	check(installs.http_failure_text(401) == "Sign in again", "http 401 says to sign in")
	check(installs.http_failure_text(403).contains("fresh link") and not installs.http_failure_text(403).contains("no longer own"), "a forbidden link does not establish loss of ownership")
	check(installs.http_failure_text(407).contains("proxy"), "proxy authentication has a next step")
	check(installs.http_failure_text(429).contains("Wait"), "rate limits explain when to retry")
	check(installs.http_failure_text(504).contains("timed out"), "gateway timeout has connection guidance")
	check(installs.http_failure_text(503).contains("unavailable"), "service outage has wait guidance")
	for code in [401, 403, 404, 407, 429, 451]:
		check(not installs.retry_after({"code": code}, 0), "no immediate retry on denied download %s" % code)
	check(installs.retry_after({"code": 0}, 1) and not installs.retry_after({"code": 0}, 2), "connection retry stays bounded")
	check(installs.http_failure_text(404).find("removed") >= 0, "http 404 names the missing build")
	check(installs.retry_wait_ms(0) == 200 and installs.retry_wait_ms(1) == 400 and installs.retry_wait_ms(8) == 2000, "retry delay doubles with a cap")
	check(not installs.retry_after({"cancelled": true, "code": 0}, 0), "cancel stops retries")
	check(installs.retry_after({"code": 500}, 0), "a failed download can retry")
	check(not installs.retry_after({"code": 200}, 0), "a finished download does not retry")
	check(installs.space_error_for(10, 50, "C:/Games").find("Not enough free space") >= 0, "a short disk is named")
	check(installs.space_error_for(-1, 50, "C:/Games") == "", "unknown free space does not block")
	check(installs.launch_failure_text("C:/Games/Sky.exe").find("Sky.exe") >= 0, "a failed launch names the file")
	var boot := "Course517.exe"
	var binary := "Course517/Binaries/Win64/Course517.exe"
	var packaged := PackedStringArray([binary, boot])
	check(installs.choose_launch_name(packaged, boot, "windows") == boot, "the exact root entry beats an earlier nested Unreal binary")
	packaged.reverse()
	check(installs.choose_launch_name(packaged, binary, "windows") == binary, "an explicit nested path beats an earlier root executable")
	check(installs.choose_launch_name(packaged, "Course517\\Binaries\\Win64\\Course517.exe", "windows") == binary, "entry paths accept Windows separators")
	check(installs.choose_launch_name(PackedStringArray(["dist/Game.exe"]), "Game.exe", "windows") == "dist/Game.exe", "a unique filename still works in a wrapper folder")
	var ambiguous := PackedStringArray(["a/game.x86_64", "b/game.x86_64"])
	check(installs.choose_launch_name(ambiguous, "game.x86_64", "linux") == "", "a missing exact entry cannot pick between two filename matches")
	check(installs.choose_launch_name(ambiguous, "b/game.x86_64", "linux") == "b/game.x86_64", "Linux also honours an exact nested path")
	check(installs.choose_launch_name(packaged, "", "windows") == boot, "an empty hint keeps the single root candidate")
	check(installs.choose_launch_name(packaged, "Missing.exe", "windows") == boot, "a stale filename leaves the single root candidate usable")
	check(installs.choose_launch_name(packaged, "old/Course517.exe", "windows") == "", "an obsolete path cannot pick an arbitrary duplicate")
	check(installs.choose_launch_name(PackedStringArray(["a/Game.exe", "b/Game.exe", "c/Game.exe"]), "c/Game.exe", "windows") == "c/Game.exe", "an exact path can follow several filename matches")
	check(installs.choose_launch_name(PackedStringArray(["readme.txt", "game.exe"]), "", "windows") == "game.exe", "a windows zip launches the exe")
	check(installs.choose_launch_name(PackedStringArray(["game.x86_64", "readme.txt"]), "", "linux") == "game.x86_64", "a linux zip launches the x86_64 binary")
	check(installs.should_mark_executable("linux", "game.x86_64") and not installs.should_mark_executable("windows", "game.exe"), "only the linux binary is marked executable")
	check(installs.uninstall_prompt("Sky", true).find("will be closed") >= 0, "uninstall names a running game")
	check(installs.channel_missing_text("dev", [{"channel": "stable", "os": "windows", "downloadable": true}], "windows").find("stable") >= 0, "a missing channel lists the ones that exist")
	check(router.route_plan({"host": "install", "uid": uid, "channel": "dev"}) == "install_prompt", "an install link asks before downloading")
	var remote: Node = root.get_node("LauncherRemote")
	check(remote.should_register_user_scheme("Linux", 1000), "the desktop user registers the scheme")
	check(not remote.should_register_user_scheme("Linux", 0), "root does not register the scheme")
	check(not remote.should_register_user_scheme("Windows", 1), "windows does not call xdg-mime")
	check(remote.advertised_port(39220, 39221) == 39221, "the remote file names the port that is really listening")
	check(remote.advertised_port(39220, 0) == 39220, "a server that is not up keeps the configured port")
	check(remote.advertised_port(39220, 70000) == 39220, "an impossible port is ignored")
	var confirm: Node = root.get_node("Confirm")
	var first: Dictionary = confirm.ask("one", "First", "keep me", func () -> void:
		pass)
	var second: Dictionary = confirm.ask("two", "Second", "replace me", func () -> void:
		pass)
	check(bool(first.get("needs_confirm", false)) and str(second.get("error", "")).find("pending") >= 0, "a second confirm does not replace the first")
	check(str(confirm.pending_body()) == "keep me", "the first confirm stays on screen")
	confirm._cancel()
	var irc: Node = root.get_node("IrcClient")
	irc.connected = false
	irc._tls = null
	irc.login_refused = false
	var echoed := {"n": 0}
	if not irc.line.is_connected(_count_echo.bind(echoed)):
		irc.line.connect(_count_echo.bind(echoed))
	check(irc.send_privmsg("friend", "hello"), "a message while offline is kept for later")
	check(irc.outbox_size() == 1, "the kept message waits in the outbox")
	check(int(echoed["n"]) == 0, "a kept message is not echoed as sent")
	irc._outbox.clear()
	irc.login_refused = true
	check(not irc.send_privmsg("friend", "hello"), "a message is refused when chat login was refused")
	irc.login_refused = false
	irc._on_line(":irc.blazium.online 904 me :You are banned")
	check(irc.login_refused and irc._tls == null and irc._retry_msec == 0, "sasl 904 closes chat and does not retry")
	irc.note_disconnect()
	check(irc._retry_msec == 0, "a refused login does not reconnect")
	irc.login_refused = false
	irc._attempt = 0
	check(irc.play_invite_line("ada", "Sky") == "ada invited you to play Sky", "an invite names the game")
	check(irc.play_invite_label("").find("-") < 0, "a missing title is not a raw uid")
	var friends_body := {"friends": [{"username": "ada", "presence": {"game": {"name": "Sky"}}}]}
	var playing: Array = session.playing_from(friends_body)
	check(playing.size() == 1 and str(playing[0].get("game_name", "")) == "Sky", "playing comes from the friends payload")
	session._host_log = []
	session._friends_loaded = false
	session._scripted = {"list_friends": {"success": true, "data": {"friends": [{"username": "ada"}]}}}
	check(session.is_friend("ada") and session.is_friend("ada"), "a friend is remembered")
	var friend_calls := 0
	for call in session._host_log:
		if str(call) == "list_friends":
			friend_calls += 1
	check(friend_calls == 1, "friend checks do not fetch on every line")
	check(session.friend_action_status({"success": false, "error": {"message": "no"}}, false).find("no") >= 0, "decline errors are shown")
	# New releases also lists games that only play in the browser, each game once.
	var released: Dictionary = session.join_releases({"os": "windows", "games": [{"uid": "native"}, {"uid": "both"}]}, {"games": [{"uid": "both"}, {"uid": "web"}]})
	check(str((released["games"] as Array).map(func (g): return g["uid"])) == str(["native", "both", "web"]), "new releases joins native and browser games once")
	check((session.join_releases({"games": []}, {"games": [{"uid": "web"}]})["games"] as Array).size() == 1, "new releases is not empty when every new game plays in the browser")
	check((session.join_releases({"games": [{"uid": "native"}]}, {})["games"] as Array).size() == 1, "new releases keeps native games when the browser list fails")
	session._host_log = []
	session._scripted = {"get_shelf": {"success": true, "data": {"games": [{"uid": "a"}]}}}
	check((session.shelf("new")["games"] as Array).size() == 1 and session._host_log.count("get_shelf") == 2, "new releases asks for this system and the browser")
	session.shelf("community")
	check(session._host_log.count("get_shelf") == 3, "other shelves ask once")
	session._scripted = {}
	session._host_log = []
	# Home never opens on an empty hero while some shelf has games.
	var main_script := load("res://scripts/main.gd")
	var shelf_rows := [["New", [{"uid": "a"}, {"uid": "b"}]], ["Community", [{"uid": "c"}]]]
	var with_featured: Dictionary = main_script.hero_split([{"uid": "f1"}, {"uid": "f2"}], shelf_rows)
	check(str(with_featured["hero"].get("uid")) == "f1" and with_featured["featured"].size() == 1, "the first featured game is the hero")
	check((with_featured["shelves"][0][1] as Array).size() == 2, "shelves are untouched when something is featured")
	var no_featured: Dictionary = main_script.hero_split([], shelf_rows)
	check(str(no_featured["hero"].get("uid")) == "a", "with nothing featured the first shelf game is the hero")
	check((no_featured["shelves"][0][1] as Array).size() == 1 and no_featured["featured"].is_empty(), "the hero is not shown twice")
	var nothing: Dictionary = main_script.hero_split([], [["New", []], ["Community", []]])
	check((nothing["hero"] as Dictionary).is_empty(), "no games anywhere gives no hero")
	# A game whose owner is not known is asked for with "-", never an empty owner that the router redirects.
	session._owners = {"known": "ada"}
	check(session.owner_segment("known") == "ada", "a known owner is used in the listing address")
	session._owners["unknown-owner-game"] = ""
	session._scripted = {"get_library": {"success": true, "data": {"library": []}}}
	session.invalidate_library()
	check(session.owner_segment("not-seen-anywhere") == "-", "an unknown owner becomes the any-owner segment")
	session._owners = {}
	# Removing a friend, or taking back a request, asks the host once and forgets the cached list.
	session._host_log = []
	session._friends_loaded = true
	session._scripted = {"remove_friend": {"success": true, "data": {"removed": true, "username": "ada"}}}
	var removed: Dictionary = session.remove_friend("  ada ")
	check(session.ok(removed) and not session._friends_loaded, "a removal succeeds and the friends list is fetched again")
	check(session._host_log == ["remove_friend"], "a removal is one host call")
	check(session.friend_removal_status(removed, "ada", false) == "ada is no longer your friend", "a removed friend is named")
	check(session.friend_removal_status(removed, "ada", true) == "Request to ada taken back", "a request taken back is named")
	session._scripted = {"remove_friend": {"success": false, "error": {"message": "You're not friends and there's no request"}}}
	check(session.friend_removal_status(session.remove_friend("bob"), "bob", false).find("not friends") >= 0, "a refused removal shows the service's words")
	session._scripted = {"get_library": {"success": true, "data": {"library": [{"game_uid": uid, "name": "Sky"}]}}}
	session.invalidate_library()
	var friends: Node = root.get_node("Shell")._friends
	friends._invite("ada")
	friends._invite("ada")
	check(friends.picker_count() == 1, "invite pickers do not pile up")
	friends._clear_invite_picker()
	session._scripted = {}
	session._friends_loaded = false
	session.invalidate_library()

	var shared: String = installs.game_dir("shared-mod-parent").path_join("mods")
	DirAccess.make_dir_recursive_absolute(shared)
	var keep := FileAccess.open(shared.path_join("already.txt"), FileAccess.WRITE)
	keep.store_string("stay")
	keep.close()
	var zip_path: String = installs.game_dir("shared-mod-parent").path_join("mod.zip")
	var packer := ZIPPacker.new()
	check(packer.open(zip_path) == OK, "mod zip opens")
	packer.start_file("added.txt")
	packer.write_file("new".to_utf8_buffer())
	packer.close_file()
	packer.close()
	check(installs._extract_zip(zip_path, shared, 512 * 1024 * 1024, false), "mod extract merges")
	check(FileAccess.file_exists(shared.path_join("already.txt")), "a mod install keeps files already in the folder")
	check(FileAccess.file_exists(shared.path_join("added.txt")), "a mod install adds its own files")

	var game := "zip-launch"
	var dir: String = installs.game_dir(game)
	DirAccess.make_dir_recursive_absolute(dir)
	var game_zip := dir.path_join("build.zip")
	var game_pack := ZIPPacker.new()
	check(game_pack.open(game_zip) == OK, "game zip opens")
	game_pack.start_file("game.exe")
	game_pack.write_file("MZ".to_utf8_buffer())
	game_pack.close_file()
	game_pack.close()
	var zipped := FileAccess.get_file_as_bytes(game_zip)
	DirAccess.remove_absolute(game_zip)
	installs._os_override = "linux"
	installs._exec_marked = PackedStringArray()
	var stored: Dictionary = installs._store({
		"game_uid": game,
		"dest": dir.path_join("build.zip"),
		"overlay": false,
		"checksum": "sha256:" + _sha(zipped),
		"file_uid": "zip1",
		"build_id": "bzip",
		"channel": "stable",
		"entry": "game.exe",
	}, {"code": 200, "body": zipped})
	check(bool(stored.get("ok", false)), "a base-game zip installs")
	var marker := FileAccess.get_file_as_string(installs._marker(game)).strip_edges()
	check(marker.ends_with("game.exe") and not marker.ends_with(".zip"), "the launch target is the extracted binary")
	check(installs._exec_marked.size() > 0, "the linux binary is marked executable")
	installs._os_override = ""
	installs.uninstall(game)

	installs._installing["busy-uninstall"] = true
	DirAccess.make_dir_recursive_absolute(installs.game_dir("busy-uninstall"))
	var blocked: Dictionary = installs.uninstall("busy-uninstall")
	check(not bool(blocked.get("ok", false)) and str(blocked.get("error", "")).find("Wait") >= 0, "uninstall waits for the install")
	installs._installing.erase("busy-uninstall")
	installs._procs["running-uninstall"] = OS.get_process_id()
	var running_remove: Dictionary = installs.uninstall("running-uninstall", false)
	check(bool(running_remove.get("running", false)), "uninstall does not close a running game by itself")
	installs._procs.erase("running-uninstall")
	installs._procs["parent-running"] = OS.get_process_id()
	check(installs.overlay_block_reason("parent-running").find("parent") >= 0, "a mod waits while its game is running")
	installs._procs.erase("parent-running")
	installs.uninstall("shared-mod-parent")


func _count_echo(channel: String, nick: String, text: String, at: int, echoed: Dictionary) -> void:
	echoed["n"] = int(echoed.get("n", 0)) + 1


func _sha(body: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(body)
	return ctx.finish().hex_encode()


# Exercise the same size guard with real, small archives instead of allocating 512 MiB.
func _archive_boundaries(installs: Node, dir: String) -> void:
	var limit := 512
	for sizes in [[511], [512], [513], [256, 255], [256, 256], [256, 257]]:
		var total := 0
		var name := "boundary-" + str(sizes.size()) + "-" + str(sizes[-1])
		var folder := dir.path_join(name)
		var target := folder.path_join("current")
		check(DirAccess.make_dir_recursive_absolute(target) == OK, name + " target")
		var keep := FileAccess.open(target.path_join("old.txt"), FileAccess.WRITE)
		check(keep != null, name + " previous install")
		if keep == null:
			continue
		keep.store_string("previous copy")
		keep.close()
		var archive := folder.path_join("payload.zip")
		var zip := ZIPPacker.new()
		check(zip.open(archive) == OK, name + " ZIP opens")
		for n in sizes.size():
			var size := int(sizes[n])
			total += size
			check(zip.start_file("content-" + str(n) + ".txt") == OK, name + " member opens")
			check(zip.write_file("x".repeat(size).to_utf8_buffer()) == OK, name + " member writes")
			check(zip.close_file() == OK, name + " member closes")
		check(zip.close() == OK, name + " ZIP closes")
		var result: bool = installs._extract_zip(archive, target, limit)
		check(result == (total <= limit), name + " honors the combined size including exact fit")
		check(not DirAccess.dir_exists_absolute(target + ".partial"), name + " no partial folder")
		if total > limit:
			check(FileAccess.get_file_as_string(target.path_join("old.txt")) == "previous copy", name + " preserves prior copy")
			check(not FileAccess.file_exists(target.path_join("content-0.txt")), name + " no partial install")
		else:
			for n in sizes.size():
				var member := target.path_join("content-" + str(n) + ".txt")
				check(FileAccess.get_file_as_string(member) == "x".repeat(int(sizes[n])), name + " exact extracted bytes")

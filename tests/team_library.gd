extends SceneTree
## A live project role permits testing. It is not a license or a lasting offline grant.

const GAME := "aaaaaaaa-2222-4333-8444-555555555555"
const PAID := "bbbbbbbb-2222-4333-8444-555555555555"
var failed := false
var checks := 0


class TeamHost:
	extends RefCounted
	var rows: Array = []
	var online := true
	var calls := 0
	var changes: Array = []
	var reject := false
	var promoted: Dictionary = {}
	var listing: Dictionary = {}

	func set_game_channel(uid: String, channel: String) -> Dictionary:
		changes.append([uid, channel])
		if reject:
			return {"success": false, "error": "Channel not available"}
		listing.channel = channel
		if channel == "beta" and not promoted.is_empty():
			listing.files = [promoted]
		return {"success": true, "data": {"game_uid": uid, "channel": channel}}

	func is_authenticated() -> bool:
		return true

	func get_library_with_managed() -> Dictionary:
		calls += 1
		if not online:
			return {"success": false, "error": "offline"}
		return {"success": true, "data": {"library": rows, "truncated": false}}


func _init() -> void:
	call_deferred("_run")


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failed = true
		push_error(message)


func _button(page: Control, title: String) -> Button:
	for button: Button in page._body.find_children("*", "Button", true, false):
		if button.text == title:
			return button
	return null


func _channels(session: Node, host: TeamHost, listing: Dictionary, build: Dictionary) -> void:
	var original_rows := host.rows
	host.rows = original_rows.duplicate(true)
	host.rows[0].can_manage = false
	var page: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(page)
	await process_frame
	var original: Array = listing.files
	var alpha := build.duplicate()
	alpha.channel = "alpha"
	var hidden := build.duplicate()
	hidden.hidden = true
	listing.files = [alpha, hidden]
	host.listing = listing
	page._show("library", {})
	var choose := _button(page, "Choose build")
	check(choose != null and host.changes.is_empty(), "the team library offers a choice without changing channels")
	if choose != null:
		choose.pressed.emit()
	var follow := _button(page, "Follow Alpha")
	check(follow != null and _button(page, "Follow Beta") != null, "a promotion can be chosen before its files appear")
	check(_button(page, "Install Alpha") != null and _button(page, "Install Dev") == null, "only the visible alpha is installable")
	check(not session.follow_team_channel(GAME, "dev").is_empty() and host.changes.is_empty(), "private build names cannot be followed")
	if follow != null:
		follow.pressed.emit()
		check(host.changes == [[GAME, "alpha"]] and _button(page, "Follow Stable") != null, "one click follows alpha and displays fresh options")
		check(_button(page, "Follow Alpha") == null, "the selected channel cannot be selected twice")
		var second := _button(page, "Follow Beta")
		if second != null:
			host.reject = true
			second.pressed.emit()
			check(host.changes.size() == 2 and listing.channel == "alpha" and _button(page, "Follow Beta") != null, "rejection preserves the previous channel")
			host.reject = false
		var install := _button(page, "Install Alpha")
		if install != null:
			install.pressed.emit()
			var shell := root.get_node("Shell")
			check(shell.pending_page == "install_prompt" and shell.pending_extra.channel == "alpha", "the named channel reaches confirmation")
		var promoted_web := alpha.duplicate()
		promoted_web.merge({"os": "web", "channel": "beta"}, true)
		host.promoted = promoted_web
		page._show("play", {"uid": GAME})
		var beta := _button(page, "Follow Beta")
		check(beta != null, "offer the channel even before the promoted file is visible")
		if beta != null:
			beta.pressed.emit()
			check(_button(page, "Play in your browser") != null and _button(page, "Install Alpha") == null, "refresh the inventory for a promoted web build")
			check(host.changes.size() == 3 and host.changes.back() == [GAME, "beta"], "only the explicit choice changes the follow")
		host.promoted = {}
	host.changes.clear()
	listing.manager = false
	check(not session.follow_team_channel(GAME, "stable").is_empty() and host.changes.is_empty(), "lost management rights prevent a follow")
	listing.manager = true
	listing.files = original
	listing.channel = "stable"
	host.rows = original_rows
	page.queue_free()
	await process_frame


func _run() -> void:
	var session: Node = root.get_node("Session")
	var installs: Node = root.get_node("Installs")
	var host := TeamHost.new()
	var cache := OS.get_user_data_dir().path_join("team-library-test.json")
	session.use_library_cache_for_tests(cache)
	session.use_host_for_tests(host)
	var manager := {"game_uid": GAME, "name": "Test build", "source": "developer",
			"developer": "OurStudio", "vanity_name": "build one",
			"owned": false, "license_uid": "", "can_manage": true}
	var paid := {"game_uid": PAID, "name": "Bought", "source": "purchase",
			"owned": true, "license_uid": "license", "can_manage": true}
	host.rows = [paid, manager]
	var build := {"file_uid": "current", "channel": "dev", "latest": true, "os": installs.os_name(), "downloadable": true}
	var rolled_back := build.duplicate()
	rolled_back.merge({"hidden": true, "file_uid": "old", "channel": "stable"}, true)
	var hidden_web := rolled_back.duplicate()
	hidden_web.os = "web"
	var listing := {"name": "Test build", "channel": "stable", "manager": true, "files": [rolled_back, hidden_web, build]}
	session._scripted = {
		"get_game_overview": {"success": false, "error": "no public page"},
		"get_game_changelog": {},
		"list_game_files": listing,
		"get_download": {"game_uid": GAME, "url": "https://example.invalid/current.zip", "filename": "current.zip"}
	}
	session.invalidate_library()
	check(session.play_options(GAME).play and host.calls == 1, "managed access does not need a store listing")
	check(not session.owns(GAME) and session.owns(PAID), "only the purchased game counts as a purchase")
	check(session.team_access(GAME) and not session.team_access(PAID), "team-only and paid access are distinct")
	check(session.owned_games() == [paid], "team-only builds stay out of friend invitation pickers")
	check(installs.browser_url(GAME) == "https://ourstudio.blazium.games/build%20one#play", "a team game opens the encoded store page")
	check(installs.browser_url(PAID) == "https://blazium.games/library", "a missing owner falls back to the library")
	var snapshot: Dictionary = session.listing(GAME)
	check(snapshot.team_access and not snapshot.owned and not snapshot.may_write, "team access alone does not qualify for a review")
	check(installs.pick_listed_file(listing, "") == "current", "a visible manager build can be installed")
	check(installs.pick_listed_file(listing, "stable") == "", "rolled back builds cannot be selected")
	check(not installs.browser_instead([hidden_web], installs.os_name()), "hidden web build is not offered")
	check(not installs.file_in_listing(listing, "old"), "a hidden file cannot be selected by identifier")
	check(installs.available_channels([rolled_back], installs.os_name()).is_empty(), "hidden channel is not advertised")
	check(installs.plan_update({"file_uid": "prior", "channel": "stable"}, listing, installs.os_name()).is_empty(), "no update to a hidden file")
	var plan: Dictionary = installs._prepare(GAME, "current", "dev")
	check(plan.ok and plan.channel == "dev" and plan.game_uid == GAME, "test build passes the normal download checks")
	check(installs.launch(GAME).get("error") == "Not installed", "Play reaches the installed-file check")
	await _channels(session, host, listing, build)
	var data := FileAccess.get_file_as_string(cache)
	check(data.contains(PAID) and not data.contains(GAME) and not data.contains("Test build") and not data.contains("can_manage"), "offline storage excludes team projects and roles")
	check(manager.can_manage and paid.can_manage, "preparing offline rows leaves live rows intact")
	host.online = false
	check(not session.follow_team_channel(GAME, "alpha").is_empty() and host.changes.is_empty(), "an offline library cannot change a channel")
	check(not session.may_play(GAME, true), "going offline cannot use an earlier team role")
	check(session.may_play(PAID) and not session.library_is_live(), "licensed access survives offline")
	host.online = true
	session.invalidate_library()
	check(session.play_options(GAME).play, "live membership restores access")
	host.rows = [paid]
	listing.manager = false
	listing.files = []
	check(not installs.launch(GAME).ok and not session.team_access(GAME), "a removed role is checked again before starting")
	check(not installs._prepare(GAME, "current", "dev").ok, "removed role cannot install")
	check(session.owns(PAID), "unrelated purchase is unaffected")
	host.rows = [manager.duplicate()]
	host.rows[0].can_manage = false
	check(not session.play_options(GAME).play, "a source string without active membership cannot unlock a build")
	var prior := paid.duplicate()
	prior.merge({"project_role": "developer", "team_access": true, "trial": true, "trial_expires_at": "later"})
	var cached: Dictionary = session._offline_library({"library": [prior]}).library[0]
	check(cached.owned and cached.license_uid == "license", "paid row keeps its license")
	check(not cached.has("project_role") and not cached.has("team_access") and not cached.has("trial") and not cached.has("trial_expires_at"), "offline copy has no temporary grants")
	check(prior.has("project_role"), "live row is untouched")
	var developer := manager.duplicate()
	developer.merge({"can_manage": false, "project_role": "developer", "has_browser_build": true, "vanity_name": ""}, true)
	var hidden_page: Dictionary = session._scripted.get_game_overview
	var public_asset := {"uid": GAME, "visibility": "public", "status": "release", "price_cents": 0}
	session._scripted.get_game_overview = {"asset": public_asset}
	host.rows = [paid]
	check(session.play_options(GAME).play and session.may_start_build(GAME, "stable"), "free stable install before invitation")
	host.rows = [paid, developer]
	listing.merge({"game_uid": GAME, "channel": "dev", "files": [build]}, true)
	check(session.play_options(GAME).play and session.may_start_build(GAME, "stable"), "free public stable install survives joining the team")
	for stage in ["alpha", "beta"]:
		public_asset.status = stage
		check(not session.may_start_build(GAME, "stable"), "team membership is not a preview seat")
	public_asset.status = "release"
	public_asset.price_cents = 500
	check(not session.may_start_build(GAME, "stable"), "a paid public game requires a purchase")
	session._scripted.get_game_overview = hidden_page
	session._free_games.clear()
	check(session.play_options(GAME).play and not session.owns(GAME), "live Developer access is not ownership")
	check(not session.manages(GAME) and not session.follow_team_channel(GAME, "alpha").is_empty(), "testing cannot manage channels")
	check(installs.pick_listed_file(listing, "") == "current", "explicit dev channel reaches ordinary Install")
	var web_only := {"game_uid": GAME, "channel": "dev", "manager": false, "files": []}
	check(not installs.plays_in_browser(listing, GAME), "a matching desktop file takes priority")
	check(installs.plays_in_browser(web_only, GAME), "browser-only Developer game has a Play action")
	check(installs.no_download_text(web_only, "", GAME) == installs.BROWSER_TEXT, "browser-only advice matches the action")
	check(installs.browser_url(GAME) == "https://ourstudio.blazium.games/" + GAME + "#play", "no vanity uses the game ID")
	check(not installs.plays_in_browser(web_only, PAID), "inventory must belong to the selected game")
	for change in [{"channel": "stable"}, {"manager": true}, {"error": "unavailable"}, {"files": null}]:
		var stale := web_only.duplicate()
		stale.merge(change, true)
		check(not installs.plays_in_browser(stale, GAME), "no fallback on invalid or replaced inventory")
	check(installs._prepare(GAME, "current", "dev").ok, "approved Developer build passes preflight")
	var existing := {"channel": "stable", "file_uid": "retail"}
	var changed_user: Dictionary = installs.actions_for_record(GAME, existing, listing)
	check(not changed_user.play and changed_user.offer.get("channel") == "dev", "the new account can switch to its permitted test build")
	check(installs.actions_for_record(GAME, existing, web_only).browser, "an unusable desktop install must not hide browser play")
	var other_game := listing.duplicate()
	other_game.game_uid = PAID
	check(installs.actions_for_record(GAME, existing, other_game).offer.is_empty(), "do not switch from an unrelated inventory")
	session._scripted.get_game_overview = {"asset": {"uid": GAME, "visibility": "public", "price_cents": 0, "status": "release"}}
	var free_install: Dictionary = installs.actions_for_record(GAME, existing, listing)
	check(free_install.play and free_install.offer.get("channel") == "dev", "a free copy keeps Play beside the manual dev switch")
	check(installs.plan_update(existing, listing, installs.os_name()).is_empty(), "no automatic move to dev")
	check(installs.actions_for_record(GAME, existing, other_game).offer.is_empty(), "no switch on an unrelated listing with a free install")
	session._scripted.get_game_overview = hidden_page
	session._free_games.clear()
	check(session.may_start_build(GAME, "dev") and not session.may_start_build(GAME, "custom"), "only dev for a testing grant")
	host.online = false
	check(not session.may_play(GAME, true) and session.owns(PAID), "offline keeps the purchase but drops the grant")
	check(not installs.plays_in_browser(web_only, GAME), "cached results cannot restore a Developer browser action")
	host.online = true
	check(session.play_options(GAME).play, "the live grant can return")
	host.rows = [paid]
	check(not session.may_play(GAME, true) and not session.may_start_build(GAME, "dev"), "expired grant is absent from the next live page")
	check(installs.actions_for_record(GAME, existing, listing).offer.is_empty(), "stale file rows cannot offer a switch after removal")
	var old_dev := {"channel": "dev", "file_uid": "previous"}
	check(installs.actions_for_record(GAME, old_dev, listing).offer.is_empty(), "stale file rows cannot offer a dev update after removal")
	check(not installs.plays_in_browser(web_only, GAME), "a prior dev listing is insufficient after revocation")
	host.rows = [developer]
	check(session.play_options(GAME).play, "first account has the grant")
	session.forget_account_memory()
	host.rows = [paid.duplicate()]
	host.rows[0].game_uid = GAME
	check(session.may_play(GAME, true) and session.may_start_build(GAME, "stable"), "next account keeps its purchase")
	check(not session.may_start_build(GAME, "dev"), "the purchase cannot start a prior account's development build")
	check(not installs.plays_in_browser(web_only, GAME), "an unrelated license cannot reuse a Developer browser action")
	listing.manager = true
	session.invalidate_library()
	check(session.manages(GAME), "the first account manages this project")
	session.forget_account_memory(true)
	listing.manager = false
	check(not session.manages(GAME), "switching accounts forgets a positive manager result")
	session.forget_account_memory()
	listing.manager = true
	check(session.manages(GAME), "the next account is checked again after a negative result")
	session.use_host_for_tests(null)
	check(not session.can_follow_channel(), "a host without the setter offers no channel change")
	session._scripted = {"get_library": {"library": [paid]}}
	session.invalidate_library()
	check(session.owns(PAID) and not session.owns(GAME), "old hosts can still deliver ordinary purchases")
	print("Team library: %d checks, %s" % [checks, "FAILED" if failed else "ok"])
	quit(1 if failed else 0)

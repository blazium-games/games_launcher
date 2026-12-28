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
	var data := FileAccess.get_file_as_string(cache)
	check(data.contains(PAID) and not data.contains(GAME) and not data.contains("Test build") and not data.contains("can_manage"), "offline storage excludes team projects and roles")
	check(manager.can_manage and paid.can_manage, "preparing offline rows leaves live rows intact")
	host.online = false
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
	session.use_host_for_tests(null)
	session._scripted = {"get_library": {"library": [paid]}}
	session.invalidate_library()
	check(session.owns(PAID) and not session.owns(GAME), "old hosts can still deliver ordinary purchases")
	print("Team library: %d checks, %s" % [checks, "FAILED" if failed else "ok"])
	quit(1 if failed else 0)

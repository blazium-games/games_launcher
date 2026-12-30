extends Node
## Live calls through the Blazium host singleton. The JWT stays in the module.

signal login_url_ready(url: String)
signal login_state_changed(state: int, error: String)
signal authenticated
signal signed_out
## The service wants one step on the website before it answers for this account again. "" when nothing is open.
signal account_step_changed(text: String)

const LabPolicy := preload("res://scripts/lab_policy.gd")
const CrashChoice := preload("res://scripts/crash_choice.gd")

## The host refuses a sixth account; the switcher says so before the person signs in.
const MAX_ACCOUNTS := 5

const LIBRARY_TTL_SEC := 30 * 24 * 60 * 60
const TOP_UP_MIN_CENTS := 500
const TOP_UP_CAP_CENTS := 50000
const CARD_FEE_BPS := 290
const CARD_FEE_FIXED_CENTS := 30

## Refusals that a person ends on the website. The session stays valid meanwhile.
const ACCOUNT_STEPS := {
	4110: "Accept the updated terms on blazium.games to keep using your account.",
	4111: "Finish setting up your account on blazium.games to continue.",
	4112: "Set up an authenticator app, or skip it, on blazium.games to continue.",
}
const ACCOUNT_STEP_URL := "https://blazium.games/account/finish"
const ACCOUNT_STEP_RECHECK_MS := 5000

var login_url: String = ""
var login_code: String = ""
var login_verification_url: String = ""
var login_expires_in: int = 0
## A step the person must finish on the website (new terms, account setup) before the sign-in completes.
var login_notice: String = ""
var login_state: int = 0
## True when the launcher handed the sign-in link to the system browser. False means the person
## has to open the link themselves, so the page shows it in full.
var browser_opened: bool = false
var login_error: String = ""
var profile: Dictionary = {}
## True while signed_out only means that another kept account takes over. Saved chats stay on disk then.
var switching: bool = false
## A sign-in that adds an account or renews a kept one, and the name of the kept one.
var _adding: bool = false
var _adding_name: String = ""
var pending_uri: String = ""
var _owners: Dictionary = {}
var _titles: Dictionary = {}
var _library: Dictionary = {}
var _library_fresh: bool = false
var _free_games: Dictionary = {}
## Whether this account manages a game. Kept until the library is asked again.
var _managed: Dictionary = {}
var _library_live: bool = false
var _library_saved_at: int = 0
var _host_log: Array = []
var _scripted: Dictionary = {}
var _purchase_keys: Dictionary = {}
var _purchase_flight: Dictionary = {}
var _friend_names: Dictionary = {}
var _friends_loaded: bool = false
var _friends_fetched_ms: int = 0
var _relogin_noted: bool = false
var account_step: String = ""
var _account_step_checked_ms: int = 0
var _open_browser: bool = true
var _top_up_min: int = TOP_UP_MIN_CENTS
var _top_up_max: int = TOP_UP_CAP_CENTS
var _fee_bps: int = CARD_FEE_BPS
var _fee_fixed: int = CARD_FEE_FIXED_CENTS
var ui_preview: bool = false
var preview_signed_in: bool = false
var preview_library_mode: String = "full"
var _preview: Object = null


func _ready() -> void:
	if OS.get_cmdline_user_args().has("--ui-preview"):
		enable_ui_preview()
	var shared := LabPolicy.shared_computer()
	if shared:
		forget_library_cache()
	var host := _host()
	if host == null:
		return
	keep_accounts(not shared)
	# On a shared computer a kept session is ended before the sign-in signals are connected, so the
	# previous person's account never reaches the pages, chat or tools.
	if shared:
		resume_kept_session(host, true)
		forget_accounts()
	if host.has_signal("login_url_ready"):
		host.login_url_ready.connect(_on_login_url)
	if host.has_signal("login_state_changed"):
		host.login_state_changed.connect(_on_login_state)
	# A session kept by an earlier run signs the person straight back in.
	if not shared and resume_kept_session(host, false) == "restored":
		call_deferred("_validate_restored")


## What happens to a session kept by an earlier run. Normally it signs the person straight back in
## ("restored"). On a shared computer it is ended and deleted instead ("ended"); "none" when there was none.
func resume_kept_session(host: Object, shared: bool) -> String:
	if host == null or not host.has_method("restore_session"):
		return "none"
	if not bool(host.restore_session()):
		return "none"
	if not shared:
		return "restored"
	if host.has_method("logout"):
		host.logout()
	profile = {}
	return "ended"


## Shared computer: whoever closes the launcher is signed out, so the next person starts at sign-in.
## A crash or a forced quit skips this; the next start ends the kept session instead (resume_kept_session).
func _notification(what: int) -> void:
	# Back from the browser, where the person may have finished the step.
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and account_step != "" and Time.get_ticks_msec() - _account_step_checked_ms >= ACCOUNT_STEP_RECHECK_MS:
		check_account_step.call_deferred()
	if what == NOTIFICATION_WM_CLOSE_REQUEST and LabPolicy.shared_computer() and not ui_preview:
		var host := _host()
		if host != null and host.has_method("is_authenticated") and bool(host.is_authenticated()) and host.has_method("logout"):
			host.logout()
		forget_library_cache()


## Test seam: when a test calls use_host_for_tests, that object (or null for "no host") replaces the engine
## singleton, which the Blazium editor always registers. Production code never calls it.
var _test_host_set := false
var _test_host: Object = null


func use_host_for_tests(host: Object) -> void:
	_test_host_set = true
	_test_host = host


func _host() -> Object:
	if _test_host_set:
		return _test_host
	if Engine.has_singleton("Blazium"):
		return Engine.get_singleton("Blazium")
	return null


func payload(result: Dictionary) -> Dictionary:
	if bool(result.get("success", true)) == false:
		return result
	var data = result.get("data", null)
	if data is Dictionary:
		return data
	return result


func ok(result: Dictionary) -> bool:
	if result.is_empty():
		return false
	if result.has("success") and bool(result["success"]) == false:
		return false
	if result.has("error"):
		return false
	return true


func is_authenticated() -> bool:
	if ui_preview:
		return preview_signed_in
	var host := _host()
	if host == null or not host.has_method("is_authenticated"):
		return false
	return bool(host.is_authenticated())


## Starts a sign-in. The link arrives a moment later through login_url_ready. With open_browser
## false the launcher does not open it (an agent that shows the link itself passes false).
func start_login(open_browser: bool = true) -> void:
	if LabPolicy.choice_failed():
		return
	_open_browser = open_browser
	login_error = ""
	login_url = ""
	login_code = ""
	login_verification_url = ""
	login_expires_in = 0
	login_notice = ""
	browser_opened = false
	if ui_preview:
		login_url = "https://blazium.games/login"
		login_url_ready.emit(login_url)
		return
	var host := _host()
	if host == null or not host.has_method("start_login"):
		login_error = "The Blazium host is not available. Reinstall the launcher."
		login_state = 5
		login_state_changed.emit(5, login_error)
		return
	host.start_login()


## Stops a sign-in the person no longer wants and goes back to the idle sign-in page.
func cancel_login() -> void:
	var host := _host()
	if host != null and host.has_method("cancel_login"):
		host.cancel_login()
	login_url = ""
	login_code = ""
	login_verification_url = ""
	login_expires_in = 0
	login_notice = ""
	login_error = ""
	_adding = false
	_adding_name = ""
	browser_opened = false
	login_state = 0
	login_state_changed.emit(0, "")


func _read_login_info() -> Dictionary:
	var host := _host()
	if host == null or not host.has_method("get_login_info"):
		return {}
	var info = host.get_login_info()
	if not (info is Dictionary):
		return {}
	login_code = str(info.get("code", ""))
	login_verification_url = str(info.get("verification_url", ""))
	login_expires_in = int(info.get("expires_in", 0))
	login_notice = str(info.get("notice", ""))
	return info


func _on_login_url(url: String) -> void:
	login_url = url
	_read_login_info()
	browser_opened = false
	if not url.is_empty() and _open_browser:
		browser_opened = External.open(url)
	login_url_ready.emit(url)


func _on_login_state(state: int, error: String) -> void:
	login_state = state
	if state == 3:
		_read_login_info()
	if state == 4:
		var added := _adding
		var before := text_of(profile.get("uid", ""))
		var now := text_of(payload(call_host("get_profile")).get("uid", ""))
		if before != "" and now != "" and before != now:
			_leave_account()
		_adding = false
		_adding_name = ""
		login_error = ""
		login_url = ""
		login_code = ""
		login_verification_url = ""
		login_expires_in = 0
		login_notice = ""
		browser_opened = false
		_relogin_noted = false
		_friends_loaded = false
		_set_account_step("")
		login_state_changed.emit(state, error)
		_enter_account()
		if added and before != "" and before == now:
			Shell.show_flash("You are already signed in to this account. To add another one, choose \"Use another account\" in your browser.")
		if not pending_uri.is_empty():
			var held := pending_uri
			pending_uri = ""
			UriRouter.open_uri(held)
		return
	login_error = login_failure_text(state, error)
	login_state_changed.emit(state, login_error)


func _enter_account() -> void:
	CrashChoice.follow_account(payload(call_host("get_user_settings")))
	profile = payload(call_host("get_profile"))
	authenticated.emit()


## Drops everything that belongs to the account before another kept one takes over.
func _leave_account() -> void:
	_reset_account()
	forget_account_memory(true)
	switching = true
	signed_out.emit()
	switching = false


## False on a shared computer, which keeps nobody, and on an older host.
func accounts_supported() -> bool:
	if LabPolicy.shared_computer():
		return false
	if ui_preview:
		return true
	var host := _host()
	return host != null and host.has_method("switch_account")


## The accounts kept on this computer, the active one first. Names only, never a token.
func accounts() -> Array:
	if not accounts_supported():
		return []
	if ui_preview:
		return _preview.accounts() if _preview != null else []
	return _host().get_accounts()


func keep_accounts(keep: bool) -> void:
	var host := _host()
	if host != null and host.has_method("set_keep_accounts"):
		host.set_keep_accounts(keep)


## Shared computer: signs out every kept account.
func forget_accounts() -> void:
	keep_accounts(false)
	var host := _host()
	if host != null and host.has_method("logout_all"):
		host.logout_all()


## A running game belongs to the account that started it, and so does an installation.
func account_change_block() -> String:
	if Installs.any_running():
		return "Close your running game first. It uses the current account."
	if Installs.install_in_progress():
		return "Wait until the installation is finished."
	return ""


## Starts a sign-in next to the current account. Returns why it cannot start, or "".
func add_account(name: String = "") -> String:
	var problem := account_change_block()
	if problem != "":
		return problem
	_adding = true
	_adding_name = name
	start_login()
	return ""


## Makes a kept account the active one. Returns why it did not work, or "". An account whose session
## ended opens the sign-in page instead.
func switch_account(uid: String) -> String:
	if not accounts_supported():
		return "This version of the launcher cannot do that yet. Update the launcher and try again."
	var problem := account_change_block()
	if problem != "":
		return problem
	if ui_preview:
		return ""
	var name := ""
	for entry in accounts():
		if str(entry.get("uid", "")) == uid:
			name = text_of(entry.get("username", ""))
	var result: Dictionary = _host().switch_account(uid)
	if str(result.get("code", "")) == "needs_sign_in":
		problem = add_account(name)
		if problem == "":
			Shell.show_login()
		return problem
	if not bool(result.get("ok", false)):
		return error_text(result)
	_leave_account()
	login_state = 4
	_enter_account()
	return ""


func remove_account(uid: String) -> String:
	if ui_preview or not accounts_supported():
		return ""
	if uid == text_of(profile.get("uid", "")) and is_authenticated():
		sign_out()
		return ""
	var result: Dictionary = _host().remove_account(uid)
	return "" if bool(result.get("ok", false)) else error_text(result)


func call_host(method: String, args: Array = []) -> Dictionary:
	_host_log.append(method)
	if _scripted.has(method):
		var scripted = _scripted[method]
		if scripted is Dictionary:
			return scripted
		return {}
	var host := _host()
	if host == null:
		return {"success": false, "error": {"message": "The Blazium host is not available. Reinstall the launcher."}}
	if not host.has_method(method):
		return {"success": false, "error": {"message": "This version of the launcher cannot do that yet. Update the launcher and try again."}}
	var result = host.callv(method, args)
	if result is Dictionary:
		note_session_expired(result)
		var step := account_step_text(result)
		if step != "":
			_set_account_step(step)
		elif account_step != "" and method in ["get_library", "get_library_with_managed"] and ok(result):
			# Deferred, because the library page is being drawn right now.
			_set_account_step.call_deferred("")
		return result
	return {}


func library() -> Dictionary:
	if ui_preview:
		return _apply_preview_library()
	if _library_fresh:
		return _library
	# Only a host that can page the complete library may opt in to temporary team access.
	var host := _host()
	var extended := host != null and host.has_method("get_library_with_managed") and not _scripted.has("get_library")
	var live := payload(call_host("get_library_with_managed" if extended else "get_library"))
	if _library_body_ok(live):
		_remember_library(live, true)
		return _library
	var cached := _read_library_cache()
	if not cached.is_empty():
		_library = cached
		_library_fresh = true
		_library_live = false
		_index_owners(_library)
		return _library
	_library_live = false
	return live


func owns(game_uid: String) -> bool:
	return _uid_in_library(library(), game_uid)


## True only when the listing states a price of zero. A missing or failed lookup is never free, so a
## paid game is not unlocked by an error. The service has the last word: it answers 402 for a paid file.
func price_is_free(body: Dictionary) -> bool:
	if not ok(body):
		return false
	var price: Variant = _find_price(body)
	return _zero_price(price)


func _zero_price(price: Variant) -> bool:
	if price is int or price is float:
		return price == 0
	return price is String and price == "0"


func _find_price(node: Variant) -> Variant:
	if not (node is Dictionary):
		return null
	# The outer response and the asset may be from different revisions. A stale
	# zero must not override a paid listing, in either order.
	var price: Variant = node.get("price_cents")
	for nest in ["asset", "game", "overview", "data"]:
		var inner: Variant = _find_price(node.get(nest))
		if inner != null and (price == null or not _zero_price(inner)):
			price = inner
	return price


## A free game needs no library entry to install or play; the service lets any signed-in player
## download it. Owned games, and games that are free, may be played.
func may_play(game_uid: String, starting := false) -> bool:
	# Membership may have changed since opening Library. Confirm it at the point of use.
	if starting and _library_fresh and (team_access(game_uid) or _managed.get(game_uid, false)):
		invalidate_library()
		_free_games.erase(game_uid)
		library()
		if not library_is_live():
			return owns(game_uid) and safety_lock(game_uid).is_empty()
	elif starting and _library_fresh and owns(game_uid):
		# Our staff may have turned the game off since the library was read.
		_library_fresh = false
	if not safety_lock(game_uid).is_empty():
		return false
	if owns(game_uid) or team_access(game_uid):
		return true
	if _free_games.has(game_uid):
		return true
	var body := overview(game_uid)
	if price_is_free(body) and not needs_access(game_uid, body):
		_free_games[game_uid] = true
		return true
	return ok(body) and manages(game_uid)


## Why our staff turned this game off, or {}. Such a game stays in the library and must not start.
func safety_lock(game_uid: String) -> Dictionary:
	return row_lock(library_row(game_uid), "disabled")


## A game that is no longer sold, or {}. It still plays. It installs only while can_download is true.
func sale_notice(game_uid: String) -> Dictionary:
	return row_lock(library_row(game_uid), "notice")


func row_lock(row: Dictionary, key: String) -> Dictionary:
	var lock: Variant = row.get(key)
	return lock if lock is Dictionary else {}


## False when our staff turned the game off, or when it is no longer sold and its notice allows no browser play.
func browser_open(game_uid: String) -> bool:
	var notice := sale_notice(game_uid)
	return safety_lock(game_uid).is_empty() and (notice.is_empty() or is_same(notice.get("can_play_in_browser"), true))


## Why nothing of this game can be downloaded now, or "".
func no_install_text(game_uid: String) -> String:
	var lock := safety_lock(game_uid)
	if lock.is_empty():
		lock = sale_notice(game_uid)
		if lock.is_empty() or is_same(lock.get("can_download"), true):
			return ""
	return lock_text(lock)


func lock_text(lock: Dictionary) -> String:
	return str(lock.get("reason", "This game is locked."))


## True for the game's own developer and its admins. They download every build without a library entry,
## and the file list says who they are.
func manages(game_uid: String) -> bool:
	if _managed.has(game_uid):
		return _managed[game_uid]
	var listing := files(game_uid)
	if not ok(listing):
		return false
	_managed[game_uid] = bool(listing.get("manager", false))
	return _managed[game_uid]


## "alpha" or "beta" while the game is in that stage, else "".
func preview_stage(body: Dictionary) -> String:
	var stage := overview_text(body, ["status"]).to_lower()
	return stage if stage == "alpha" or stage == "beta" else ""


## True for a free alpha or beta that this account may not download. A price of zero does not open it:
## the service wants a seat. The game's own managers have none, and the file list says who they are.
## Without a live library or a file list nothing is claimed, and the download gives the answer.
func needs_access(game_uid: String, body: Dictionary) -> bool:
	if not price_is_free(body) or preview_stage(body) == "" or owns(game_uid) or team_access(game_uid) or not library_is_live():
		return false
	if bool(_managed.get(game_uid, false)):
		return false
	var listing := files(game_uid)
	return not bool(listing.get("manager", false)) if ok(listing) else int(str(listing.get("code", 0))) == 4270


func no_access_text(body: Dictionary) -> String:
	return Locale.say("You do not have access to this {0}. Open its store page to see how to join.", [preview_stage(body)], [0])


## Why this account may not install or start a game.
func not_yours_text(game_uid: String) -> String:
	var lock := safety_lock(game_uid)
	if not lock.is_empty():
		return lock_text(lock)
	var body := overview(game_uid)
	return no_access_text(body) if needs_access(game_uid, body) else "You do not own this game"


## The game's page on the website, or "" when its address is not known.
func store_url(body: Dictionary) -> String:
	var owner := overview_text(body, ["username"]).to_lower()
	var page := overview_text(body, ["vanity_name"])
	if page == "" or RegEx.create_from_string("^[a-z0-9_-]+$").search(owner) == null:
		return ""
	return "https://%s.blazium.games/%s" % [owner, page.uri_encode()]


## "Alpha access" or "Beta access" for a library row that is a seat and not a purchase, else "".
func seat_label(row: Dictionary) -> String:
	var stage := str(row.get("status", "")).to_lower()
	if str(row.get("source", "")) != "preview" or (stage != "alpha" and stage != "beta"):
		return ""
	return Locale.say("{0} access", [stage.capitalize()], [0])


## A managed build can be tested while online. It is never proof of a purchase.
func team_access(game_uid: String) -> bool:
	return library_is_live() and is_team_row(library_row(game_uid))


func is_team_row(row: Dictionary) -> bool:
	if not library_is_live() or not is_same(row.get("source"), "developer") or row.get("content_disabled", false):
		return false
	if is_same(row.get("can_manage"), true):
		return true
	return (is_same(row.get("project_role"), "developer") and is_same(row.get("can_manage"), false)
			and is_same(row.get("owned"), false) and is_same(row.get("license_uid"), ""))


## A free game or a purchase does not authorize an installed development build.
## All launch paths refresh team access in may_play before checking the local record.
func may_start_build(game_uid: String, channel: String) -> bool:
	var testing: bool = team_access(game_uid) and library_row(game_uid).get("can_manage") == false
	if channel != "dev":
		if not testing:
			return true
		if channel != "stable":
			return false
		# A Developer may already have a free stable install. Check its public
		# listing independently. needs_access() exempts team members from preview gates.
		var body := overview(game_uid)
		var asset: Variant = body.get("asset")
		return (asset is Dictionary and is_same(asset.get("uid"), game_uid)
				and is_same(asset.get("visibility"), "public") and price_is_free(body)
				and _zero_price(asset.get("price_cents"))
				and asset.get("status") in ["release", "development", "prototype", "archived", "onhold", "cancelled"])
	var listing := files(game_uid)
	if not ok(listing) or not is_same(listing.get("game_uid"), game_uid):
		return false
	return is_same(listing.get("manager"), true) or (testing and is_same(listing.get("manager"), false)
			and is_same(listing.get("channel"), "dev"))


func library_row(game_uid: String) -> Dictionary:
	for row in _rows(library(), ["library", "games"]):
		if row is Dictionary and str(row.get("game_uid", "")) == game_uid:
			return row
	return {}


## Take one fresh snapshot before drawing a play or install action. A past
## free result in the install cache is not a current offer. The library is asked
## again too: a seat can be given or taken on the website while this runs.
func play_options(game_uid: String) -> Dictionary:
	invalidate_library()
	if not safety_lock(game_uid).is_empty():
		return {"play": false, "buy": false, "join": false, "overview": {}}
	if owns(game_uid) or team_access(game_uid):
		return {"play": true, "buy": false, "join": false}
	var body := overview(game_uid)
	if needs_access(game_uid, body):
		return {"play": false, "buy": false, "join": true, "overview": body}
	var free := price_is_free(body)
	if free:
		_free_games[game_uid] = true
	var play := free or (ok(body) and manages(game_uid))
	return {"play": play, "buy": not play and can_show_purchase(body), "join": false, "overview": body}


func invalidate_library() -> void:
	_library_fresh = false
	_managed.clear()


func library_is_live() -> bool:
	return _library_live and _library_fresh


func note_live_library(body: Dictionary) -> void:
	_remember_library(body, true)


func write_library_cache(body: Dictionary, saved_at: int) -> void:
	_write_library_cache(body, saved_at)


func library_cache_current(saved_at: int, now: int) -> bool:
	return saved_at > 0 and now >= saved_at and now - saved_at <= LIBRARY_TTL_SEC


var _library_cache_for_tests: String = ""


func library_cache_path() -> String:
	if _library_cache_for_tests != "":
		return _library_cache_for_tests
	return OS.get_user_data_dir().path_join("library_cache.json")


## Test seam: keeps the library cache at another path so a test never touches the real one.
func use_library_cache_for_tests(path: String) -> void:
	_library_cache_for_tests = path


## Deletes the saved copy of the library. Used on a shared computer, where it is never kept.
func forget_library_cache() -> void:
	var path := library_cache_path()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


func files(game_uid: String) -> Dictionary:
	if ui_preview and _preview != null:
		return _preview.files(game_uid)
	return payload(call_host("list_game_files", [game_uid]))


## Following a channel changes the account preference. Only an explicit action
## from a live team view may do that. Older hosts can still install listed files.
const FOLLOW_CHANNELS := ["stable", "alpha", "beta"]


func can_follow_channel() -> bool:
	var host := _host()
	return not ui_preview and host != null and host.has_method("set_game_channel")


func follow_team_channel(uid: String, channel: String) -> String:
	if not can_follow_channel() or channel not in FOLLOW_CHANNELS or not is_authenticated():
		return "This channel is not available."
	invalidate_library()
	if library_row(uid).get("can_manage") != true or not library_is_live():
		return "Team access is no longer available."
	var current := files(uid)
	if not ok(current) or current.get("manager") != true or str(current.get("game_uid", uid)) != uid:
		return "Could not verify team access. Check the game and try again."
	if current.get("channel") == channel:
		return ""
	var result := call_host("set_game_channel", [uid, channel])
	if not ok(result):
		return error_text(result)
	var data := payload(result)
	if data.get("channel") != channel or data.get("game_uid") != uid:
		return "Could not confirm the channel. Check the game and try again."
	return ""


func download(file_uid: String) -> Dictionary:
	return payload(call_host("get_download", [file_uid]))


func wallet() -> Dictionary:
	if ui_preview and _preview != null:
		return _preview.wallet()
	return payload(call_host("get_wallet"))


func quote(game_uid: String, kind: String, amount_cents: int, current: Dictionary = {}) -> Dictionary:
	var problem := payment_error(overview(game_uid) if current.is_empty() else current)
	if not problem.is_empty():
		return {"error": problem}
	if ui_preview and _preview != null:
		var cents := amount_cents if amount_cents > 0 else int(_preview.price(game_uid))
		return {"price_cents": cents, "total_cents": cents}
	return payload(call_host("quote_purchase", [game_uid, kind, amount_cents]))


func purchase(game_uid: String, kind: String, amount_cents: int, confirm_total: int, idem: String) -> Dictionary:
	# The project may have changed since the player opened checkout.
	var problem := payment_error(overview(game_uid))
	if not problem.is_empty():
		return {"error": problem}
	var result := payload(call_host("purchase_game", [game_uid, kind, amount_cents, confirm_total, idem]))
	invalidate_library()
	return result


func create_top_up(amount_cents: int) -> Dictionary:
	return payload(call_host("create_top_up", [amount_cents]))


func top_up(uid: String) -> Dictionary:
	if ui_preview:
		return {"status": "pending", "top_up_uid": uid}
	return payload(call_host("get_top_up", [uid]))


func redeem(code: String) -> Dictionary:
	var result := payload(call_host("redeem_key", [code]))
	invalidate_library()
	return result


func write_review(game_uid: String, enjoyed: bool, quality: int, with_friends: bool, text: String) -> Dictionary:
	return payload(call_host("write_review", [game_uid, enjoyed, quality, with_friends, text]))


const GAME_MISMATCH_TEXT := "This version of the launcher can only report bugs for the game it is connected to. Update the launcher, or use the report button inside the game."


func report_bug(game_uid: String, message: String) -> Dictionary:
	var result := payload(call_host("report_bug", [game_uid, message, OS.get_name(), Engine.get_architecture_name()]))
	# The host only lets a launcher call act on the game that is connected to it. Say so in words.
	if str(result.get("code", "")) == "game_mismatch" and not result.has("error"):
		result["error"] = GAME_MISMATCH_TEXT
	return result


func friends() -> Dictionary:
	if ui_preview and _preview != null:
		var body: Dictionary = _preview.friends()
		_note_friends(body)
		return body
	var body := payload(call_host("list_friends"))
	_note_friends(body)
	return body


func friends_playing() -> Dictionary:
	return payload(call_host("friends_playing"))


func send_friend_request(username: String) -> Dictionary:
	var result := payload(call_host("send_friend_request", [username]))
	if ok(result):
		_friends_loaded = false
	return result


func respond_friend_request(request_uid: String, accept: bool) -> Dictionary:
	var result := payload(call_host("respond_friend_request", [request_uid, accept]))
	if ok(result):
		_friends_loaded = false
	return result


## Removes a friend, or takes back a request that has not been answered. The service treats both the same.
func remove_friend(username: String) -> Dictionary:
	var result := payload(call_host("remove_friend", [username.strip_edges()]))
	if ok(result):
		_friends_loaded = false
	return result


func friend_removal_status(result: Dictionary, username: String, was_request: bool) -> String:
	if ok(result):
		return Locale.say("Request to {0} taken back", [username]) if was_request else Locale.say("{0} is no longer your friend", [username])
	return error_text(result)


func irc_session() -> Dictionary:
	return payload(call_host("get_irc_session"))


func shelf(kind: String) -> Dictionary:
	if ui_preview and _preview != null:
		return _preview.shelf(kind)
	var os_name := "windows" if OS.get_name() == "Windows" else "linux"
	var native := payload(call_host("get_shelf", [kind, os_name, 24]))
	if kind != "new":
		return native
	return join_releases(native, payload(call_host("get_shelf", [kind, "web", 24])))


## New releases for this system, then the ones that play in the browser. Asking for one system alone
## leaves browser games out, and the list was empty when every new game was one.
static func join_releases(native: Dictionary, web: Dictionary) -> Dictionary:
	var games: Array = []
	var seen := {}
	for source in [native, web]:
		var rows = source.get("games", [])
		if not rows is Array:
			continue
		for row in rows:
			if row is Dictionary and not seen.has(str(row.get("uid", ""))):
				seen[str(row.get("uid", ""))] = true
				games.append(row)
	var joined := native.duplicate()
	joined["games"] = games
	return joined


func search_games(query: String) -> Dictionary:
	if ui_preview and _preview != null:
		return {"games": _preview.search(query)}
	return payload(call_host("get_public_games", [query, "game", 1, 24]))


## Use the same public route as get_public_games, without blocking input on the next page.
## Do not keep search strings or snapshots of changing result sets in the store document cache.
func catalog_page(query: String, page: int, size: int, done: Callable) -> void:
	if ui_preview:
		var rows: Array = _preview.search(query) if _preview != null else []
		var start := (page - 1) * size
		done.call_deferred({"games": rows.slice(start, start + size), "total": rows.size(),
				"page": page, "total_pages": ceili(float(rows.size()) / size)})
		return
	var path := "/api/v1/public/games?type=game&page=%d&page_size=%d" % [page, size]
	if query != "":
		path += "&search=" + query.uri_encode()
	Images.public_json(path, done, false)


func remember_owner(game_uid: String, username: String) -> void:
	var uid := game_uid.strip_edges()
	var name := username.strip_edges().to_lower()
	if uid != "" and name != "":
		_owners[uid] = name


func owner_name(game_uid: String) -> String:
	if _owners.has(game_uid):
		return str(_owners[game_uid])
	_index_owners(library())
	return str(_owners.get(game_uid, ""))


## The owner part of a listing address. The service accepts "-" when only the game uid is known, so a game the launcher has not seen in a search or the library still opens instead of being redirected.
func owner_segment(game_uid: String) -> String:
	var name := owner_name(game_uid)
	return name if name != "" else "-"


func listing(game_uid: String) -> Dictionary:
	invalidate_library()
	var lib := library()
	var owned := _uid_in_library(lib, game_uid)
	var seconds := _seconds_in_library(lib, game_uid)
	var overview_body := overview(game_uid)
	var owner := overview_text(overview_body, ["username", "developer"])
	if owner != "":
		remember_owner(game_uid, owner)
	var join := needs_access(game_uid, overview_body)
	return {
		"overview": overview_body,
		"changelog": changelog(game_uid),
		"owned": owned,
		"team_access": team_access(game_uid),
		"free": price_is_free(overview_body) and not join,
		"join": join,
		"seat": seat_label(library_row(game_uid)),
		"may_write": owned or seconds > 0,
	}


## The first non-empty text among keys, at the top of an overview or under asset, game, overview or data.
func overview_text(body: Dictionary, keys: Array) -> String:
	if body.is_empty() or not ok(body):
		return ""
	var found: Variant = _find_text(body, keys)
	return "" if found == null else str(found).strip_edges()


func _find_text(node: Variant, keys: Array) -> Variant:
	if not (node is Dictionary):
		return null
	for key in keys:
		if node.has(key) and node[key] != null and str(node[key]).strip_edges() != "":
			return node[key]
	for nest in ["asset", "game", "overview", "data"]:
		var inner: Variant = _find_text(node.get(nest), keys)
		if inner != null:
			return inner
	return null


func overview(game_uid: String) -> Dictionary:
	if ui_preview and _preview != null:
		return _preview.overview(game_uid)
	var body := payload(call_host("get_game_overview", [owner_segment(game_uid), game_uid]))
	if not price_is_free(body) or preview_stage(body) != "":
		_free_games.erase(game_uid)
	return body


func changelog(game_uid: String) -> Dictionary:
	if ui_preview and _preview != null:
		return _preview.changelog(game_uid)
	return payload(call_host("get_game_changelog", [owner_segment(game_uid), game_uid]))


func play_seconds(game_uid: String) -> int:
	return _seconds_in_library(library(), game_uid)


func may_write(game_uid: String) -> bool:
	var lib := library()
	return _uid_in_library(lib, game_uid) or _seconds_in_library(lib, game_uid) > 0


func invalidate_friends() -> void:
	_friends_loaded = false


func may_refresh_friends() -> bool:
	return _friends_fetched_ms == 0 or Time.get_ticks_msec() - _friends_fetched_ms >= 1000


func is_friend(username: String) -> bool:
	var name := username.strip_edges().to_lower()
	if name.is_empty():
		return false
	if bool(_friend_names.get(name, false)):
		return true
	if not _friends_loaded or (_friends_fetched_ms > 0 and Time.get_ticks_msec() - _friends_fetched_ms >= 5000):
		friends()
	return bool(_friend_names.get(name, false))


## The invitation pickers should not offer private projects available only for testing.
func owned_games() -> Array:
	var out: Array = []
	for row in _rows(library(), ["library", "games"]):
		if row is Dictionary and row.get("source") != "developer" and str(row.get("game_uid", "")) != "":
			out.append(row)
	return out


func format_cents(cents: int) -> String:
	var sign := "-" if cents < 0 else ""
	var abs_cents := absi(cents)
	return "%s$%d.%02d" % [sign, abs_cents / 100, abs_cents % 100]


func purchase_scope(game_uid: String, kind: String, total_cents: int) -> String:
	var user := str(profile.get("username", profile.get("uid", "")))
	return "%s|%s|%s|%d" % [user, game_uid, kind, total_cents]


func purchase_key(game_uid: String, kind: String, total_cents: int) -> String:
	var scope := purchase_scope(game_uid, kind, total_cents)
	if str(_purchase_keys.get(scope, "")).is_empty():
		_purchase_keys[scope] = "%s|%d|%d" % [scope, int(Time.get_unix_time_from_system()), randi()]
	return str(_purchase_keys[scope])


func clear_purchase_key(game_uid: String, kind: String, total_cents: int) -> void:
	_purchase_keys.erase(purchase_scope(game_uid, kind, total_cents))


func begin_purchase(scope: String) -> bool:
	if _purchase_flight.has(scope):
		return false
	_purchase_flight[scope] = true
	return true


func end_purchase(scope: String) -> void:
	_purchase_flight.erase(scope)


func card_top_up_cents(total_cents: int, balance_cents: int, cap_cents: int = TOP_UP_CAP_CENTS, minimum_cents: int = TOP_UP_MIN_CENTS) -> int:
	if total_cents < 0 or balance_cents < 0 or cap_cents < 0 or minimum_cents < 0 or minimum_cents > cap_cents:
		return -1
	var need := total_cents - balance_cents
	if need <= 0:
		return 0
	if need < minimum_cents:
		need = minimum_cents
	if need > cap_cents:
		return -1
	return need


## The service supplies this capability. Never infer it from the account,
## owner or price. A stale enabled wrapper cannot undo a nested restriction.
func payments_disabled(body: Dictionary) -> bool:
	if body.get("payments_disabled", false):
		return true
	for nest in ["asset", "game", "overview", "data"]:
		if body.get(nest) is Dictionary and payments_disabled(body[nest]):
			return true
	return false


func can_show_purchase(overview: Dictionary) -> bool:
	return payment_error(overview).is_empty()


func payment_error(body: Dictionary) -> String:
	if not ok(body):
		return "Could not load this game."
	if payments_disabled(body):
		return "Payments are unavailable for this game."
	return ""


## The launcher cannot choose an edition: the service picks it, so the price says which one it is.
func edition_text(quoted: Dictionary) -> String:
	var name := str(quoted.get("sku_name", "")).strip_edges()
	return Locale.say("Edition: {0}", [name]) if name != "" else ""


func purchase_confirm_text(total_cents: int, detail: String) -> String:
	return Locale.say("Total {0}. {1}", [format_cents(total_cents), detail])


func _library_body_ok(body: Dictionary) -> bool:
	if body.is_empty() or body.has("error"):
		return false
	if body.has("success") and bool(body.get("success")) == false:
		return false
	return body.get("library") is Array or body.get("games") is Array


func _remember_library(body: Dictionary, live: bool) -> void:
	_library = body
	_library_fresh = true
	_library_live = live
	_index_owners(body)
	# A shared computer never writes the library to disk, so the next person cannot read it offline.
	if live and not LabPolicy.shared_computer():
		_write_library_cache(body, int(Time.get_unix_time_from_system()))


func _index_owners(body: Dictionary) -> void:
	for row in _rows(body, ["library", "games"]):
		if row is Dictionary:
			var uid := str(row.get("game_uid", row.get("uid", "")))
			remember_owner(uid, str(row.get("developer", row.get("username", ""))))
			var title := str(row.get("name", "")).strip_edges()
			if uid != "" and title != "" and title != uid:
				_titles[uid] = title


func _uid_in_library(body: Dictionary, game_uid: String) -> bool:
	for row in _rows(body, ["library", "games"]):
		if row is Dictionary and str(row.get("game_uid", "")) == game_uid and row.get("source") != "developer":
			return true
	return false


func _seconds_in_library(body: Dictionary, game_uid: String) -> int:
	for row in _rows(body, ["library", "games"]):
		if row is Dictionary and str(row.get("game_uid", "")) == game_uid:
			return int(row.get("play_seconds", 0))
	return 0


## Do not persist team-only projects, even their names. A purchase made by a developer
## survives offline, but its live management flag does not.
func _offline_library(body: Dictionary) -> Dictionary:
	var copy := body.duplicate(true)
	for key in ["library", "games"]:
		if not copy.get(key) is Array:
			continue
		var kept := []
		for row in copy[key]:
			if row is Dictionary and row.get("source") != "developer":
				for field in row.keys():
					if field in ["can_manage", "project_role", "team_access", "trial"] or str(field).begins_with("trial_"):
						row.erase(field)
				kept.append(row)
		copy[key] = kept
	return copy


func _write_library_cache(body: Dictionary, saved_at: int) -> void:
	var out := FileAccess.open(library_cache_path(), FileAccess.WRITE)
	if out == null:
		return
	out.store_string(JSON.stringify({"saved_at": saved_at, "body": _offline_library(body)}))
	out.close()


func _read_library_cache() -> Dictionary:
	var path := library_cache_path()
	if LabPolicy.shared_computer() or not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return {}
	var saved_at := int(parsed.get("saved_at", 0))
	if not library_cache_current(saved_at, int(Time.get_unix_time_from_system())):
		return {}
	var body = parsed.get("body", {})
	if body is Dictionary and _library_body_ok(body):
		_library_saved_at = saved_at
		return _offline_library(body)
	return {}


func _rows(body: Dictionary, keys: Array) -> Array:
	for key in keys:
		if body.get(key) is Array:
			return body[key]
	return []


func public_user(username: String) -> Dictionary:
	if ui_preview and _preview != null:
		return _preview.public_user(username)
	return payload(call_host("get_public_user", [username]))


## What the person has to do on the website when a call was refused for that reason, else "".
func account_step_text(result: Dictionary) -> String:
	if ok(result):
		return ""
	var err: Variant = result.get("error", "")
	var code: Variant = err.get("code", 0) if err is Dictionary else result.get("code", 0)
	return str(ACCOUNT_STEPS.get(int(str(code)), ""))


func _set_account_step(text: String) -> void:
	if text == account_step:
		return
	account_step = text
	account_step_changed.emit(text)


## Asks the service once whether the step is still open. True when nothing is open any more.
func check_account_step() -> bool:
	if account_step == "":
		return true
	_account_step_checked_ms = Time.get_ticks_msec()
	# A session that ended meanwhile has its own message on the sign-in page.
	if not ok(call_host("get_user_settings")) and is_authenticated():
		return false
	invalidate_library()
	_set_account_step("")
	return true


func error_text(result: Dictionary) -> String:
	var step := account_step_text(result)
	if step != "":
		return step
	if str(result.get("code", "")) == "game_mismatch" and not result.has("error"):
		return GAME_MISMATCH_TEXT
	var err = result.get("error", "")
	if err is Dictionary:
		var message := str(err.get("message", "")).strip_edges()
		if message != "":
			return message
		return "Request failed"
	var text := str(err).strip_edges()
	if text == "":
		return "Request failed"
	if text.begins_with("{") and text.ends_with("}"):
		return "Request failed"
	return text


## True while the host is still working on a sign-in: connecting (1), waiting for the id (2) or
## waiting for the player in the browser (3).
func login_in_progress(state: int) -> bool:
	return state >= 1 and state <= 3


func login_failure_text(state: int, error: String) -> String:
	if state == 4:
		return ""
	var text := error.strip_edges()
	if text == "" and (login_in_progress(state) or state == 0):
		# Not a failure: still connecting or waiting for the browser, or idle after a cancel.
		return ""
	if text == "" or text == "Blazium host is not available":
		return "Sign-in did not finish. Try again."
	return text


## Update-check chatter that says nothing the person must act on. It must not replace the sign-in heading.
func is_routine_update_status(message: String) -> bool:
	var text := message.strip_edges()
	return text == "Checking for updates…" or text == "Checking for updates..." or text == "All products up to date"


func login_heading() -> String:
	if _adding_name != "":
		return Locale.say("Sign in to {0} again", [_adding_name])
	if is_authenticated():
		return "Add another account"
	if pending_uri.strip_edges() != "":
		return Locale.say("Sign in to continue to {0}", [pending_uri.strip_edges()])
	return "Sign in with your Blazium account"


## What the sign-in page says for one moment of a sign-in. The page draws this and nothing else, so
## every state has words, and a link the person can use even when no browser opened.
func login_view(state: int, url: String, code: String, verification_url: String, expires_in: int, opened: bool, error: String, notice: String = "") -> Dictionary:
	var view := {"heading": login_heading(), "lines": [], "link": "", "code": "", "verification_url": "", "button": "Sign in", "cancel": false}
	var text := error.strip_edges()
	if text != "":
		view["lines"].append(text)
		view["button"] = "Try again"
		return view
	if url.is_empty():
		if login_in_progress(state):
			view["lines"].append("Contacting the sign-in service...")
			view["button"] = ""
			view["cancel"] = true
		return view
	view["link"] = url
	if opened:
		view["lines"].append("Finish signing in in your browser. If nothing opened, use this link:")
	else:
		view["lines"].append("The launcher could not open your browser. Open this link on any device to sign in:")
	if code != "":
		view["code"] = code
		view["verification_url"] = verification_url
		if verification_url != "":
			view["lines"].append(Locale.say("Or go to {0} and enter the code {1}", [verification_url, code]))
		else:
			view["lines"].append(Locale.say("Or enter the code {0} on the Blazium sign-in page", [code]))
	if notice.strip_edges() != "":
		view["lines"].append(notice.strip_edges())
	if expires_in > 0:
		view["lines"].append(Locale.say("This link works for about {0} minutes.", [maxi(1, int(ceil(float(expires_in) / 60.0)))]))
	view["button"] = "Get a new link"
	view["cancel"] = true
	return view


func current_login_view() -> Dictionary:
	var view := login_view(login_state, login_url, login_code, login_verification_url, login_expires_in, browser_opened, login_error, login_notice)
	if view["link"] != "" and _adding:
		view["lines"].append("If your browser shows a different account, choose \"Use another account\" there." if _adding_name != "" else "In your browser, choose \"Use another account\".")
	# Someone who is signed in can always go back.
	if is_authenticated():
		view["cancel"] = true
	return view


## The kept session is only a promise until the service accepts it. One cheap call checks it; a
## rejection shows the sign-in page with the reason instead of failing on the first real page.
func _validate_restored() -> void:
	CrashChoice.follow_account(payload(call_host("get_user_settings")))
	profile = payload(call_host("get_profile"))
	if is_authenticated():
		return
	if login_error == "":
		login_error = "Your session expired; sign in again"
	login_state_changed.emit(0, login_error)


## Signs out here and ends the kept session. Nothing about the account stays on screen or in memory.
func sign_out() -> void:
	var host := _host()
	if host != null and host.has_method("logout"):
		host.logout()
	_reset_account()
	invalidate_library()
	if LabPolicy.shared_computer():
		forget_account_memory()
	signed_out.emit()
	login_state_changed.emit(0, "")


func _reset_account() -> void:
	profile = {}
	_adding = false
	_adding_name = ""
	login_error = ""
	login_url = ""
	login_code = ""
	login_verification_url = ""
	login_expires_in = 0
	login_notice = ""
	browser_opened = false
	login_state = 0
	_relogin_noted = false
	_set_account_step("")
	_friends_loaded = false
	_friend_names = {}


## Shared computer: drops everything the last account left in memory or on disk here, so nothing about
## it is shown to, or reused for, the next person. The game list and pictures are public and stay.
func forget_account_memory(keep_pending_link: bool = false) -> void:
	# These display caches can also contain titles and owners from a private library.
	_titles = {}
	_owners = {}
	_library = {}
	invalidate_library()
	_library_live = false
	_library_saved_at = 0
	_free_games = {}
	_managed = {}
	_purchase_keys = {}
	_purchase_flight = {}
	_friend_names = {}
	_friends_loaded = false
	_friends_fetched_ms = 0
	if not keep_pending_link:
		pending_uri = ""
	forget_library_cache()


## What the person or an agent may see about the session. The token never appears here.
## A JSON null must read as empty, not as the word "<null>".
static func text_of(value: Variant) -> String:
	if value == null:
		return ""
	var text := str(value).strip_edges()
	# The host turns a JSON null into this word before the launcher sees it.
	return "" if text == "<null>" else text


## What the Profile page shows: only what a person recognises, never raw fields or tokens.
func profile_rows() -> Array:
	var rows: Array = []
	var username := text_of(profile.get("username", ""))
	if not username.is_empty():
		rows.append(["Username", username])
	var shown := text_of(profile.get("display_name", ""))
	rows.append(["Display name", shown if not shown.is_empty() else "Not set"])
	var uid := text_of(profile.get("uid", ""))
	if not uid.is_empty():
		rows.append(["Account ID", uid])
	return rows


func status() -> Dictionary:
	var signed_in := is_authenticated()
	var info := {}
	var host := _host()
	if host != null and host.has_method("get_login_info"):
		info = host.get_login_info()
	var out := {
		"signed_in": signed_in,
		"state": login_state,
		"username": text_of(profile.get("username", "")) if signed_in else "",
		"display_name": text_of(profile.get("display_name", "")) if signed_in else "",
		"uid": text_of(profile.get("uid", "")) if signed_in else "",
		"error": login_error,
		"stored_by_os": bool(info.get("stored_by_os", false)),
	}
	if account_step != "":
		out["account_step"] = {"message": account_step, "url": ACCOUNT_STEP_URL}
	if not signed_in and login_url != "":
		out["login"] = {"url": login_url, "code": login_code, "verification_url": login_verification_url, "expires_in": login_expires_in, "browser_opened": browser_opened, "notice": login_notice}
	return out


func session_expired(result: Dictionary) -> bool:
	var err = result.get("error", {})
	var code := 0
	var message := ""
	if err is Dictionary:
		code = int(err.get("code", 0))
		message = str(err.get("message", ""))
	else:
		code = int(result.get("code", 0))
		message = str(err)
	if code == 4017 or code == 4018:
		return true
	var lower := message.to_lower()
	return lower.find("sign in again") >= 0 or lower.find("too old to refresh") >= 0


func note_session_expired(result: Dictionary) -> bool:
	if not session_expired(result):
		return false
	if _relogin_noted:
		return true
	_relogin_noted = true
	login_error = "Your session expired; sign in again"
	login_state_changed.emit(0, login_error)
	return true


func offline_notice() -> String:
	if library_is_live() or _library_saved_at <= 0 or account_step != "":
		return ""
	var when := Time.get_datetime_string_from_unix_time(_library_saved_at, true)
	return Locale.say("Offline, showing library from {0}", [when])


func game_title(game_uid: String) -> String:
	var uid := game_uid.strip_edges()
	if uid == "":
		return ""
	if _titles.has(uid):
		return str(_titles[uid])
	for row in _rows(library(), ["library", "games"]):
		if row is Dictionary and str(row.get("game_uid", row.get("uid", ""))) == uid:
			var title := str(row.get("name", "")).strip_edges()
			if title != "" and title != uid:
				_titles[uid] = title
				return title
	var body := overview(uid)
	var name := overview_text(body, ["name"])
	if name != "" and name != uid:
		_titles[uid] = name
		return name
	return ""


func display_name(title: String, uid: String) -> String:
	var name := title.strip_edges()
	if name == "" or name == uid:
		return "This game"
	return name


func top_up_min_cents() -> int:
	return _top_up_min


func top_up_max_cents() -> int:
	return _top_up_max


func load_payment_options() -> void:
	if ui_preview:
		return
	var body := payload(call_host("get_payment_options"))
	if not ok(body):
		return
	var card = body.get("card", body)
	if card is Dictionary:
		apply_payment_options(card)


func apply_payment_options(body: Dictionary) -> void:
	var minimum := int(body.get("min_cents", _top_up_min))
	var maximum := int(body.get("max_cents", _top_up_max))
	var bps := int(body.get("fee_bps", body.get("card_fee_bps", _fee_bps)))
	var fixed := int(body.get("fee_fixed_cents", _fee_fixed))
	if minimum > 0 and maximum >= minimum:
		_top_up_min = minimum
		_top_up_max = maximum
	if bps >= 0 and bps < 10000:
		_fee_bps = bps
	if fixed >= 0:
		_fee_fixed = fixed


func card_fee_cents(amount_cents: int, bps: int = -1, fixed_cents: int = -1) -> int:
	if amount_cents <= 0:
		return 0
	var rate := _fee_bps if bps < 0 else bps
	var fixed := _fee_fixed if fixed_cents < 0 else fixed_cents
	if rate >= 10000:
		return 0
	var num := (amount_cents + fixed) * 10000
	var den := 10000 - rate
	if den <= 0:
		return 0
	var total := int((num + den - 1) / den)
	return total - amount_cents


func card_charge_cents(amount_cents: int, bps: int = -1, fixed_cents: int = -1) -> int:
	if amount_cents <= 0:
		return 0
	return amount_cents + card_fee_cents(amount_cents, bps, fixed_cents)


func card_checkout_text(amount_cents: int) -> String:
	var fee := card_fee_cents(amount_cents)
	var charged := amount_cents + fee
	return Locale.say("Card charge {0} + processing fee {1} = {2}", [format_cents(amount_cents), format_cents(fee), format_cents(charged)])


func top_up_refusal() -> String:
	return Locale.say("Card top-ups must be between {0} and {1}", [format_cents(_top_up_min), format_cents(_top_up_max)])


func wallet_summary(body: Dictionary) -> PackedStringArray:
	var balance := int(body.get("balance_cents", 0))
	var credit := int(body.get("credit_cents", body.get("credit_balance_cents", 0)))
	var available := balance - credit
	if body.has("available_cents"):
		available = int(body.get("available_cents", available))
	if available < 0:
		available = 0
	return PackedStringArray([
		Locale.say("Available {0}", [format_cents(available)]),
		Locale.say("Credit {0}", [format_cents(credit)]),
		"Refunds go to your account balance.",
	])


func top_up_poll_action(polls: int, settled: bool) -> String:
	if settled:
		return "done"
	if polls > 40:
		return "wait"
	return "poll"


func playing_from(body: Dictionary) -> Array:
	var explicit := _rows(body, ["playing"])
	if not explicit.is_empty():
		return explicit
	var out: Array = []
	for row in _rows(body, ["friends"]):
		if not (row is Dictionary):
			continue
		var game_name := str(row.get("game_name", "")).strip_edges()
		var presence = row.get("presence", {})
		if game_name == "" and presence is Dictionary:
			var game = presence.get("game", {})
			if game is Dictionary:
				game_name = str(game.get("name", "")).strip_edges()
			if game_name == "":
				game_name = str(presence.get("game_name", "")).strip_edges()
		if game_name == "":
			continue
		out.append({
			"username": str(row.get("username", row.get("name", ""))),
			"game_name": game_name,
		})
	return out


func friend_action_status(result: Dictionary, accept: bool) -> String:
	if ok(result):
		return "Accepted" if accept else "Declined"
	return error_text(result)


func enable_ui_preview() -> void:
	if _preview == null:
		var loaded = load("res://scripts/ui_preview_data.gd")
		if loaded == null:
			return
		_preview = loaded.new()
	ui_preview = true
	preview_signed_in = true
	preview_library_mode = "full"
	profile = _preview.profile()


func ui_preview_active() -> bool:
	return ui_preview


func preview_banner() -> String:
	if not ui_preview or _preview == null:
		return ""
	return str(_preview.banner())


func preview_chat_line() -> String:
	if not ui_preview or _preview == null:
		return ""
	return str(_preview.chat_line())


func preview_id(key: String) -> String:
	if not ui_preview or _preview == null:
		return ""
	return str(_preview.id(key))


func preview_title(key: String) -> String:
	if not ui_preview or _preview == null:
		return ""
	return str(_preview.title(key))


func preview_installed_build() -> String:
	if not ui_preview or _preview == null:
		return ""
	return str(_preview.installed_build())


func preview_uninstall_detail() -> String:
	if not ui_preview or _preview == null:
		return ""
	return str(_preview.uninstall_detail())


func use_preview_profile() -> void:
	if not ui_preview or _preview == null:
		return
	profile = _preview.profile()


func _apply_preview_library() -> Dictionary:
	if _preview == null:
		return {}
	var body: Dictionary = _preview.library(preview_library_mode)
	if preview_library_mode == "error":
		_library_fresh = false
		_library_live = false
		_library = {}
		return body
	_library = body
	_library_fresh = true
	_library_live = preview_library_mode != "offline"
	if preview_library_mode == "offline":
		_library_saved_at = int(Time.get_unix_time_from_system()) - 3600
	else:
		_library_saved_at = 0
	_index_owners(_library)
	return _library


func _note_friends(body: Dictionary) -> void:
	_friend_names.clear()
	for row in _rows(body, ["friends"]):
		if row is Dictionary:
			var name := str(row.get("username", row.get("name", ""))).strip_edges().to_lower()
			if name != "":
				_friend_names[name] = true
	_friends_loaded = true
	_friends_fetched_ms = Time.get_ticks_msec()

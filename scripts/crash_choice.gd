extends RefCounted
## Whether the crash window may open after a crash of the launcher. Off until the person says yes.
## The engine writes a crash file in any case. Without a yes the launcher deletes it at the next start and
## opens nothing. Nothing is sent until the person presses Send in the crash window.

const Brand := preload("res://scripts/brand.gd")
const LabPolicy := preload("res://scripts/lab_policy.gd")

const TEXT := "If the launcher crashes, open a window where I decide whether to send a crash report"
const SHARED := "Off on a shared computer, because the next person would see the report."
const RESTRICTED := "Off for this account, because your class has no confirmation that you are 18 or older. Ask your teacher."
const FAILED := "Could not save. Check folder permissions and select the box again."
const ENABLED := "application/crash_reporter/enabled"

static var _path := ""


## An empty directory records the yes, like the shared-computer choice.
static func _marker() -> String:
	return _path if not _path.is_empty() else OS.get_user_data_dir().path_join("crash-reports")


## Test seam: keep the answer elsewhere. Empty goes back to the real place.
static func use_for_tests(path: String) -> void:
	_path = path


## Blazium Games says this for a student account without a confirmation of age. The person's own answer
## stays as it is. Kept until the service says otherwise, because the launcher starts before it can ask.
static func _restriction() -> String:
	return _marker() + "-restricted"


static func restricted() -> bool:
	return DirAccess.dir_exists_absolute(_restriction())


## Takes the settings of the signed-in account. Crash reports carry no account, so the service cannot hold
## back those of a restricted one itself. Without a clear answer the last one stays.
static func follow_account(settings: Dictionary) -> void:
	var value: Variant = settings.get("telemetry_restricted")
	if typeof(value) != TYPE_BOOL or value == restricted():
		return
	if value:
		DirAccess.make_dir_recursive_absolute(_restriction())
	else:
		DirAccess.remove_absolute(_restriction())
	_apply()


static func allowed() -> bool:
	return not LabPolicy.shared_computer() and not restricted() and DirAccess.dir_exists_absolute(_marker())


## Returns whether the answer was saved. A no also deletes the crash files that wait on this computer.
static func choose(yes: bool) -> bool:
	if yes and restricted():
		return false
	yes = yes and not LabPolicy.shared_computer()
	var saved := DirAccess.dir_exists_absolute(_marker())
	if yes and not saved:
		DirAccess.make_dir_recursive_absolute(_marker())
	elif not yes and saved:
		DirAccess.remove_absolute(_marker())
	_apply()
	return DirAccess.dir_exists_absolute(_marker()) == yes


## Call once at the start: opens the crash window for a crash of the last run, or deletes its file.
static func at_start() -> void:
	if LabPolicy.shared_computer():
		choose(false)
		return
	_apply()
	if allowed() and CrashReporter.has_pending_reports():
		CrashReporter.launch_reporter()


static func _apply() -> void:
	var yes := allowed()
	ProjectSettings.set_setting(ENABLED, yes)
	# Newer engines ask for this answer too, and then write no crash file without it.
	if Engine.has_singleton("Analytics"):
		var analytics := Engine.get_singleton("Analytics")
		if analytics.has_method("set_category_consent"):
			analytics.call("set_category_consent", "crashes", yes)
	if not yes:
		for report: Dictionary in CrashReporter.get_pending_reports():
			CrashReporter.discard_report(str(report.get("id", "")))


static func option(width: int = 0) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var check := CheckBox.new()
	check.name = "CrashReports"
	check.text = TEXT
	check.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	check.custom_minimum_size = Vector2(width, 0)
	box.add_child(check)
	var hint := Brand.label("", "Muted")
	hint.name = "CrashReportsHint"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(width, 0)
	box.add_child(hint)
	refresh(box)
	check.toggled.connect(func (yes: bool) -> void:
		var saved := choose(yes)
		refresh(box)
		if not saved:
			hint.text = FAILED
			hint.visible = true
	)
	return box


static func refresh(box: VBoxContainer) -> void:
	var check: CheckBox = box.get_node("CrashReports")
	var hint: Label = box.get_node("CrashReportsHint")
	check.set_pressed_no_signal(allowed())
	check.disabled = LabPolicy.shared_computer() or restricted()
	hint.text = SHARED if LabPolicy.shared_computer() else RESTRICTED if restricted() else ""
	hint.visible = check.disabled

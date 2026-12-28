; BlaziumLauncher.
; App folder: {autopf}\Blazium\Games. Shared tools live in {autopf}\Blazium.
; Ships chauffeur and, when missing, blazium-cli into the shared root.
; crash_reporter.exe is installed next to BlaziumLauncher.exe.
; Does not delete BlaziumHub's Engine folder.
;
; /NOCLI does not register blazium://. That is how BlaziumHub installs this app
; without replacing its own handler.
; /INSTALLHUB downloads BlaziumHub from https://cdn.blazium.app/hub/hub.json.
; This setup runs elevated, so it only starts a hub setup that was downloaded into
; {tmp} against a pinned sha256 and then checked by select_hub.ps1.
; /LAUNCH starts the launcher after the install. The launcher's own update passes it, because
; older versions close themselves and may be gone before this setup looks for them. A silent
; install without it starts the launcher only when this setup had to close it. A setup that fails
; starts the old launcher again in both cases.
;
; The wizard always says what it is doing. The Hub download has its own page with a
; progress bar and a Cancel button, every later step sets the status line, and the
; last page lists what was installed and what was skipped. Nothing waits on a hidden
; process: the launcher is started with no wait after the install.
;
; Exit codes (Inno Setup's): 0 installed, 5 cancelled by the user, 7 a silent
; /INSTALLHUB could not download or verify the Hub, so nothing was installed.
; A silent Hub setup that fails after the files were copied is only logged. Use /LOG.

#define MyAppName "BlaziumLauncher"
#ifndef MyAppVersion
  #define MyAppVersion "0.1.0"
#endif
#define MyAppPublisher "Blazium Games"
#define MyAppURL "https://blazium.games"
#define MyAppExeName "BlaziumLauncher.exe"
#ifndef MyAppSourceDir
  #define MyAppSourceDir "..\..\export"
#endif

[Setup]
AppId={{B1A21E00-6A4E-4C3A-9F10-6A7E1A0C4D21}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
DefaultDirName={autopf}\Blazium\Games
DefaultGroupName=Blazium
OutputDir=Output
OutputBaseFilename=BlaziumLauncher-Setup-{#MyAppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
ChangesAssociations=yes
ChangesEnvironment=yes
UninstallDisplayIcon={app}\{#MyAppExeName}
CloseApplications=yes
; Always write a log, even without /LOG. It goes to %TEMP% as Setup Log <date> #<n>.txt and a copy is kept in {app}\logs.
SetupLogging=yes
UninstallLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "addpath"; Description: "Add the Blazium tools folder to the system PATH, so blazium-cli and chauffeur work in any terminal"; GroupDescription: "Command line tools:"
Name: "installhub"; Description: "Download and install BlaziumHub into the shared Blazium folder"; GroupDescription: "Optional tools:"; Flags: unchecked

[Files]
Source: "{#MyAppSourceDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSourceDir}\crash_reporter.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSourceDir}\chauffeur.exe"; DestDir: "{autopf}\Blazium"; Flags: ignoreversion
; The shared copy is refreshed on every install so a stale blazium-cli cannot outlive the launcher that needs it.
; When BlaziumHub owns the shared folder, its copy is left alone.
Source: "{#MyAppSourceDir}\blazium-cli.exe"; DestDir: "{autopf}\Blazium"; Flags: ignoreversion uninsneveruninstall; Check: RefreshSharedCli
Source: "{#MyAppSourceDir}\blazium-cli.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "games.cmd"; DestDir: "{autopf}\Blazium"; Flags: ignoreversion uninsneveruninstall
; License texts. The launcher is MIT. The engine in BlaziumLauncher.exe is MIT with third-party notices.
Source: "..\..\LICENSE"; DestDir: "{app}\licenses"; DestName: "LAUNCHER_LICENSE.txt"; Flags: ignoreversion
Source: "..\notices\NOTICE.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\notices\ENGINE_LICENSE.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\notices\ENGINE_COPYRIGHT.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion
; {app} can be any folder passed with /DIR. The elevated setup runs this script, so it
; is unpacked into {tmp}, which only administrators can write to, by ExtractTemporaryFile.
; It is needed before any file is copied, which is why it is marked dontcopy.
Source: "select_hub.ps1"; DestDir: "{tmp}"; Flags: dontcopy

[InstallDelete]
Type: files; Name: "{app}\select_hub.ps1"

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent runasoriginaluser
; A repair or upgrade closes a running launcher so its files can be replaced. Start it again, in
; silent runs too, so the player is not left without it. Not skipifsilent: that is the point.
; A second start from the entry above is harmless; the launcher allows one instance.
Filename: "{app}\{#MyAppExeName}"; Flags: nowait runasoriginaluser; Check: StartLauncherAfterwards

[Code]
const
  EnvironmentKey = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';
  ProtocolOwnerKey = 'SOFTWARE\BlaziumLauncher';

var
  LauncherRunning: Boolean;
  LaunchParam: Boolean;
  FilesInstalled: Boolean;
  SkipProtocol: Boolean;
  CliWasPresent: Boolean;
  HubParam: Boolean;
  HubPage: TDownloadWizardPage;
  HubSetupPath, HubVersion, HubSummary: String;

function SharedRoot: String;
begin
  Result := ExpandConstant('{autopf}\Blazium');
end;

function FileOnPath(FileName: String): Boolean;
var
  Path, Dir: String;
  P: Integer;
begin
  Result := False;
  Path := GetEnv('PATH');
  while Path <> '' do
  begin
    P := Pos(';', Path);
    if P > 0 then
    begin
      Dir := Copy(Path, 1, P - 1);
      Path := Copy(Path, P + 1, Length(Path));
    end
    else
    begin
      Dir := Path;
      Path := '';
    end;
    if (Dir <> '') and FileExists(AddBackslash(Dir) + FileName) then
    begin
      Result := True;
      exit;
    end;
  end;
end;

function CliDirFrom(Root: String): String;
begin
  Result := '';
  if Root = '' then
    exit;
  if FileExists(AddBackslash(Root) + 'blazium-cli.exe') then
    Result := Root
  else if FileExists(AddBackslash(Root) + 'bin\blazium-cli.exe') then
    Result := AddBackslash(Root) + 'bin';
end;

function HubCliDir: String;
var
  Root: String;
begin
  Result := '';
  if RegQueryStringValue(HKLM, EnvironmentKey, 'BLAZIUM', Root) then
    Result := CliDirFrom(Root);
  if Result <> '' then
    exit;
  Result := CliDirFrom(SharedRoot);
end;

function CliAlreadyInstalled: Boolean;
begin
  Result := FileOnPath('blazium-cli.exe') or (HubCliDir <> '') or RegKeyExists(HKLM, 'SOFTWARE\Blazium\Hub');
end;

function NeedsAddPath(Path: string): Boolean;
var
  OrigPath: string;
begin
  if not RegQueryStringValue(HKLM, EnvironmentKey, 'Path', OrigPath) then
  begin
    Result := True;
    exit;
  end;
  Result := Pos(';' + Uppercase(Path) + ';', ';' + Uppercase(OrigPath) + ';') = 0;
end;

procedure EnvAddPath(Path: string);
var
  Paths: string;
begin
  if not NeedsAddPath(Path) then
    exit;
  if not RegQueryStringValue(HKLM, EnvironmentKey, 'Path', Paths) then
    Paths := '';
  if Paths <> '' then
    Paths := Paths + ';' + Path
  else
    Paths := Path;
  RegWriteExpandStringValue(HKLM, EnvironmentKey, 'Path', Paths);
end;

procedure EnvRemovePath(Path: string);
var
  Paths: string;
  P: Integer;
begin
  if not RegQueryStringValue(HKLM, EnvironmentKey, 'Path', Paths) then
    exit;
  P := Pos(';' + Uppercase(Path) + ';', ';' + Uppercase(Paths) + ';');
  if P = 0 then
    exit;
  Delete(Paths, P, Length(Path) + 1);
  while (Length(Paths) > 0) and (Paths[1] = ';') do
    Delete(Paths, 1, 1);
  while (Length(Paths) > 0) and (Paths[Length(Paths)] = ';') do
    Delete(Paths, Length(Paths), 1);
  RegWriteExpandStringValue(HKLM, EnvironmentKey, 'Path', Paths);
end;

function SaveText(const Path, Contents: String): Boolean;
begin
  Result := SaveStringToFile(Path, Contents, False);
end;

procedure NotifyHubFailure(const Detail: String);
begin
  Log(Detail);
  SuppressibleMsgBox('BlaziumHub could not be installed. ' + Detail, mbError, MB_OK, IDOK);
end;

function HubInstalledIn(Root: String): Boolean;
begin
  Result := FileExists(AddBackslash(Root) + 'Hub\BlaziumHub.exe') or
            FileExists(AddBackslash(Root) + 'Engine\BlaziumHub.exe');
end;

// True when this setup should write the shared blazium-cli: BlaziumHub, when present, manages that copy itself.
function RefreshSharedCli: Boolean;
begin
  Result := not HubInstalledIn(SharedRoot);
end;

procedure SetStatus(const Line: String);
begin
  Log(Line);
  WizardForm.StatusLabel.Caption := Line;
  WizardForm.FilenameLabel.Caption := '';
  WizardForm.Update;
end;

function OnHubProgress(const Url, FileName: String; const Progress, ProgressMax: Int64): Boolean;
begin
  if ProgressMax > 0 then
    HubPage.SetText('Downloading BlaziumHub ' + HubVersion + '. Please keep this window open.',
      IntToStr(Progress div 1048576) + ' MB of ' + IntToStr(ProgressMax div 1048576) + ' MB. Select Cancel to skip it.')
  else
    HubPage.SetText('Downloading BlaziumHub ' + HubVersion + '. Please keep this window open.',
      IntToStr(Progress div 1048576) + ' MB downloaded. Select Cancel to skip it.');
  Result := True;
end;

// The launcher is an engine app. Windows Restart Manager asks it to end the session, which
// it ignores, and the upgrade then waits 30 seconds and fails. Ask it to close the way the
// window's X does, and end it only when it has no window or does not answer in 15 seconds.
// The command exits 10 when it found a launcher in {app}, so setup knows to start it again.
const
  LauncherFoundExit = 10;

function StartLauncherAfterwards: Boolean;
begin
  Result := LauncherRunning or LaunchParam;
end;

function StopRunningLauncher: Boolean;
var
  Dir, Command: String;
  ResultCode: Integer;
begin
  Dir := ExpandConstant('{app}');
  StringChangeEx(Dir, '''', '''''', True);
  Command := '$d = ''' + Dir + '\''; $p = @(Get-Process BlaziumLauncher -ErrorAction SilentlyContinue | ' +
    'Where-Object { $_.Path -and $_.Path.StartsWith($d, [StringComparison]::OrdinalIgnoreCase) }); ' +
    '$p | ForEach-Object { if (-not $_.CloseMainWindow() -or -not $_.WaitForExit(15000)) { $_.Kill() } }; ' +
    'if ($p.Count -gt 0) { exit ' + IntToStr(LauncherFoundExit) + ' }';
  Log('Closing BlaziumLauncher if it is running');
  ResultCode := 0;
  Result := Exec('powershell.exe', '-NoProfile -ExecutionPolicy Bypass -Command "' + Command + '"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode)
    and (ResultCode = LauncherFoundExit);
  Log('BlaziumLauncher was running: ' + IntToStr(Ord(Result)));
end;

// Runs select_hub.ps1 for one phase. The call pumps messages, so the wizard stays alive.
function RunHubScript(const Phase, Extra: String): Boolean;
var
  ResultCode: Integer;
begin
  Result := Exec('powershell.exe',
    '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{tmp}\select_hub.ps1') + '" -Phase ' + Phase +
    ' -OutFile "' + ExpandConstant('{tmp}\BlaziumHub-Setup.exe') + '"' +
    ' -VersionFile "' + ExpandConstant('{tmp}\hub.version') + '"' +
    ' -FloorFile "' + AddBackslash(SharedRoot) + 'hub.version"' + Extra,
    '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0);
end;

// One try: check the manifest, download with a progress bar, verify. Detail says what failed.
function TryDownloadHub(var Detail: String): Boolean;
var
  Plan: TStringList;
  PlanPath, SetupPath, Url, Sha: String;
begin
  Result := False;
  Detail := '';
  PlanPath := ExpandConstant('{tmp}\hub-plan.txt');
  SetupPath := ExpandConstant('{tmp}\BlaziumHub-Setup.exe');
  DeleteFile(PlanPath);
  DeleteFile(SetupPath);
  try
    ExtractTemporaryFile('select_hub.ps1');
  except
    Detail := 'select_hub.ps1 is missing from this setup.';
    exit;
  end;

  HubPage.Clear;
  HubPage.SetText('Checking the latest BlaziumHub release.', 'Contacting cdn.blazium.app. This takes a few seconds.');
  HubPage.ProgressBar.Style := npbstMarquee;
  HubPage.Show;
  try
    if not RunHubScript('Plan', ' -PlanFile "' + PlanPath + '"') or not FileExists(PlanPath) then
    begin
      Detail := 'The BlaziumHub release information could not be read or did not pass the safety checks.';
      exit;
    end;
    Plan := TStringList.Create;
    try
      Plan.LoadFromFile(PlanPath);
      if Plan.Count < 3 then
      begin
        Detail := 'The BlaziumHub release information was incomplete.';
        exit;
      end;
      HubVersion := Trim(Plan[0]);
      Url := Trim(Plan[1]);
      Sha := Trim(Plan[2]);
    finally
      Plan.Free;
    end;

    HubPage.Clear;
    HubPage.ProgressBar.Style := npbstNormal;
    HubPage.Add(Url, 'BlaziumHub-Setup.exe', Sha);
    HubPage.SetText('Downloading BlaziumHub ' + HubVersion + '. Please keep this window open.', 'Starting the download.');
    try
      HubPage.Download;
    except
      if HubPage.AbortedByUser then
        Detail := 'The download was cancelled.'
      else
        Detail := 'The download failed: ' + GetExceptionMessage;
      exit;
    end;

    HubPage.SetText('Checking the BlaziumHub download.', 'Verifying the publisher signature.');
    HubPage.ProgressBar.Style := npbstMarquee;
    if not RunHubScript('Verify', ' -Sha256 "' + Sha + '" -Version "' + HubVersion + '"') then
    begin
      Detail := 'The download did not pass the publisher and checksum checks.';
      exit;
    end;
    Result := True;
  finally
    HubPage.Hide;
  end;
end;

// Retry or skip. Returns True when HubSetupPath is ready.
function PrepareHub(var Detail: String): Boolean;
var
  Again: Boolean;
begin
  Result := False;
  repeat
    Again := False;
    if TryDownloadHub(Detail) then
    begin
      Result := True;
      HubSetupPath := ExpandConstant('{tmp}\BlaziumHub-Setup.exe');
    end
    else
    begin
      Log('BlaziumHub download failed: ' + Detail);
      if not WizardSilent and (Pos('cancelled', Detail) = 0) then
        Again := SuppressibleMsgBox('BlaziumHub could not be downloaded.' + #13#10#13#10 + Detail + #13#10#13#10 +
          'Select Retry to try again, or Cancel to install the launcher without BlaziumHub.',
          mbError, MB_RETRYCANCEL, IDCANCEL) = IDRETRY;
    end;
  until not Again;
end;

procedure InstallHubNow;
var
  Args: String;
  ResultCode: Integer;
begin
  if (HubSetupPath = '') or not FileExists(HubSetupPath) then
  begin
    HubSummary := 'BlaziumHub was not installed.';
    exit;
  end;
  SetStatus('Installing BlaziumHub ' + HubVersion + '. This can take a minute. Please do not close this window.');
  WizardForm.ProgressGauge.Style := npbstMarquee;
  Args := '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR="' + SharedRoot + '"';
  Log('Running BlaziumHub setup ' + HubSetupPath);
  ResultCode := 1;
  if Exec(HubSetupPath, Args, '', SW_SHOW, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
  begin
    ForceDirectories(SharedRoot);
    CopyFile(ExpandConstant('{tmp}\hub.version'), AddBackslash(SharedRoot) + 'hub.version', False);
    HubSummary := 'BlaziumHub ' + HubVersion + ' was installed.';
  end
  else
  begin
    HubSummary := 'BlaziumHub setup failed (exit code ' + IntToStr(ResultCode) + '). It was not installed.';
    NotifyHubFailure('BlaziumHub setup exit=' + IntToStr(ResultCode));
  end;
  WizardForm.ProgressGauge.Style := npbstNormal;
  Log('BlaziumHub setup exit=' + IntToStr(ResultCode));
end;

procedure InitializeWizard;
begin
  HubPage := CreateDownloadPage('Installing BlaziumHub',
    'Setup is getting BlaziumHub. Please keep this window open.', @OnHubProgress);
  HubPage.ShowBaseNameInsteadOfUrl := True;
  if HubParam then
    WizardSelectTasks('installhub');
end;

function InitializeSetup: Boolean;
var
  I: Integer;
  Arg: String;
begin
  Result := True;
  LauncherRunning := False;
  LaunchParam := False;
  FilesInstalled := False;
  SkipProtocol := False;
  HubParam := False;
  HubSetupPath := '';
  HubSummary := '';
  CliWasPresent := CliAlreadyInstalled;
  Log('BlaziumLauncher setup {#MyAppVersion}');
  Log('Command line: ' + GetCmdTail);
  Log('Shared root: ' + SharedRoot + '; Hub present: ' + IntToStr(Ord(HubInstalledIn(SharedRoot))) + '; blazium-cli present: ' + IntToStr(Ord(CliWasPresent)));
  for I := 1 to ParamCount do
  begin
    Arg := Uppercase(ParamStr(I));
    if Arg = '/NOCLI' then
      SkipProtocol := True;
    if Arg = '/INSTALLHUB' then
      HubParam := True;
    if Arg = '/LAUNCH' then
      LaunchParam := True;
  end;
  Log('Options: /NOCLI=' + IntToStr(Ord(SkipProtocol)) + ' /INSTALLHUB=' + IntToStr(Ord(HubParam)) + ' /LAUNCH=' + IntToStr(Ord(LaunchParam)));
end;

// Runs before any file is copied, so a failed or cancelled download changes nothing.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Detail: String;
begin
  Result := '';
  Log('Step: prepare to install (silent=' + IntToStr(Ord(WizardSilent)) + ', install dir ' + ExpandConstant('{app}') + ')');
  LauncherRunning := StopRunningLauncher;
  if not (HubParam or WizardIsTaskSelected('installhub')) then
  begin
    Log('Step: BlaziumHub not requested');
    exit;
  end;
  Log('Step: BlaziumHub requested');
  if PrepareHub(Detail) then
  begin
    Log('Step: BlaziumHub ' + HubVersion + ' downloaded and verified');
    exit;
  end;
  if WizardSilent then
    Result := 'BlaziumHub could not be installed. ' + Detail
  else
    HubSummary := 'BlaziumHub was skipped. ' + Detail;
end;

// [Run] is skipped when the setup fails or is cancelled after it closed the launcher. Then start the
// launcher here. It compares its version with the one it expected and says that it was not updated.
// A second start is harmless; the launcher allows one instance.
procedure DeinitializeSetup;
var
  Launcher: String;
  ResultCode: Integer;
begin
  if FilesInstalled or not StartLauncherAfterwards then
    exit;
  try
    // Raises an exception when the setup stopped before the folder was chosen.
    Launcher := ExpandConstant('{app}\{#MyAppExeName}');
  except
    exit;
  end;
  if not FileExists(Launcher) then
    exit;
  Log('Step: not installed, starting the launcher again');
  ExecAsOriginalUser(Launcher, '', '', SW_SHOWNORMAL, ewNoWait, ResultCode);
end;

function ProtocolSummary: String;
begin
  if SkipProtocol then
    Result := 'blazium:// links are handled by another Blazium app (/NOCLI).'
  else if CliWasPresent then
    Result := 'blazium:// links stay with the Blazium tools that were already installed.'
  else
    Result := 'blazium:// links open BlaziumLauncher.';
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpFinished then
  begin
    WizardForm.FinishedLabel.Caption := WizardForm.FinishedLabel.Caption + #13#10#13#10 +
      'BlaziumLauncher {#MyAppVersion} is installed in ' + ExpandConstant('{app}') + '.' + #13#10 +
      ProtocolSummary;
    if HubSummary <> '' then
      WizardForm.FinishedLabel.Caption := WizardForm.FinishedLabel.Caption + #13#10 + HubSummary;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Existing: String;
  ResultCode: Integer;
  Already: Boolean;
begin
  if CurStep = ssInstall then
    Log('Step: copying files');
  if CurStep = ssDone then
  begin
    Log('Step: done. ' + ProtocolSummary + ' ' + HubSummary);
    ForceDirectories(ExpandConstant('{app}\logs'));
    CopyFile(ExpandConstant('{log}'), ExpandConstant('{app}\logs\setup-{#MyAppVersion}.log'), False);
    exit;
  end;
  if CurStep <> ssPostInstall then
    exit;
  FilesInstalled := True;
  Log('Step: post install');
  if HubSetupPath <> '' then
    InstallHubNow;
  SetStatus('Registering BlaziumLauncher with Windows.');
  Already := SkipProtocol or CliWasPresent;
  if not RegQueryStringValue(HKLM, EnvironmentKey, 'BLAZIUM', Existing) then
    RegWriteExpandStringValue(HKLM, EnvironmentKey, 'BLAZIUM', SharedRoot);
  if WizardIsTaskSelected('addpath') then
  begin
    EnvAddPath(SharedRoot);
    Log('Step: BLAZIUM=' + SharedRoot + ' and PATH checked');
  end
  else
    Log('Step: BLAZIUM=' + SharedRoot + '; PATH left alone (the addpath task was not selected)');
  SaveText(ExpandConstant('{app}\VERSION'), '{#MyAppVersion}');
  Log('Step: wrote ' + ExpandConstant('{app}\VERSION'));
  if Already then
    Log('Step: blazium:// handler left alone (/NOCLI or blazium-cli already present)')
  else
    Log('Step: registering the blazium:// handler');
  if not Already then
  begin
    RegWriteStringValue(HKLM, ProtocolOwnerKey, 'ProtocolOwner', '1');
    RegWriteStringValue(HKCR, 'blazium', '', 'URL:Blazium Protocol');
    RegWriteStringValue(HKCR, 'blazium', 'URL Protocol', '');
    RegWriteStringValue(HKCR, 'blazium\shell\open\command', '', '"' + ExpandConstant('{app}\{#MyAppExeName}') + '" "%1"');
  end;
  // No wait. The first start of an unsigned or unknown program can take a long time on a
  // machine that scans new files, and the installer must not sit silent behind it. When [Run]
  // starts the launcher right after this anyway, skip the one-shot
  // remote bootstrap here to avoid racing its mcp_token write.
  if not StartLauncherAfterwards then
  begin
    Log('Step: starting the launcher once, without waiting');
    SetStatus('Starting BlaziumLauncher once to create its local settings.');
    ExecAsOriginalUser(ExpandConstant('{app}\{#MyAppExeName}'), '--ensure-launcher-remote', '', SW_HIDE, ewNoWait, ResultCode);
  end;
end;

// An uninstall closes the launcher and does not start it again.
function InitializeUninstall: Boolean;
begin
  StopRunningLauncher;
  Result := True;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Command, Owner, CliPath: String;
  HubInstalled, CliExists, ChauffeurExists: Boolean;
begin
  if CurUninstallStep = usUninstall then
  begin
    DeleteFile(ExpandConstant('{app}\VERSION'));
    exit;
  end;
  if CurUninstallStep <> usPostUninstall then
    exit;
  HubInstalled := HubInstalledIn(SharedRoot);
  CliPath := AddBackslash(SharedRoot) + 'blazium-cli.exe';
  if not HubInstalled then
    DeleteFile(CliPath);
  CliExists := FileExists(CliPath);
  Log('Uninstall: Hub present=' + IntToStr(Ord(HubInstalled)) + ', blazium-cli kept=' + IntToStr(Ord(CliExists)));
  ChauffeurExists := FileExists(AddBackslash(SharedRoot) + 'chauffeur.exe');
  if not HubInstalled and not CliExists and not ChauffeurExists then
  begin
    EnvRemovePath(SharedRoot);
    RegDeleteValue(HKLM, EnvironmentKey, 'BLAZIUM');
  end;
  if RegQueryStringValue(HKCR, 'blazium\shell\open\command', '', Command) then
  begin
    if (Pos('BlaziumLauncher.exe', Command) > 0) and CliExists then
      RegWriteStringValue(HKCR, 'blazium\shell\open\command', '', '"' + CliPath + '" handle-uri "%1"')
    else if (Pos('BlaziumLauncher.exe', Command) > 0) and not CliExists then
      RegDeleteKeyIncludingSubkeys(HKCR, 'blazium');
  end;
  if RegQueryStringValue(HKLM, ProtocolOwnerKey, 'ProtocolOwner', Owner) or
     RegQueryStringValue(HKLM, 'SOFTWARE\Blazium Games', 'ProtocolOwner', Owner) then
  begin
    RegDeleteKeyIncludingSubkeys(HKLM, ProtocolOwnerKey);
    RegDeleteKeyIncludingSubkeys(HKLM, 'SOFTWARE\Blazium Games');
  end;
  DeleteFile(ExpandConstant('{userappdata}\blazium\launcher_remote.json'));
  DeleteFile(ExpandConstant('{commonappdata}\blazium\launcher_remote.json'));
  DeleteFile(AddBackslash(SharedRoot) + 'games.cmd');
end;

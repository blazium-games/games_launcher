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
;
; The wizard always says what it is doing. The Hub download has its own page with a
; progress bar and a Cancel button, every later step sets the status line, and the
; last page lists what was installed and what was skipped. Nothing waits on a hidden
; process: the launcher is started with no wait after the install.
;
; Exit codes (Inno Setup's): 0 installed, 5 cancelled by the user, 8 a silent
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

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "installhub"; Description: "Download and install BlaziumHub into the shared Blazium folder"; GroupDescription: "Optional tools:"; Flags: unchecked

[Files]
Source: "{#MyAppSourceDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSourceDir}\crash_reporter.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSourceDir}\chauffeur.exe"; DestDir: "{autopf}\Blazium"; Flags: ignoreversion
Source: "{#MyAppSourceDir}\blazium-cli.exe"; DestDir: "{autopf}\Blazium"; Flags: ignoreversion onlyifdoesntexist uninsneveruninstall
Source: "{#MyAppSourceDir}\blazium-cli.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "games.cmd"; DestDir: "{autopf}\Blazium"; Flags: ignoreversion uninsneveruninstall
; License texts. The launcher is MIT. The engine in BlaziumLauncher.exe is MIT with third-party notices.
Source: "..\..\LICENSE"; DestDir: "{app}\licenses"; DestName: "LAUNCHER_LICENSE.txt"; Flags: ignoreversion
Source: "..\notices\NOTICE.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\notices\ENGINE_LICENSE.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "..\notices\ENGINE_COPYRIGHT.txt"; DestDir: "{app}\licenses"; Flags: ignoreversion
; {app} can be any folder passed with /DIR. The elevated setup runs this script,
; so it goes to {tmp}, which only administrators can write to.
Source: "select_hub.ps1"; DestDir: "{tmp}"; Flags: ignoreversion deleteafterinstall

[InstallDelete]
Type: files; Name: "{app}\select_hub.ps1"

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent runasoriginaluser

[Code]
const
  EnvironmentKey = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';
  ProtocolOwnerKey = 'SOFTWARE\BlaziumLauncher';

var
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
  if not FileExists(ExpandConstant('{tmp}\select_hub.ps1')) then
  begin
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
  SkipProtocol := False;
  HubParam := False;
  HubSetupPath := '';
  HubSummary := '';
  CliWasPresent := CliAlreadyInstalled;
  for I := 1 to ParamCount do
  begin
    Arg := Uppercase(ParamStr(I));
    if Arg = '/NOCLI' then
      SkipProtocol := True;
    if Arg = '/INSTALLHUB' then
      HubParam := True;
  end;
end;

// Runs before any file is copied, so a failed or cancelled download changes nothing.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Detail: String;
begin
  Result := '';
  if not (HubParam or WizardIsTaskSelected('installhub')) then
    exit;
  if PrepareHub(Detail) then
    exit;
  if WizardSilent then
    Result := 'BlaziumHub could not be installed. ' + Detail
  else
    HubSummary := 'BlaziumHub was skipped. ' + Detail;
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
  if CurStep <> ssPostInstall then
    exit;
  if HubSetupPath <> '' then
    InstallHubNow;
  SetStatus('Registering BlaziumLauncher with Windows.');
  Already := SkipProtocol or CliWasPresent;
  if not RegQueryStringValue(HKLM, EnvironmentKey, 'BLAZIUM', Existing) then
    RegWriteExpandStringValue(HKLM, EnvironmentKey, 'BLAZIUM', SharedRoot);
  EnvAddPath(SharedRoot);
  SaveText(ExpandConstant('{app}\VERSION'), '{#MyAppVersion}');
  if not Already then
  begin
    RegWriteStringValue(HKLM, ProtocolOwnerKey, 'ProtocolOwner', '1');
    RegWriteStringValue(HKCR, 'blazium', '', 'URL:Blazium Protocol');
    RegWriteStringValue(HKCR, 'blazium', 'URL Protocol', '');
    RegWriteStringValue(HKCR, 'blazium\shell\open\command', '', '"' + ExpandConstant('{app}\{#MyAppExeName}') + '" "%1"');
  end;
  // No wait. The first start of an unsigned or unknown program can take a long time on a
  // machine that scans new files, and the installer must not sit silent behind it.
  SetStatus('Starting BlaziumLauncher once to create its local settings.');
  ExecAsOriginalUser(ExpandConstant('{app}\{#MyAppExeName}'), '--ensure-launcher-remote', '', SW_HIDE, ewNoWait, ResultCode);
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

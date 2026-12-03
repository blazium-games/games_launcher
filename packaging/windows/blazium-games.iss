; BlaziumLauncher.
; App folder: {autopf}\Blazium\Games. Shared tools live in {autopf}\Blazium.
; Ships chauffeur and, when missing, blazium-cli into the shared root.
; crash_reporter.exe is installed next to BlaziumLauncher.exe.
; Does not delete BlaziumHub's Engine folder.
;
; /NOCLI does not register blazium://. That is how BlaziumHub installs this app
; without replacing its own handler.
; /INSTALLHUB downloads BlaziumHub from https://cdn.blazium.app/hub/hub.json.
; This setup runs elevated, so it only starts a hub setup that select_hub.ps1
; downloaded into {tmp} and checked.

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

[Code]
const
  EnvironmentKey = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';
  ProtocolOwnerKey = 'SOFTWARE\BlaziumLauncher';

var
  SkipProtocol: Boolean;
  CliWasPresent: Boolean;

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

function HubSetupFromManifest: String;
var
  SetupPath, VersionPath, FloorPath, ScriptPath: String;
  ResultCode: Integer;
begin
  Result := '';
  SetupPath := ExpandConstant('{tmp}\BlaziumHub-Setup.exe');
  VersionPath := ExpandConstant('{tmp}\hub.version');
  FloorPath := ExpandConstant('{autopf}\Blazium\hub.version');
  ScriptPath := ExpandConstant('{tmp}\select_hub.ps1');
  if not FileExists(ScriptPath) then
  begin
    Log('select_hub.ps1 is missing');
    exit;
  end;
  if not Exec('powershell.exe',
    '-NoProfile -ExecutionPolicy Bypass -File "' + ScriptPath + '" -OutFile "' + SetupPath + '" -VersionFile "' + VersionPath + '" -FloorFile "' + FloorPath + '"',
    '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    exit;
  if (ResultCode = 0) and FileExists(SetupPath) then
    Result := SetupPath;
end;

procedure InstallHubNow;
var
  Setup, Args, VersionPath, FloorPath: String;
  ResultCode: Integer;
begin
  Setup := HubSetupFromManifest;
  if (Setup = '') or not FileExists(Setup) then
  begin
    NotifyHubFailure('BlaziumHub setup was not found');
    exit;
  end;
  Args := '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR="' + SharedRoot + '"';
  Log('Running BlaziumHub setup ' + Setup);
  ResultCode := 1;
  if Exec(Setup, Args, '', SW_SHOW, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
  begin
    VersionPath := ExpandConstant('{tmp}\hub.version');
    FloorPath := ExpandConstant('{autopf}\Blazium\hub.version');
    if FileExists(VersionPath) then
    begin
      ForceDirectories(ExtractFilePath(FloorPath));
      FileCopy(VersionPath, FloorPath, False);
    end;
  end;
  Log('BlaziumHub setup exit=' + IntToStr(ResultCode));
  if ResultCode <> 0 then
    NotifyHubFailure('BlaziumHub setup exit=' + IntToStr(ResultCode));
end;

function InitializeSetup: Boolean;
var
  I: Integer;
  Arg: String;
begin
  Result := True;
  SkipProtocol := False;
  CliWasPresent := CliAlreadyInstalled;
  for I := 1 to ParamCount do
  begin
    Arg := Uppercase(ParamStr(I));
    if Arg = '/NOCLI' then
      SkipProtocol := True;
    if Arg = '/INSTALLHUB' then
      WizardSelectTasks('installhub');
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
  if WizardIsTaskSelected('installhub') then
    InstallHubNow;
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
  ExecAsOriginalUser(ExpandConstant('{app}\{#MyAppExeName}'), '--ensure-launcher-remote', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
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
  HubInstalled := FileExists(AddBackslash(SharedRoot) + 'Engine\BlaziumHub.exe');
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

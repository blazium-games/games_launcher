# Builds the Windows setup with stand-in programs and checks that the launcher is open again after an update,
# also when the setup fails after it closed the launcher. It installs into Program Files, so run it on a runner only.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path $env:RUNNER_TEMP "launcher-setup"
$source = Join-Path $work "export"
$app = Join-Path $env:ProgramFiles "BlaziumSetupTest"
New-Item -ItemType Directory -Force -Path $source | Out-Null

# The stand-in writes down each start. "stay" keeps it open like a launcher in use.
$code = @'
using System;
using System.IO;
class Stub {
    static void Main(string[] args) {
        File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "starts.log"), "start " + string.Join(" ", args) + "\n");
        if (args.Length > 0 && args[0] == "stay") System.Threading.Thread.Sleep(120000);
    }
}
'@
Add-Type -TypeDefinition $code -OutputAssembly (Join-Path $source "BlaziumLauncher.exe") -OutputType ConsoleApplication
foreach ($name in "crash_reporter.exe", "chauffeur.exe", "blazium-cli.exe") {
    Copy-Item (Join-Path $source "BlaziumLauncher.exe") (Join-Path $source $name)
}
& "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" /Q "/DMyAppVersion=9.9.9" "/DMyAppSourceDir=$source" "/O$work" "$root\packaging\windows\blazium-games.iss"
if ($LASTEXITCODE -ne 0) { throw "the setup does not compile" }

function Invoke-Setup {
    $list = "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/SP-", "/NOCLI", "/DIR=`"$app`"", "/LAUNCH", "/LOG=`"$work\setup.log`""
    $p = Start-Process (Join-Path $work "BlaziumLauncher-Setup-9.9.9.exe") -ArgumentList $list -PassThru -Wait
    Start-Sleep -Seconds 3
    return $p.ExitCode
}

function Assert-That($ok, $message) {
    if ($ok) { Write-Host "ok: $message"; return }
    Get-Content "$work\setup.log" -ErrorAction SilentlyContinue | Select-Object -Last 60
    throw $message
}

$log = Join-Path $app "starts.log"
Assert-That ((Invoke-Setup) -eq 0) "the setup installs"
Assert-That (@(Get-Content $log).Count -eq 1) "the launcher opens once after an update"

# A folder in the place of a file makes the setup fail while it copies, after it closed the launcher.
Remove-Item $log
Remove-Item (Join-Path $app "crash_reporter.exe")
New-Item -ItemType Directory -Path (Join-Path $app "crash_reporter.exe") | Out-Null
$running = Start-Process (Join-Path $app "BlaziumLauncher.exe") -ArgumentList "stay" -PassThru
Start-Sleep -Seconds 2
Assert-That ((Invoke-Setup) -ne 0) "the setup fails"
Assert-That ($running.HasExited) "the setup had closed the launcher"
Assert-That (@(Get-Content $log | Where-Object { $_.Trim() -eq "start" }).Count -eq 1) "the old launcher opens again once"

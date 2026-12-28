# Trial branch only. Starts the test launcher from its start file and takes pictures of the screen.
param([string]$Folder, [string]$Out)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
New-Item -ItemType Directory -Force $Out | Out-Null
function Save-Screen([string]$Name) {
    $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen(0, 0, 0, 0, $bmp.Size)
    $bmp.Save((Join-Path $Out "$Name.png")); $g.Dispose(); $bmp.Dispose()
}
function Get-Launchers { @(Get-Process BlaziumLauncher -ErrorAction SilentlyContinue) }
function Stop-Launchers { Get-Launchers | Stop-Process -Force; Start-Sleep 3 }
Get-Process | Where-Object { $_.MainWindowTitle -and $_.ProcessName -ne 'BlaziumLauncher' } | ForEach-Object { "Other window: $($_.ProcessName)" }

# 1. As the owner starts it.
& cmd.exe /c "`"$Folder\Start test.cmd`""
Start-Sleep 25
$n = (Get-Launchers).Count; "Running after the start file: $n"
Save-Screen "1-first-start"
if ($n -ne 1) { throw "the test launcher does not run" }

# 2. Beside another launcher that uses the usual port and its own folder.
$other = Join-Path $env:RUNNER_TEMP "other"
New-Item -ItemType Directory -Force "$other\roaming", "$other\local" | Out-Null
Stop-Launchers
$a, $l = $env:APPDATA, $env:LOCALAPPDATA
$env:APPDATA = "$other\roaming"; $env:LOCALAPPDATA = "$other\local"
$first = Start-Process "$Folder\BlaziumLauncher.exe" -WorkingDirectory $Folder -PassThru
$env:APPDATA = $a; $env:LOCALAPPDATA = $l
Start-Sleep 15
& cmd.exe /c "`"$Folder\Start test.cmd`""
Start-Sleep 20
$n = (Get-Launchers).Count; "Running side by side: $n"
if ($n -ne 2 -or $first.HasExited) { throw "the two launchers do not run side by side" }
Stop-Launchers

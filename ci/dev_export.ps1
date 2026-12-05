<#
Export a launcher for local testing with the same pinned engine CI uses.

ci/templates.lock.json names the games_module release and the digest of every binary.
This script downloads those assets (or reuses a folder that already holds them), lets
ci/templates_pin.py verify and run them, then starts the result with a throwaway profile
and checks that remote control answers on /v1/exec. A stale local engine submodule is the
usual reason a dev export lacks /v1/exec; the pinned engine never is.

  pwsh ci/dev_export.ps1                          # export to C:\bltest\dev\export
  pwsh ci/dev_export.ps1 -Out D:\scratch\export   # another folder
  pwsh ci/dev_export.ps1 -HostDir C:\bltest\tpli  # reuse downloaded assets, no network
  pwsh ci/dev_export.ps1 -SkipVerify              # export only

Downloading needs `gh` signed in with read access to blazium-games/games_module
(or GH_TOKEN set to a token that has it).
#>
[CmdletBinding()]
param(
    [string]$Out = 'C:\bltest\dev\export',
    [string]$HostDir = '',
    [string]$Cli = 'C:\Program Files\Blazium\blazium-cli.exe',
    [int]$Port = 39221,
    [switch]$SkipVerify
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$editor = 'blazium.windows.editor.x86_64.exe'
$template = 'blazium.windows.template_release.x86_64.exe'
$templateAlt = 'blazium.windows.template_release.x86_64.blazium.exe'
$pin = Join-Path $root 'ci\templates_pin.py'
$py = if (Get-Command python -ErrorAction SilentlyContinue) { 'python' } else { 'python3' }

$plan = @(& $py $pin plan --editor $editor --template $template --template-alt $templateAlt)
if ($LASTEXITCODE -ne 0 -or $plan.Count -lt 2) { throw 'ci/templates.lock.json pins no Windows editor and template.' }
$tag = $plan[0]
$assets = $plan[1..($plan.Count - 1)]
Write-Host "Pinned engine: $tag"

if (-not $HostDir) { $HostDir = Join-Path $root '.ci\host' }
$missing = @($assets | Where-Object { -not (Test-Path (Join-Path $HostDir $_)) })
if ($missing.Count -gt 0) {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw "gh is not installed and $HostDir lacks: $($missing -join ', ')" }
    New-Item -ItemType Directory -Force -Path $HostDir | Out-Null
    $patterns = @($missing | ForEach-Object { '--pattern'; $_ })
    & gh release download $tag --repo blazium-games/games_module --dir $HostDir --clobber @patterns
    if ($LASTEXITCODE -ne 0) { throw "gh could not download $tag from games_module" }
}

New-Item -ItemType Directory -Force -Path $Out | Out-Null
$exe = Join-Path $Out 'BlaziumLauncher.exe'
& $py $pin export --host-dir $HostDir --platform windows --editor $editor --template $template `
    --template-alt $templateAlt --preset 'Windows Desktop' --out $exe
if ($LASTEXITCODE -ne 0) { throw "export failed with exit code $LASTEXITCODE" }
Write-Host "Exported $exe"
if ($SkipVerify) { return }

# Start it with a profile of its own so a launcher you are signed in to is left alone.
$running = Get-Process BlaziumLauncher -ErrorAction SilentlyContinue
if ($running) { throw 'A BlaziumLauncher is running and holds port 39219. Close it first.' }
if (-not (Test-Path $Cli)) { throw "blazium-cli not found at $Cli (pass -Cli)" }

$profile = Join-Path ([IO.Path]::GetTempPath()) ("dev_export_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $profile | Out-Null
$oldAppData = $env:APPDATA
$env:APPDATA = $profile
$proc = $null
try {
    $proc = Start-Process $exe -PassThru
    $remote = Join-Path $profile 'blazium\launcher_remote.json'
    $token = ''
    for ($i = 0; $i -lt 60 -and -not $token; $i++) {
        Start-Sleep 1
        if (Test-Path $remote) { try { $token = (Get-Content $remote -Raw | ConvertFrom-Json).token } catch {} }
    }
    if (-not $token) { throw 'The launcher never wrote launcher_remote.json.' }
    Start-Sleep 5
    $env:BLAZIUM_REMOTE_TOKEN = $token
    $reply = & $Cli remote --port $Port --json exec get_scene_tree 2>&1 | Out-String
    if ($reply -notmatch '/root') { throw "/v1/exec did not answer with a scene tree:`n$reply" }
    Write-Host "OK: /v1/exec answers on port $Port"
} finally {
    $env:APPDATA = $oldAppData
    Remove-Item Env:BLAZIUM_REMOTE_TOKEN -ErrorAction SilentlyContinue
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    Get-Process BlaziumLauncher -ErrorAction SilentlyContinue | Stop-Process -Force
    Remove-Item -Recurse -Force $profile -ErrorAction SilentlyContinue
}

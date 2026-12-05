<#
Export a launcher for local testing with the same pinned engine CI uses.

ci/templates.lock.json names the games_module release and the digest of every binary.
This script downloads those assets (or reuses a folder that already holds them), lets
ci/templates_pin.py verify and run them, then starts the result with an isolated throwaway
profile and ephemeral single-instance port, and checks that both /v1/exec and /mcp answer.
A stale local engine submodule is the usual reason a dev export lacks /v1/exec; the pinned
engine never is.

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

if (-not (Test-Path $Cli)) { throw "blazium-cli not found at $Cli (pass -Cli)" }

# Start it with an isolated profile and ephemeral single-instance port so any running launcher stays untouched.
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start()
$singlePort = $listener.LocalEndpoint.Port
$listener.Stop()

$profile = Join-Path ([IO.Path]::GetTempPath()) ("dev_export_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $profile | Out-Null
$localProfile = Join-Path $profile 'local'
New-Item -ItemType Directory -Force -Path $localProfile | Out-Null

$savedEnv = @{
    APPDATA = $env:APPDATA
    LOCALAPPDATA = $env:LOCALAPPDATA
    HOME = $env:HOME
    USERPROFILE = $env:USERPROFILE
    BLAZIUM_TEST_SINGLE_INSTANCE_PORT = $env:BLAZIUM_TEST_SINGLE_INSTANCE_PORT
    BLAZIUM_REMOTE_TOKEN = $env:BLAZIUM_REMOTE_TOKEN
}
$env:APPDATA = $profile
$env:LOCALAPPDATA = $localProfile
$env:HOME = $profile
$env:USERPROFILE = $profile
$env:BLAZIUM_TEST_SINGLE_INSTANCE_PORT = "$singlePort"

$proc = $null
try {
    $proc = Start-Process $exe -PassThru
    $remote = Join-Path $profile 'blazium\launcher_remote.json'
    $cfg = $null
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep 1
        if (Test-Path $remote) {
            try {
                $parsed = Get-Content $remote -Raw | ConvertFrom-Json
                if ($parsed.token -and $parsed.mcp_token) {
                    $cfg = $parsed
                    break
                }
            } catch {}
        }
    }
    if (-not $cfg) { throw 'The launcher never wrote launcher_remote.json with token and mcp_token.' }
    $actualPort = if ($cfg.port) { [int]$cfg.port } else { $Port }
    $token = [string]$cfg.token
    $mcpToken = [string]$cfg.mcp_token

    Start-Sleep 5
    $env:BLAZIUM_REMOTE_TOKEN = $token
    $reply = & $Cli remote --port $actualPort --json exec get_scene_tree 2>&1 | Out-String
    if ($reply -notmatch '/root') { throw "/v1/exec did not answer with a scene tree on port ${actualPort}:`n$reply" }
    Write-Host "OK: /v1/exec answers on port $actualPort"

    $mcpUrl = "http://127.0.0.1:$actualPort/mcp"
    $initBody = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"dev_export","version":"1"}}}'
    $initResp = Invoke-WebRequest -Uri $mcpUrl -Method Post -Headers @{
        Authorization = "Bearer $mcpToken"
        Accept = 'application/json, text/event-stream'
        'Content-Type' = 'application/json'
    } -Body $initBody -UseBasicParsing -TimeoutSec 15
    $sid = $initResp.Headers['MCP-Session-Id']
    if (-not $sid) { throw "/mcp initialize did not return MCP-Session-Id on port $actualPort" }
    if ($sid -is [array]) { $sid = $sid[0] }

    $listResp = Invoke-WebRequest -Uri $mcpUrl -Method Post -Headers @{
        Authorization = "Bearer $mcpToken"
        Accept = 'application/json, text/event-stream'
        'Content-Type' = 'application/json'
        'MCP-Session-Id' = $sid
    } -Body '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' -UseBasicParsing -TimeoutSec 15
    if ($listResp.Content -notmatch 'launcher_state' -or $listResp.Content -notmatch 'friend_respond') {
        throw "/mcp tools/list did not advertise expected player tools on port ${actualPort}:`n$($listResp.Content)"
    }
    Write-Host "OK: /mcp initialize + tools/list answers on port $actualPort"

    $callStateResp = Invoke-WebRequest -Uri $mcpUrl -Method Post -Headers @{
        Authorization = "Bearer $mcpToken"
        Accept = 'application/json'
        'Content-Type' = 'application/json'
        'MCP-Session-Id' = $sid
    } -Body '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"launcher_state","arguments":{}}}' -UseBasicParsing -TimeoutSec 15
    $callStateObj = ($callStateResp.Content | ConvertFrom-Json).result.content[0].text | ConvertFrom-Json
    if (-not $callStateObj.ok -or $null -eq $callStateObj.installs -or $null -eq $callStateObj.chat) {
        throw "/mcp tools/call launcher_state failed on port ${actualPort}:`n$($callStateResp.Content)"
    }

    $callUriResp = Invoke-WebRequest -Uri $mcpUrl -Method Post -Headers @{
        Authorization = "Bearer $mcpToken"
        Accept = 'application/json'
        'Content-Type' = 'application/json'
        'MCP-Session-Id' = $sid
    } -Body '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"uri_check","arguments":{"uri":"blazium://install/12345678-1234-4234-8234-123456789abc"}}}' -UseBasicParsing -TimeoutSec 15
    $callUriObj = ($callUriResp.Content | ConvertFrom-Json).result.content[0].text | ConvertFrom-Json
    if (-not $callUriObj.ok -or $callUriObj.route -ne 'install_prompt') {
        throw "/mcp tools/call uri_check failed on port ${actualPort}:`n$($callUriResp.Content)"
    }
    Write-Host "OK: /mcp tools/call launcher_state + uri_check verified on port $actualPort"
} finally {
    foreach ($k in $savedEnv.Keys) {
        if ($null -eq $savedEnv[$k]) {
            Remove-Item "Env:$k" -ErrorAction SilentlyContinue
        } else {
            Set-Item "Env:$k" $savedEnv[$k]
        }
    }
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
    Remove-Item -Recurse -Force $profile -ErrorAction SilentlyContinue
}

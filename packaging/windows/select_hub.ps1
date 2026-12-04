# Download BlaziumHub only after the manifest clears the pinned host,
# a required sha256, a version floor, and an Authenticode publisher check.
#
# Phases, so the installer can show its own progress bar for the large download:
#   Plan    read the manifest, run every check that needs no download, and write
#           <PlanFile> as three lines: version, url, sha256. No big download.
#   Verify  check <OutFile> against -Sha256 and the Authenticode publisher, then
#           write <VersionFile>. Used after the installer downloaded the file.
#   All     Plan, download, Verify. The default; used by tests and by hand.
param(
    [Parameter(Mandatory = $true)][string]$OutFile,
    [Parameter(Mandatory = $true)][string]$VersionFile,
    [string]$FloorFile = "",
    [string]$ManifestPath = "",
    [ValidateSet("All", "Plan", "Verify")][string]$Phase = "All",
    [string]$PlanFile = "",
    [string]$Sha256 = "",
    [string]$Version = "",
    [int]$TimeoutSec = 30
)

$ErrorActionPreference = "Stop"
$PinnedHost = "cdn.blazium.app"
$Publisher = 'CN="Divine Games, inc."'
# The CDN serves the Hub catalog at the second address. The first is kept because the
# Blazium CLI tries both, in this order.
$ManifestUrls = @(
    "https://cdn.blazium.app/hub/hub.json",
    "https://cdn.blazium.app/catalog/tools/hub/manifest.json"
)

function Test-PinnedUrl([string]$Url) {
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    try { $parsed = [Uri]$Url } catch { return $false }
    if ($parsed.Scheme -ne "https") { return $false }
    if ($parsed.UserInfo) { return $false }
    if ($parsed.Host -ne $PinnedHost) { return $false }
    if (-not $parsed.IsDefaultPort) { return $false }
    return $true
}

function ConvertTo-VersionParts([string]$Text) {
    $raw = $Text.Trim()
    if ($raw.StartsWith("v") -and $raw.Length -gt 1 -and [char]::IsDigit($raw[1])) {
        $raw = $raw.Substring(1)
    }
    $core = ($raw -split "[-+]", 2)[0]
    if ($core -notmatch "^\d+(\.\d+)*$") { return $null }
    return @($core.Split(".") | ForEach-Object { [int]$_ })
}

function Test-Older([string]$Latest, [string]$Floor) {
    if ([string]::IsNullOrWhiteSpace($Floor)) { return $false }
    $left = ConvertTo-VersionParts $Latest
    $right = ConvertTo-VersionParts $Floor
    if ($null -eq $left -or $null -eq $right) { return $true }
    $width = [Math]::Max($left.Count, $right.Count)
    for ($i = 0; $i -lt $width; $i++) {
        $a = 0
        $b = 0
        if ($i -lt $left.Count) { $a = $left[$i] }
        if ($i -lt $right.Count) { $b = $right[$i] }
        if ($a -lt $b) { return $true }
        if ($a -gt $b) { return $false }
    }
    return $false
}

function Remove-Partial([string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        Remove-Item -LiteralPath $Path -Force
    }
}

# Returns @{ Version; Url; Sha256 } or exits 1.
function Get-HubPlan {
    if ($ManifestPath) {
        $manifest = Get-Content -Raw -LiteralPath $ManifestPath | ConvertFrom-Json
    } else {
        $manifest = $null
        foreach ($candidate in $ManifestUrls) {
            if (-not (Test-PinnedUrl $candidate)) { continue }
            try {
                $manifest = Invoke-RestMethod -UseBasicParsing -TimeoutSec $TimeoutSec -Uri $candidate
            } catch {
                $manifest = $null
            }
            if ($manifest -and $manifest.latest) { break }
            $manifest = $null
        }
        if (-not $manifest) { exit 1 }
    }

    $ver = [string]$manifest.latest
    if (-not $ver) { exit 1 }
    $prop = $manifest.versions.PSObject.Properties[$ver]
    if (-not $prop) { exit 1 }
    $entry = $prop.Value
    $download = $entry.downloads | Where-Object {
        $_.platform -eq "windows" -and ($_.arch -eq "x86_64" -or $_.arch -eq "amd64")
    } | Select-Object -First 1
    if (-not $download) { exit 1 }

    $floor = ""
    if ($FloorFile -and (Test-Path -LiteralPath $FloorFile)) {
        $floor = (Get-Content -Raw -LiteralPath $FloorFile).Trim()
    }
    if (-not (ConvertTo-VersionParts $ver)) { exit 1 }
    if (Test-Older $ver $floor) { exit 1 }

    $sha = ([string]$download.sha256).Trim()
    if ($sha -notmatch "^[0-9a-fA-F]{64}$") { exit 1 }
    $url = [string]$download.download_url
    if (-not (Test-PinnedUrl $url)) { exit 1 }
    return @{ Version = $ver; Url = $url; Sha256 = $sha }
}

# Exits 1 and deletes the file unless it matches the hash and the publisher.
function Confirm-HubFile([string]$Path, [string]$ExpectedSha) {
    if (-not (Test-Path -LiteralPath $Path)) { exit 1 }
    $got = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash
    if ($got.ToLower() -ne $ExpectedSha.ToLower()) {
        Remove-Partial $Path
        exit 1
    }
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    $subject = ""
    if ($sig.SignerCertificate) { $subject = [string]$sig.SignerCertificate.Subject }
    if ($sig.Status -ne "Valid" -or $subject -notlike "*$Publisher*") {
        Remove-Partial $Path
        exit 1
    }
}

if ($Phase -eq "Verify") {
    if ($Sha256 -notmatch "^[0-9a-fA-F]{64}$") { exit 1 }
    if (-not (ConvertTo-VersionParts $Version)) { exit 1 }
    Confirm-HubFile $OutFile $Sha256
    Set-Content -LiteralPath $VersionFile -Value $Version -Encoding ascii
    exit 0
}

$plan = Get-HubPlan

if ($Phase -eq "Plan") {
    if (-not $PlanFile) { exit 1 }
    Set-Content -LiteralPath $PlanFile -Value @($plan.Version, $plan.Url, $plan.Sha256) -Encoding ascii
    exit 0
}

$ProgressPreference = "SilentlyContinue"
Invoke-WebRequest -UseBasicParsing -TimeoutSec 600 -Uri $plan.Url -OutFile $OutFile
Confirm-HubFile $OutFile $plan.Sha256
Set-Content -LiteralPath $VersionFile -Value $plan.Version -Encoding ascii
exit 0

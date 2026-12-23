# Set this to the x64 Windows version approved for this assignment.
$minimumVersion = '0.2.60'
$ErrorActionPreference = 'Stop'

if ($minimumVersion -notmatch '^\d+\.\d+\.\d+$') {
    throw 'Set the approved launcher version before importing this detection script.'
}
if (-not [Environment]::Is64BitProcess) {
    throw 'Use a 64-bit PowerShell detection host.'
}
$directory = Join-Path -Path $env:ProgramFiles -ChildPath 'Blazium\Games'
$binary = Join-Path -Path $directory -ChildPath 'BlaziumLauncher.exe'
$marker = Join-Path -Path $directory -ChildPath 'VERSION'
if ((Test-Path -LiteralPath $binary -PathType Leaf) -and
    (Test-Path -LiteralPath $marker -PathType Leaf)) {
    $actual = [IO.File]::ReadAllText($marker).Trim()
    $parsed = $null
    if ($actual -match '^\d+\.\d+\.\d+$' -and
        [version]::TryParse($actual, [ref]$parsed) -and
        $parsed -ge [version]$minimumVersion) {
        Write-Output "BlaziumLauncher $actual"
    }
}
exit 0

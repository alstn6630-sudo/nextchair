# Release.ps1 - developer PC only. Checks -> tests -> zips -> public-safe checks -> a list of what to upload. It never uploads, tags or pushes:
# the release itself is made by hand on the GitHub web page (no gh, no signing: user decisions Q1/Q2, 2026-12-17).
#   powershell -File tools\Release.ps1 -Version 1.1.0 -NotesFile <file> [-SkipTests] [-AllowDirty]
param([string]$Version = '', [string]$NotesFile = '', [switch]$SkipTests, [switch]$AllowDirty, [string]$Forbidden = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent

# A native command: stderr text is not an error (Windows PowerShell 5.1 turns it into one under 'Stop'); the exit code decides.
function Invoke-Native([scriptblock]$Cmd) {
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = & $Cmd 2>&1 | ForEach-Object { "$_" }; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $eap }
    [pscustomobject]@{ Code = $code; Output = @($out) }
}

# 1. the version, the tree, the notes
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "version must look like 1.1.0 (got '$Version')" }
if (-not $NotesFile -or -not (Test-Path -LiteralPath $NotesFile)) { throw "notes file not found: $NotesFile" }
if (-not (Test-Path (Join-Path $root '.git'))) { throw 'this folder is not a git checkout' }
if (-not $AllowDirty) {
    $st = Invoke-Native { git -C $root status --porcelain --untracked-files=no }
    if ($st.Code -ne 0) { throw 'git status failed' }
    if (@($st.Output | Where-Object { $_ }).Count) { throw 'there are uncommitted changes to tracked files: commit them first' }
}
. (Join-Path $root 'ui\AppInfo.ps1')
if ($script:AppVersion -ne $Version) { throw "ui\AppInfo.ps1 says version $script:AppVersion but the release is ${Version} - change one of them" }
if (-not $Forbidden) { $Forbidden = Join-Path (Split-Path $root -Parent) 'nextchair-private\forbidden.txt' }
if (-not (Test-Path $Forbidden)) { throw "forbidden word list not found: $Forbidden (see tools\Test-PublicSafe.ps1)" }

# 2. all tests
if (-not $SkipTests) {
    $r = Invoke-Native { & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tests\Run-All.ps1') }
    if ($r.Code -ne 0) { throw ('tests failed: ' + (($r.Output | Where-Object { $_ -match '^FAILED|RUN-ALL' }) -join ' | ')) }
}
# 3. zips
$dist = Join-Path $root 'dist'
$pk = Invoke-Native { & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Package.ps1') -Version $Version -OutDir $dist $(if ($AllowDirty) { '-AllowDirty' }) }
if ($pk.Code -ne 0) { throw ('Package.ps1 failed: ' + ($pk.Output -join ' ')) }
# 4. nothing private in what git tracks, in any zip, nor in the release notes
$safe = Join-Path $PSScriptRoot 'Test-PublicSafe.ps1'
$c = Invoke-Native { & powershell -NoProfile -ExecutionPolicy Bypass -File $safe -Path $root -Forbidden $Forbidden -UseGit }
if ($c.Code -ne 0) { throw 'public-safe check failed for the repository files' }
foreach ($z in @(Get-ChildItem $dist -Filter '*.zip') + @(Get-Item -LiteralPath $NotesFile)) {
    $c = Invoke-Native { & powershell -NoProfile -ExecutionPolicy Bypass -File $safe -Path $z.FullName -Forbidden $Forbidden }
    if ($c.Code -ne 0) { throw "public-safe check failed for $($z.Name)" }
}
# 5. what to upload (by hand)
$files = @(Get-ChildItem $dist -File | Where-Object { $_.Extension -in '.zip', '.sha256' } | Sort-Object Name)
Write-Host ''; Write-Host "Release v$Version is ready. Upload these files on the GitHub 'new release' page (tag v$Version, target main):"
$files | ForEach-Object { Write-Host ("  {0}  ({1} MB)" -f $_.Name, [math]::Round($_.Length / 1MB, 2)) }
Write-Host ''; Write-Host 'Notes (paste as the description):'; Get-Content $NotesFile -Encoding UTF8 | ForEach-Object { Write-Host "  $_" }
Write-Host ''; Write-Host 'Nothing was uploaded, tagged or pushed.'

# Release.ps1 - developer PC only. Tests -> zips -> public-safe checks -> (only with -Publish) GitHub release.
#   powershell -File tools\Release.ps1 -Version 1.0 -NotesFile <file> [-Publish] [-SkipTests]
# Without -Publish nothing leaves the PC: it prints what would be uploaded and waits for the user's OK.
# -Publish needs the GitHub CLI (gh) already signed in by the user; this script never handles a password or token.
param([Parameter(Mandatory)][string]$Version, [Parameter(Mandatory)][string]$NotesFile, [switch]$Publish, [switch]$SkipTests,
      [string]$Forbidden = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $Forbidden) { $Forbidden = Join-Path (Split-Path $root -Parent) 'nextchair-private\forbidden.txt' }
if (-not (Test-Path $Forbidden)) { throw "forbidden word list not found: $Forbidden (see tools\Test-PublicSafe.ps1)" }
if (-not (Test-Path $NotesFile)) { throw "notes file not found: $NotesFile" }
. (Join-Path $root 'ui\AppInfo.ps1')
if ($script:AppVersion -ne $Version) { throw "ui\AppInfo.ps1 says version $script:AppVersion but the release is ${Version} - change one of them" }

# 1. all tests
if (-not $SkipTests) {
    $failed = @()
    foreach ($t in Get-ChildItem (Join-Path $root 'tests') -Filter '*.Tests.ps1') {
        & powershell -NoProfile -STA -ExecutionPolicy Bypass -File $t.FullName *> $null
        if ($LASTEXITCODE -ne 0) { $failed += $t.Name }
    }
    if ($failed.Count) { throw ("tests failed: " + ($failed -join ', ')) }
    Write-Host 'tests: all passed'
}
# 2. zips
$dist = Join-Path $root 'dist'
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Package.ps1') -Version $Version -OutDir $dist
if ($LASTEXITCODE -ne 0) { throw 'Package.ps1 failed' }
# 3. nothing private in what git would commit, nor in any zip
$safe = Join-Path $PSScriptRoot 'Test-PublicSafe.ps1'
if (Test-Path (Join-Path $root '.git')) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $safe -Path $root -Forbidden $Forbidden -UseGit
    if ($LASTEXITCODE -ne 0) { throw 'public-safe check failed for the repository files' }
}
foreach ($z in Get-ChildItem $dist -Filter '*.zip') {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $safe -Path $z.FullName -Forbidden $Forbidden
    if ($LASTEXITCODE -ne 0) { throw "public-safe check failed for $($z.Name)" }
}
# 4. show and wait for approval
$files = @(Get-ChildItem $dist -File | Where-Object { $_.Extension -in '.zip', '.sha256' })
Write-Host ''; Write-Host "Release v$Version would upload:"
$files | ForEach-Object { Write-Host ("  {0}  ({1} MB)" -f $_.Name, [math]::Round($_.Length / 1MB, 2)) }
Write-Host 'Notes:'; Get-Content $NotesFile -Encoding UTF8 | ForEach-Object { Write-Host "  $_" }
if (-not $Publish) { Write-Host ''; Write-Host 'Nothing was published. After the user approves, run again with -Publish.'; return }
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'gh (GitHub CLI) is not installed' }
& gh auth status 2>&1 | Out-Null; if ($LASTEXITCODE -ne 0) { throw 'gh is not signed in: the user must run gh auth login' }
& gh release create "v$Version" ($files | ForEach-Object { $_.FullName }) --title "NextChair $Version" --notes-file $NotesFile
if ($LASTEXITCODE -ne 0) { throw 'gh release create failed' }
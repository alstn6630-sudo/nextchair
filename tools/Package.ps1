# Package.ps1 - builds the release zips + .sha256 files from what git tracks (no tests, docs, logs, user settings, case data or credentials).
#   powershell -File tools\Package.ps1 [-Version 1.1.0] [-OutDir <folder>] [-AllowDirty]
# nextchair-<ver>.zip        program without the cua-driver binaries (small; what an update downloads)
# cua-driver-<toolver>.zip   the cua-driver binaries (tools\cua-driver), version = tools\cua-driver\VERSION
# nextchair-<ver>-full.zip   everything (first install; ASCII name because GitHub drops non-ASCII letters from file names)
# nextchair-full.zip         the same bytes under a fixed name (the download page links to it)
# Every zip has the single top folder nextchair/ and uses '/' in entry names.
# Input = `git ls-files` (a file git does not track is never packed) minus developer-only files; the cua-driver binaries are not in git: only
# the files listed in tools\cua-driver\SHA256SUMS ("<sha256>  <file>") are added, and only when their hash matches.
param([string]$Version = '', [string]$OutDir = '', [switch]$AllowDirty)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $Version) { . (Join-Path $root 'ui\AppInfo.ps1'); $Version = $script:AppVersion }
if (-not $OutDir) { $OutDir = Join-Path $root 'dist' }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$utf8 = New-Object Text.UTF8Encoding $false

# ---- git: the list of files, and a clean tree ----
function Invoke-GitText([string[]]$GitArgs) {
    $psi = New-Object Diagnostics.ProcessStartInfo; $psi.FileName = 'git'; $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.CreateNoWindow = $true
    $psi.Arguments = ((@('-C', ('"' + $root + '"'), '-c', 'core.quotepath=false') + $GitArgs) -join ' ')
    $p = [Diagnostics.Process]::Start($psi); $out = $p.StandardOutput.ReadToEnd(); [void]$p.StandardError.ReadToEnd(); $p.WaitForExit()
    if ($p.ExitCode -ne 0) { throw "git $($GitArgs[0]) failed" }
    @($out -split "`n" | ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ })
}try { [void](Invoke-GitText @('rev-parse', '--is-inside-work-tree')) } catch { throw 'This folder is not a git repository: the package is built from what git tracks. Run it on the developer PC.' }
if (-not $AllowDirty) {
    $dirty = @(Invoke-GitText @('status', '--porcelain', '--untracked-files=no'))
    if ($dirty.Count) { throw ('Tracked files have uncommitted changes (' + (($dirty | Select-Object -First 5) -join '; ') + '). Commit them or use -AllowDirty.') }
}
$tracked = @(Invoke-GitText @('ls-files'))

$allowTop = 'core', 'io', 'ui', 'config', 'tools'
$allowFiles = 'NextChair.cmd', 'run.cmd', 'Restore-Previous.cmd', 'README.md'
$devOnly = 'tools/Package.ps1', 'tools/Release.ps1', 'tools/Test-PublicSafe.ps1', 'tools/Show-TimetableDemo.ps1', 'tools/Add-Bom.ps1', 'tools/Install-Hooks.ps1', 'tools/New-SigningKey.ps1', 'tools/Sign-Release.ps1'
$userFile = '^config/(settings|doctors|columns|update|holidays\.local)\.json$|^config/(credential\.dat|login_refused\.flag)$|^config/backup/'
$files = New-Object System.Collections.ArrayList
foreach ($f in $tracked) {
    $n = $f -replace '\\', '/'
    $top = ($n -split '/')[0]
    if (-not ($allowTop -contains $top -or $allowFiles -contains $n)) { continue }
    if ($devOnly -contains $n -or $n -match $userFile) { continue }
    if ($n -match '(^|/)(tests|docs|dist|data|logs|temp|backup)/') { continue }
    [void]$files.Add($n)
}

# ---- cua-driver binaries: only what SHA256SUMS lists, only when the hash matches ----
$cuaDir = Join-Path $root 'tools\cua-driver'
$sumsFile = Join-Path $cuaDir 'SHA256SUMS'
if (-not (Test-Path -LiteralPath $sumsFile)) { throw 'tools\cua-driver\SHA256SUMS is missing.' }
$cuaBin = New-Object System.Collections.ArrayList
foreach ($l in (Get-Content -LiteralPath $sumsFile -Encoding UTF8 | Where-Object { $_.Trim() })) {
    if ($l -notmatch '^([0-9a-fA-F]{64})\s+(\S.*)$') { throw "SHA256SUMS: bad line" }
    $want = $Matches[1].ToLower(); $name = $Matches[2].Trim()
    $p = Join-Path $cuaDir $name
    if (-not (Test-Path -LiteralPath $p)) { throw "cua-driver file missing: $name" }
    if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() -ne $want) { throw "cua-driver file does not match SHA256SUMS: $name" }
    [void]$cuaBin.Add("tools/cua-driver/$name")
}
$bodyFiles = @($files | Where-Object { $cuaBin -notcontains $_ })
$fullFiles = @($bodyFiles + @($cuaBin | Where-Object { $files -notcontains $_ }))

# ---- every script starts with a BOM (Windows PowerShell 5.1 reads UTF-8 only then) ----
foreach ($n in $fullFiles) {
    if ($n -notlike '*.ps1') { continue }
    $b = [IO.File]::ReadAllBytes((Join-Path $root ($n -replace '/', '\')))
    if ($b.Length -lt 3 -or $b[0] -ne 0xEF -or $b[1] -ne 0xBB -or $b[2] -ne 0xBF) { throw "no BOM: $n" }
}
$toolVer = (Get-Content (Join-Path $cuaDir 'VERSION') -Raw -Encoding UTF8).Trim()
foreach ($need in 'config/settings.default.json', 'config/doctors.default.json', 'config/update.default.json') { if ($files -notcontains $need) { throw "missing tracked file $need" } }

if (Test-Path $OutDir) { Remove-Item $OutDir -Recurse -Force }
[void](New-Item -ItemType Directory -Path $OutDir)

function New-ZipFromList([string]$ZipPath, [string[]]$List, [string[]]$EmptyDirs = @()) {
    $fs = [IO.File]::Create($ZipPath)
    try {
        $za = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create, $false, $utf8)
        try {
            foreach ($n in ($List | Sort-Object)) {
                $e = $za.CreateEntry("nextchair/$n", [IO.Compression.CompressionLevel]::Optimal)
                $es = $e.Open(); try { $bytes = [IO.File]::ReadAllBytes((Join-Path $root ($n -replace '/', '\'))); $es.Write($bytes, 0, $bytes.Length) } finally { $es.Dispose() }
            }
            foreach ($d in $EmptyDirs) { [void]$za.CreateEntry("nextchair/$d/") }
        } finally { $za.Dispose() }
    } finally { $fs.Dispose() }
}
function Write-Sha([string]$ZipPath, [string]$ShownName = '') {
    if (-not $ShownName) { $ShownName = Split-Path $ZipPath -Leaf }
    $h = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLower()
    [IO.File]::WriteAllText($ZipPath + '.sha256', "$h  $ShownName`r`n", $utf8)
}
$dirs = 'logs', 'temp'
New-ZipFromList (Join-Path $OutDir "nextchair-$Version-full.zip") $fullFiles $dirs
New-ZipFromList (Join-Path $OutDir "cua-driver-$toolVer.zip") @($cuaBin | Where-Object { $_ -notlike '*/VERSION' } ; 'tools/cua-driver/VERSION'; 'tools/cua-driver/SHA256SUMS')
New-ZipFromList (Join-Path $OutDir "nextchair-$Version.zip") $bodyFiles $dirs
Copy-Item (Join-Path $OutDir "nextchair-$Version-full.zip") (Join-Path $OutDir 'nextchair-full.zip')   # same bytes, fixed name
foreach ($z in Get-ChildItem $OutDir -Filter '*.zip') { Write-Sha $z.FullName }

# ---- checks on every zip ----
$bad = New-Object System.Collections.ArrayList
foreach ($z in Get-ChildItem $OutDir -Filter '*.zip') {
    $zf = [IO.Compression.ZipFile]::OpenRead($z.FullName)
    try {
        foreach ($e in $zf.Entries) {
            $n = $e.FullName
            if ($n -match '\\') { [void]$bad.Add("$($z.Name): backslash in entry name: $n") }
            if ($n -match '[^\x00-\x7F]') { [void]$bad.Add("$($z.Name): non-ASCII entry name (Windows PowerShell 5.1 unzip cannot read it): $n") }
            if ($n -notmatch '^nextchair/') { [void]$bad.Add("$($z.Name): outside nextchair/: $n") }
            if ($n -match '(^|/)(data|backup)/|\.tsv$|credential\.dat$|login_refused\.flag$|(^|/)config/(settings|doctors|columns|update|holidays\.local)\.json$|(^|/)docs/|(^|/)tests/') { [void]$bad.Add("$($z.Name): private or developer file: $n") }
        }
    } finally { $zf.Dispose() }
}
if ($bad.Count) { Remove-Item $OutDir -Recurse -Force; throw ("package refused:`r`n" + ($bad -join "`r`n")) }
foreach ($z in Get-ChildItem $OutDir -Filter '*.zip') { "built: {0}  ({1} MB)" -f $z.FullName, [math]::Round($z.Length / 1MB, 2) }

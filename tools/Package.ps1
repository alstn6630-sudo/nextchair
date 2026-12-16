# Package.ps1 - builds the three release zips + .sha256 files (no tests, docs, logs, user settings, case data or credentials).
#   powershell -File tools\Package.ps1 [-Version 1.0] [-OutDir <folder>]
# nextchair-<ver>.zip        program without the cua-driver binaries (small; what an update downloads)
# cua-driver-<toolver>.zip   the cua-driver binaries (tools\cua-driver), version = tools\cua-driver\VERSION
# nextchair-<ver>-full.zip   everything (first install; ASCII name because GitHub drops non-ASCII letters from file names)
# Every zip has the single top folder nextchair\.
param([string]$Version = '', [string]$OutDir = '')
$root = Split-Path $PSScriptRoot -Parent
if (-not $Version) { . (Join-Path $root 'ui\AppInfo.ps1'); $Version = $script:AppVersion }
if (-not $OutDir) { $OutDir = Join-Path $root 'dist' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$enc = New-Object Text.UTF8Encoding $true
$toolVer = (Get-Content (Join-Path $root 'tools\cua-driver\VERSION') -Raw -Encoding UTF8).Trim()
if (Test-Path $OutDir) { Remove-Item $OutDir -Recurse -Force }
[void](New-Item -ItemType Directory -Path $OutDir)
$work = Join-Path $OutDir '_stage'; $stage = Join-Path $work 'nextchair'
[void](New-Item -ItemType Directory -Path $stage -Force)

# ---- stage the full program ----
foreach ($d in 'core', 'io', 'ui', 'config', 'tools') { Copy-Item (Join-Path $root $d) (Join-Path $stage $d) -Recurse }
foreach ($f in 'NextChair.cmd', 'run.cmd', 'README.md') { Copy-Item (Join-Path $root $f) $stage }
# user files and anything private never ship; the program copies the *.default.json files on first start
foreach ($f in 'credential.dat', 'login_refused.flag', 'settings.json', 'doctors.json', 'columns.json', 'update.json') { Remove-Item (Join-Path $stage "config\$f") -Force -ErrorAction SilentlyContinue }
Remove-Item (Join-Path $stage 'config\backup') -Recurse -Force -ErrorAction SilentlyContinue
foreach ($f in 'Package.ps1', 'Release.ps1', 'Test-PublicSafe.ps1', 'Show-TimetableDemo.ps1', 'Add-Bom.ps1') { Remove-Item (Join-Path $stage "tools\$f") -Force -ErrorAction SilentlyContinue }   # developer only
foreach ($d in 'logs', 'temp') { [void](New-Item -ItemType Directory -Path (Join-Path $stage $d) -Force) }
foreach ($need in 'settings.default.json', 'doctors.default.json', 'columns.default.json', 'update.default.json') { if (-not (Test-Path (Join-Path $stage "config\$need"))) { throw "missing config\$need" } }

function New-Zip([string]$StageDir, [string]$ZipPath) {   # StageDir contains the folder 'nextchair'
    [IO.Compression.ZipFile]::CreateFromDirectory($StageDir, $ZipPath, [IO.Compression.CompressionLevel]::Optimal, $false)
    $h = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLower()
    [IO.File]::WriteAllText($ZipPath + '.sha256', "$h  $(Split-Path $ZipPath -Leaf)`r`n", (New-Object Text.UTF8Encoding $false))
}
$cuaKeep = 'VERSION', 'LICENSE', 'THIRD_PARTY_NOTICES.md'   # small files that stay in the body zip (and the repository)

# ---- full ----
New-Zip $work (Join-Path $OutDir "nextchair-$Version-full.zip")
# ---- tools: only tools\cua-driver ----
$tstage = Join-Path $OutDir '_tools'; $tn = Join-Path $tstage 'nextchair\tools'
[void](New-Item -ItemType Directory -Path $tn -Force); Copy-Item (Join-Path $stage 'tools\cua-driver') (Join-Path $tn 'cua-driver') -Recurse
New-Zip $tstage (Join-Path $OutDir "cua-driver-$toolVer.zip")
# ---- body: without the cua binaries ----
foreach ($f in @(Get-ChildItem (Join-Path $stage 'tools\cua-driver') -File)) { if ($cuaKeep -notcontains $f.Name) { Remove-Item $f.FullName -Force } }
New-Zip $work (Join-Path $OutDir "nextchair-$Version.zip")
Remove-Item $work, $tstage -Recurse -Force

# ---- checks on every zip ----
$bad = New-Object System.Collections.ArrayList
foreach ($z in Get-ChildItem $OutDir -Filter '*.zip') {
    $zf = [IO.Compression.ZipFile]::OpenRead($z.FullName)
    try {
        foreach ($e in $zf.Entries) {
            $n = $e.FullName -replace '\\', '/'
            if ($n -notmatch '^nextchair/') { [void]$bad.Add("$($z.Name): outside nextchair/: $n") }
            if ($n -match '(^|/)(data|backup)/|\.tsv$|credential\.dat$|login_refused\.flag$|(^|/)config/(settings|doctors|columns|update)\.json$|(^|/)docs/|(^|/)tests/') { [void]$bad.Add("$($z.Name): private or developer file: $n") }
        }
    } finally { $zf.Dispose() }
}
if ($bad.Count) { Remove-Item $OutDir -Recurse -Force; throw ("package refused:`r`n" + ($bad -join "`r`n")) }
foreach ($z in Get-ChildItem $OutDir -Filter '*.zip') { "built: {0}  ({1} MB)" -f $z.FullName, [math]::Round($z.Length / 1MB, 2) }
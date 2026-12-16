# Package tests: builds the three zips into a temp folder and checks them. Takes a while (zips ~40 MB of cua-driver).
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
$out = Join-Path $env:TEMP ('pkgtest_' + [guid]::NewGuid().ToString('N'))
$toolVer = (Get-Content (Join-Path $root 'tools\cua-driver\VERSION') -Raw -Encoding UTF8).Trim()
try {
    $msg = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Package.ps1') -Version '9.9.9' -OutDir $out 2>&1
    $zips = @(Get-ChildItem $out -Filter '*.zip' | ForEach-Object Name | Sort-Object { $_ } -CaseSensitive)
    T 'pkg-three-zips' $zips @("cua-driver-$toolVer.zip", 'nextchair-9.9.9.zip', 'nextchair-9.9.9-full.zip')
    T 'pkg-body-small' ((Get-Item "$out\nextchair-9.9.9.zip").Length -lt 5MB) $true
    function Get-Names([string]$z) { $f = [IO.Compression.ZipFile]::OpenRead($z); try { @($f.Entries | ForEach-Object { $_.FullName -replace '\\', '/' }) } finally { $f.Dispose() } }
    $body = Get-Names "$out\nextchair-9.9.9.zip"; $full = Get-Names "$out\nextchair-9.9.9-full.zip"; $tools = Get-Names "$out\cua-driver-$toolVer.zip"
    T 'pkg-top-folder' @(@(@($body + $full + $tools) | Where-Object { $_ -notmatch '^nextchair/' }).Count) @(0)
    $priv = '(^|/)(data|backup|docs|tests)/|\.tsv$|credential\.dat$|login_refused\.flag$|(^|/)config/(settings|doctors|columns|update)\.json$'
    T 'pkg-no-private' @(@(@($body + $full + $tools) | Where-Object { $_ -match $priv }).Count) @(0)
    T 'pkg-defaults-present' @(@($body | Where-Object { $_ -match 'config/(settings|doctors|columns|update)\.default\.json$' }).Count) @(4)
    T 'pkg-body-has-app' @(($body -contains 'nextchair/ui/App.ps1'), ($body -contains 'nextchair/NextChair.cmd'), ($body -contains 'nextchair/tools/Update-Apply.ps1'), ($body -contains 'nextchair/tools/cua-driver/VERSION')) @($true, $true, $true, $true)
    T 'pkg-body-no-cua-exe' @(@($body | Where-Object { $_ -match 'cua-driver/.*\.(exe|dll|node)$' }).Count) @(0)
    T 'pkg-full-has-cua-exe' @(($full -contains 'nextchair/tools/cua-driver/cua-driver.exe')) @($true)
    T 'pkg-tools-has-cua-exe' @(($tools -contains 'nextchair/tools/cua-driver/cua-driver.exe'), ($tools -contains 'nextchair/tools/cua-driver/VERSION'), @($tools | Where-Object { $_ -match '/ui/' }).Count) @($true, $true, 0)
    T 'pkg-no-dev-tools' @(@($body | Where-Object { $_ -match 'tools/(Package|Release|Test-PublicSafe|Show-TimetableDemo|Add-Bom)\.ps1$' }).Count) @(0)
    $okSha = $true
    foreach ($z in $zips) { $w = ((Get-Content "$out\$z.sha256" -Raw) -split '\s+')[0]; if ($w -ne (Get-FileHash "$out\$z" -Algorithm SHA256).Hash.ToLower()) { $okSha = $false } }
    T 'pkg-sha' $okSha $true
    T 'pkg-sha-names' ((Get-Content "$out\nextchair-9.9.9.zip.sha256" -Raw) -match '  nextchair-9\.9\.9\.zip') $true
    T 'pkg-stage-cleaned' @((Test-Path "$out\_stage"), (Test-Path "$out\_tools")) @($false, $false)
    # an update-style unpack works with the body zip alone: required files
    $tmp = Join-Path $env:TEMP ('pkgx_' + [guid]::NewGuid().ToString('N')); [IO.Compression.ZipFile]::ExtractToDirectory("$out\nextchair-9.9.9.zip", $tmp)
    T 'pkg-unpacked-required' @((Test-Path "$tmp\nextchair\ui\App.ps1"), (Test-Path "$tmp\nextchair\NextChair.cmd"), (Test-Path "$tmp\nextchair\logs")) @($true, $true, $true)
    Remove-Item $tmp -Recurse -Force
} finally { if (Test-Path $out) { Remove-Item $out -Recurse -Force -ErrorAction SilentlyContinue } }
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n PACKAGE CHECKS PASSED" -ForegroundColor Green }
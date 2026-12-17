# Defaults tests: user config files are created from *.default.json; no real person names in defaults or code.
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1')
$ErrorActionPreference = 'Stop'
function New-FakeRoot { $r = Join-Path ([IO.Path]::GetTempPath()) ('nctest_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force (Join-Path $r 'config') | Out-Null
    foreach ($f in 'settings', 'doctors', 'update') { Copy-Item (Join-Path $root "config\$f.default.json") (Join-Path $r "config\$f.default.json") }; $r }
$tmps = @()
try {
    # defaults-copied
    $r = New-FakeRoot; $tmps += $r
    Initialize-UserConfig $r
    T 'defaults-copied' @((Test-Path "$r\config\settings.json"), (Test-Path "$r\config\doctors.json"), (Test-Path "$r\config\update.json"), (Test-Path "$r\config\columns.json")) @($true, $true, $true, $false)
    # defaults-keep-user
    $r = New-FakeRoot; $tmps += $r
    [IO.File]::WriteAllText("$r\config\settings.json", '{"mine":1}', (New-Object Text.UTF8Encoding $true))
    Initialize-UserConfig $r
    T 'defaults-keep-user' ((Get-Content "$r\config\settings.json" -Raw -Encoding UTF8).Trim()) '{"mine":1}'
    # legacy-columns-left-alone: an old columns.json (from the removed Excel lookup) is neither read nor changed nor an error
    $r = New-FakeRoot; $tmps += $r
    [IO.File]::WriteAllText("$r\config\columns.json", '{"date":["x"],"doctorName":"legacy"', (New-Object Text.UTF8Encoding $true))   # broken on purpose
    $threw = $false; try { Initialize-UserConfig $r } catch { $threw = $true }
    T 'legacy-columns-left-alone' @($threw, (Get-Content "$r\config\columns.json" -Raw -Encoding UTF8).Trim()) @($false, '{"date":["x"],"doctorName":"legacy"')
    # defaults-no-real-names (only when the local forbidden list exists)
    $fb = Join-Path $root '..\nextchair-private\forbidden.txt'
    if (Test-Path $fb) {
        $words = @(Get-Content $fb -Encoding UTF8 | Where-Object { $_.Trim() -ne '' -and $_ -notmatch '^\s*#' })
        $hit = @(); foreach ($f in Get-ChildItem (Join-Path $root 'config') -Filter '*.default.json') { $txt = Get-Content $f.FullName -Raw -Encoding UTF8; foreach ($w in $words) { if ($txt.Contains($w.Trim())) { $hit += $f.Name } } }
        T 'defaults-no-real-names' $hit @()
    }
    # defaults hold no owner name and valid JSON
    $s = Get-Content (Join-Path $root 'config\settings.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    T 'default-settings' @($s.emr.doctorName, $s.setupDone, [bool]$s.caseTally.residents) @('', $false, $false)
} finally { foreach ($x in $tmps) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue } }
Complete-Tests

# Defaults tests: user config files are created from *.default.json; no real person names in defaults or code.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\ExcelParser.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
function New-FakeRoot { $r = Join-Path ([IO.Path]::GetTempPath()) ('nctest_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force (Join-Path $r 'config') | Out-Null
    foreach ($f in 'settings', 'doctors', 'columns', 'update') { Copy-Item (Join-Path $root "config\$f.default.json") (Join-Path $r "config\$f.default.json") }; $r }
$tmps = @()
try {
    # defaults-copied
    $r = New-FakeRoot; $tmps += $r
    Initialize-UserConfig $r
    T 'defaults-copied' @((Test-Path "$r\config\settings.json"), (Test-Path "$r\config\doctors.json"), (Test-Path "$r\config\columns.json"), (Test-Path "$r\config\update.json")) @($true, $true, $true, $true)
    # defaults-keep-user
    $r = New-FakeRoot; $tmps += $r
    [IO.File]::WriteAllText("$r\config\settings.json", '{"mine":1}', (New-Object Text.UTF8Encoding $true))
    Initialize-UserConfig $r
    T 'defaults-keep-user' ((Get-Content "$r\config\settings.json" -Raw -Encoding UTF8).Trim()) '{"mine":1}'
    # cols-strip-name
    $r = New-FakeRoot; $tmps += $r
    [IO.File]::WriteAllText("$r\config\columns.json", '{"date":["일자"],"doctorName":"가상이름","defaultMinutes":30}', (New-Object Text.UTF8Encoding $true))
    Initialize-UserConfig $r
    $c = Get-Content "$r\config\columns.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    T 'cols-strip-name' @($c.PSObject.Properties['doctorName'], $c.defaultMinutes, @(Get-ChildItem "$r\config\backup" -Filter 'columns.*.json').Count) @($null, 30, 1)
    # excel-uses-owner / excel-no-owner-name (week grid export)
    $ref = [datetime]'2027-01-01'
    $g = @(@('진료시간', '2027-01-04 (월)'), @('09시', "30분 (주)가상A`n환자 ☞ x"), @('10시', "30분 (주)가상B`n환자 ☞ y"))
    $m0 = [pscustomobject]@{ closedKeywords = @(); cancelKeywords = @() }
    $m1 = Set-ColumnMapOwner $m0 '가상A'
    $res = ConvertTo-BusyBlocks $g $m1 $ref
    T 'excel-uses-owner' @($res.Blocks.Count, $res.Blocks[0].Start.Hour) @(1, 9)
    $m2 = Set-ColumnMapOwner $m0 ''
    $res = ConvertTo-BusyBlocks $g $m2 $ref
    T 'excel-no-owner-name' $res.Error '처음 설정에서 내 이름을 입력하세요.'
    # get-owner
    T 'owner-name' (Get-ExcelOwnerName ([pscustomobject]@{ DoctorName = '가상A' })) '가상A'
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
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n DEFAULTS CHECKS PASSED" -ForegroundColor Green }
# Residents tests: one doctor list (config\doctors.json v2) shared by both tabs; migration from the old two-file layout.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'core\SlotPlan.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
$bom = New-Object Text.UTF8Encoding($true)
function New-Root { $r = Join-Path ([IO.Path]::GetTempPath()) ('nctest_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force (Join-Path $r 'config') | Out-Null; $r }
function W([string]$Path, [string]$Text) { [IO.File]::WriteAllText($Path, $Text, $bom) }
function D($n, $y) { [pscustomobject]@{ Name = $n; Year = $y } }
$tmps = @()
try {
    # res-migrate-years / res-migrate-once
    $r = New-Root; $tmps += $r
    W "$r\config\doctors.json" '{ "doctors": ["가상A","가상B"], "last": "가상B" }'
    W "$r\config\settings.json" '{"emr":{"doctorName":"가상주인"},"caseTally":{"ownerYear":2,"residents":[{"name":"가상A","year":3},{"name":"가상C","year":1}],"autoStart":false}}'
    T 'res-migrate-first' (ConvertTo-ResidentListV2 $r) $true
    $dl = Import-ResidentList $r
    T 'res-migrate-years' @($dl.Doctors | ForEach-Object { "$($_.Name)/$($_.Year)" }) @('가상A/3', '가상B/0', '가상C/1')
    T 'res-migrate-last' $dl.Last '가상B'
    $s = Get-Content "$r\config\settings.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    T 'res-migrate-settings' @([bool]$s.caseTally.PSObject.Properties['residents'], $s.caseTally.ownerYear, $s.emr.doctorName) @($false, 2, '가상주인')
    T 'res-migrate-backup' @(Get-ChildItem "$r\config\backup" -File).Count 2
    $before = (Get-Content "$r\config\doctors.json" -Raw -Encoding UTF8)
    T 'res-migrate-once' (ConvertTo-ResidentListV2 $r) $false
    T 'res-migrate-once-same' (Get-Content "$r\config\doctors.json" -Raw -Encoding UTF8) $before
    # owner never stored
    $r = New-Root; $tmps += $r
    W "$r\config\doctors.json" '{ "doctors": ["가상주인","가상A"], "last": "" }'
    W "$r\config\settings.json" '{"emr":{"doctorName":"가상주인"},"caseTally":{}}'
    [void](ConvertTo-ResidentListV2 $r)
    T 'res-migrate-no-owner' @((Import-ResidentList $r).Doctors | ForEach-Object { $_.Name }) @('가상A')
    # round trip + BOM
    $r = New-Root; $tmps += $r
    Save-ResidentList $r @((D ' 가상A ' 3), (D '' 1), (D '가상B' 2)) '가상B'
    $b = [IO.File]::ReadAllBytes("$r\config\doctors.json")
    T 'res-roundtrip' @((@((Import-ResidentList $r).Doctors | ForEach-Object { "$($_.Name)/$($_.Year)" }) -join '|'), (Import-ResidentList $r).Last, $b[0], $b[1], $b[2]) @('가상A/3|가상B/2', '가상B', 239, 187, 191)
    W "$r\config\doctors.json" '{ "doctors": ['
    T 'res-broken' @((Import-ResidentList $r).Doctors.Count, (Import-ResidentList $r).Last) @(0, '')
    T 'res-missing' @((Import-ResidentList (New-Root)).Doctors.Count) @(0)
    # res-order
    $list = @((D 'C' 1), (D 'A' 3), (D 'F' 2), (D 'D' 0), (D 'E' 3))
    T 'res-order' @(Get-ResidentOrder $list 'B' 2 | ForEach-Object { $_.Name }) @('A', 'E', 'B', 'F', 'C', 'D')
    T 'res-order-owner-flag' @(Get-ResidentOrder $list 'B' 2 | Where-Object { $_.Owner } | ForEach-Object { $_.Name }) @('B')
    T 'res-order-no-me' @(Get-ResidentOrder $list 'B' 2 | Where-Object { $_.Name -match '\(나\)' }).Count 0
    # res-owner-not-deletable
    $rm = Remove-Resident $list 'B' 'B'; T 'res-owner-not-deletable' @($rm.Doctors.Count, [bool]$rm.Problem) @(5, $true)
    $rm = Remove-Resident $list 'A' 'B'; T 'res-remove' @($rm.Doctors.Count, [bool]$rm.Problem) @(4, $false)
    $ad = Add-Resident $list ' G ' 1 'B'; T 'res-add' @($ad.Doctors.Count, $ad.Doctors[-1].Name, $ad.Doctors[-1].Year, $ad.Problem) @(6, 'G', 1, '')
    T 'res-add-dup' (Add-Resident $list 'A' 1 'B').Problem '이미 목록에 있는 이름입니다.'
    T 'res-add-owner' (Add-Resident $list 'B' 1 'B').Problem '내 이름은 이미 목록에 있습니다.'
    T 'res-add-empty' (Add-Resident $list '  ' 1 'B').Problem '이름을 입력하세요.'
    T 'res-set-year' ((Set-ResidentYear $list 'C' 3 | Where-Object { $_.Name -eq 'C' }).Year) 3
    # res-one-source: both tabs read the same ordered list
    $r = New-Root; $tmps += $r
    Save-ResidentList $r @((D '가상C' 1), (D '가상A' 3)) ''
    $cfg = [pscustomobject]@{ Root = $r; DoctorName = '가상주인'; CaseTally = [pscustomobject]@{ ownerYear = 2 } }
    $slot = @((Get-DoctorChoices $cfg) | ForEach-Object { $_.Name })
    $case = @((Get-ResidentRows $cfg) | ForEach-Object { $_.Name })
    T 'res-one-source' $slot $case
    T 'res-one-source-order' $slot @('가상A', '가상주인', '가상C')
    T 'res-slot-pinned-owner' @((Get-DoctorChoices $cfg) | Where-Object { $_.Pinned } | ForEach-Object { $_.Name }) @('가상주인')
    # owner without a name yet: not listed in the picker
    $cfg2 = [pscustomobject]@{ Root = $r; DoctorName = ''; CaseTally = [pscustomobject]@{} }
    T 'res-slot-noowner' @((Get-DoctorChoices $cfg2) | ForEach-Object { $_.Name }) @('가상A', '가상C')
} finally { foreach ($x in $tmps) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue } }
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n RESIDENTS CHECKS PASSED" -ForegroundColor Green }
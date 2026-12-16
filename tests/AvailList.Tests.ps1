# AvailList tests: the "가능한 시간" list built from Find-Slots output (pure functions; fake schedule only).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'core\AvailList.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
$cfg = [pscustomobject]@{ Work = @(, @('09:00', '12:30') + , @('13:30', '18:00')); Weekdays = @(1, 2, 3, 4, 5); Holidays = @(); HolidayAdd = @(); HolidayRemove = @(); SlotGrid = 30 }
$cfg.Work = @(@('09:00', '12:30'), @('13:30', '18:00'))
$d1 = [datetime]'2027-12-16'; $d2 = [datetime]'2027-12-17'   # Thursday, Friday
$now0 = [datetime]'2027-12-01 08:00'
function Day($d, $h1, $m1, $h2, $m2, $kind = 'appt') { New-Busy ($d.Date.AddHours($h1).AddMinutes($m1)) ($d.Date.AddHours($h2).AddMinutes($m2)) $kind }
function Slots($days, $minutes, $busy) { @(Find-Slots $days[0] $days.Count ([timespan]::FromMinutes($minutes)) $busy $cfg) }
function Starts($it) { @($it.Starts | ForEach-Object { $_.ToString('HH:mm') }) }

# avail-min-length: a 30-minute gap is too short for a 60-minute visit
$s = Slots @($d1) 60 @((Day $d1 9 30 12 30), (Day $d1 13 30 18 0))
T 'avail-min-length' @(Get-AvailItems $s 60 $now0 0 $cfg).Count 0
# avail-basic
$s = Slots @($d1) 60 @((Day $d1 13 30 18 0))
$it = @(Get-AvailItems $s 60 $now0 0 $cfg)
T 'avail-basic-count' $it.Count 1
T 'avail-basic-text' (Format-AvailItem $it[0]) '12/16(목) 09:00~12:30  3시간 30분'
T 'avail-basic-starts' (Starts $it[0]) @('09:00', '10:00', '11:00')
T 'avail-starts-text' (Format-AvailStarts $it[0] 60) '이 안에서 60분 진료 시작 가능: 09:00, 10:00, 11:00'
# avail-45: starts from the gap start, step = visit length (same as Candidates)
$s = Slots @($d1) 45 @((Day $d1 10 30 18 0))
$it = @(Get-AvailItems $s 45 $now0 0 $cfg)
T 'avail-45' (Starts $it[0]) @('09:00', '09:45')
T 'avail-45-same-as-candidates' (Starts $it[0]) @($s[0].Candidates | ForEach-Object { $_.Start.ToString('HH:mm') })
# avail-past: starts before Now are dropped
$s = Slots @($d1) 60 @((Day $d1 13 30 18 0))
$it = @(Get-AvailItems $s 60 ([datetime]'2027-12-16 10:00') 0 $cfg)
T 'avail-past' (Starts $it[0]) @('10:00', '11:00')
$it = @(Get-AvailItems $s 60 ([datetime]'2027-12-16 13:00') 0 $cfg)
T 'avail-past-all' $it.Count 0
# avail-halffilter: 1 = morning only, 2 = afternoon only
$s = Slots @($d1) 60 @()
T 'avail-half-all' @(Get-AvailItems $s 60 $now0 0 $cfg).Count 2
$am = @(Get-AvailItems $s 60 $now0 1 $cfg); T 'avail-half-am' @($am.Count, $am[0].Start.ToString('HH:mm')) @(1, '09:00')
$pm = @(Get-AvailItems $s 60 $now0 2 $cfg); T 'avail-half-pm' @($pm.Count, $pm[0].Start.ToString('HH:mm')) @(1, '13:30')
# avail-excluded: an excluded half-day (session block) and a holiday give nothing
$s = Slots @($d1) 60 @((Day $d1 9 0 18 0 'session'))
T 'avail-excluded-session' @(Get-AvailItems $s 60 $now0 0 $cfg).Count 0
$cfgH = $cfg.PSObject.Copy(); $cfgH.Holidays = @('2027-12-16')
$s = @(Find-Slots $d1 1 ([timespan]::FromMinutes(60)) @() $cfgH)
T 'avail-excluded-holiday' @(Get-AvailItems $s 60 $now0 0 $cfgH).Count 0
# avail-sorted: two days, two gaps each, date then time
$s = Slots @($d1, $d2) 60 @((Day $d1 10 30 11 30), (Day $d2 11 0 12 0))
$it = @(Get-AvailItems $s 60 $now0 0 $cfg)
T 'avail-sorted' @($it | ForEach-Object { '{0:MM-dd} {1:HH:mm}' -f $_.Date, $_.Start }) @('12-16 09:00', '12-16 11:30', '12-16 13:30', '12-17 09:00', '12-17 13:30')
$sw = @($s[1], $s[0])   # input out of order
T 'avail-sorted-input' @(Get-AvailItems $sw 60 $now0 0 $cfg | ForEach-Object { '{0:MM-dd}' -f $_.Date } | Select-Object -First 1) @('12-16')
# avail-empty / avail-pending-day
T 'avail-empty' (Get-AvailEmptyText) '이 기간에 가능한 시간이 없습니다'
$s = Slots @($d1, $d2) 60 @()
T 'avail-pending-day' @(Get-AvailItems $s 60 $now0 0 $cfg @{ '2027-12-16' = $true } | ForEach-Object { '{0:MM-dd}' -f $_.Date } | Select-Object -Unique) @('12-17')
T 'avail-null-input' @(Get-AvailItems $null 60 $now0 0 $cfg).Count 0
# format
$s = Slots @($d1) 90 @((Day $d1 10 30 18 0)); $it = @(Get-AvailItems $s 90 $now0 0 $cfg)
T 'avail-format-90' (Format-AvailItem $it[0]) '12/16(목) 09:00~10:30  1시간 30분'
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n AVAIL LIST CHECKS PASSED" -ForegroundColor Green }
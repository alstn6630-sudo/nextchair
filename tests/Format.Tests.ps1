# Format tests: the [결과 복사] text, including that day's appointments (names/numbers go to the clipboard only). Fake patients.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'ui\Format.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join "`n"); $e = ($Expected -join "`n")
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
$d = [datetime]'2027-12-16'
function Day($cands, $free) { [pscustomobject]@{ Date = $d; Reason = $null; Candidates = @($cands | ForEach-Object { New-Interval ([datetime]$_) ([datetime]$_).AddMinutes(60) }); Free = @($free) } }
$day = Day @('2027-12-16 09:00') @((New-Interval ([datetime]'2027-12-16 09:00') ([datetime]'2027-12-16 10:30')))
function Lines($txt) { @($txt -split "`r?`n") }
function Appt($h, $m, $name, $no, $plan) { New-Busy ($d.AddHours($h).AddMinutes($m)) ($d.AddHours($h).AddMinutes($m + 30)) 'appt' -Name $name -PtNo $no -Plan $plan }
$base = Format-SlotResult @($day) 60 @{}
# copy-noblocks: regression, not one character different
T 'copy-noblocks' (Format-SlotResult @($day) 60 @{} @()) $base
T 'copy-noblocks-omitted' (Format-SlotResult @($day) 60 @{}) $base
# copy-appts
$t1 = Format-SlotResult @($day) 60 @{} @((Appt 10 30 '가상환자' '99000001' '크라운 프렙'))
T 'copy-appts' (Lines $t1)[-1] '               예약: 10:30 가상환자(99000001) 크라운 프렙'
# copy-appts-two: time order, joined by ' / '
$t2 = Format-SlotResult @($day) 60 @{} @((Appt 14 0 '가상B' '99000002' '인상'), (Appt 10 30 '가상환자' '99000001' '크라운 프렙'))
T 'copy-appts-two' (Lines $t2)[-1] '               예약: 10:30 가상환자(99000001) 크라운 프렙 / 14:00 가상B(99000002) 인상'
# copy-unread: plan unreadable
$t3 = Format-SlotResult @($day) 60 @{} @((Appt 10 30 '가상환자' '99000001' '(판독 불가)'))
T 'copy-unread' (Lines $t3)[-1] '               예약: 10:30 가상환자(99000001)'
$t3b = Format-SlotResult @($day) 60 @{} @((Appt 10 30 '(판독 불가)' '(판독 불가)' '(판독 불가)'))
T 'copy-unread-all' (Lines $t3b)[-1] '               예약: 10:30 (판독 불가)'
# copy-excel: no name/number (Excel export)
$t4 = Format-SlotResult @($day) 60 @{} @((New-Busy ($d.AddHours(10.5)) ($d.AddHours(11)) 'appt'))
T 'copy-excel' (Lines $t4)[-1] '               예약: 10:30 예약'
# other days / kinds are not listed
$other = Appt 10 30 '가상환자' '99000001' '인상'; $other.Start = $other.Start.AddDays(1); $other.End = $other.End.AddDays(1)
T 'copy-other-day' (Format-SlotResult @($day) 60 @{} @($other)) $base
$sess = New-Busy ($d.AddHours(13.5)) ($d.AddHours(18)) 'session' -Label '오후 신환'
T 'copy-session-not-listed' (Format-SlotResult @($day) 60 @{} @($sess)) $base
# a day with no free time still lists its appointments; note line stays last
$full = [pscustomobject]@{ Date = $d; Reason = 'full'; Candidates = @(); Free = @() }
$t5 = Format-SlotResult @($full) 60 @{ '2027-12-16' = '오후 신환 제외' } @((Appt 10 30 '가상환자' '99000001' '인상'))
$l5 = Lines $t5
T 'copy-full-day' @($l5[-3], $l5[-2], $l5[-1]) @('2027-12-16 (목)   - 빈 시간 없음', '               예약: 10:30 가상환자(99000001) 인상', '               ※ 오후 신환 제외')
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n FORMAT CHECKS PASSED" -ForegroundColor Green }
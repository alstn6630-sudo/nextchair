# Run: powershell -NoProfile -File tests\Core.Tests.ps1   (exit code 0 = all pass)
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1')
. (Join-Path $root 'io\Config.ps1')
$cfg = Import-SlotConfig $root
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0

function T([string]$Name, $Actual, $Expected) {
    $script:n++
    $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
function D([string]$s) { [datetime]::ParseExact($s, 'yyyy-MM-dd HH:mm', $null) }
function Hm($cands) { @($cands | ForEach-Object { $_.Start.ToString('HH:mm') }) }
function Slots([string]$day, [int]$min, $busy, [int]$days = 1) {
    @(Find-Slots ([datetime]::Parse($day)) $days ([timespan]::FromMinutes($min)) $busy $cfg)
}
$Mon = '2027-01-04'   # Monday, not a holiday

# 1 free 15-17, 1h -> 15:00,16:00  (busy 9-15 and 17-18, 13:30..)
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 12:30")), (New-Busy (D "$Mon 13:30") (D "$Mon 15:00")), (New-Busy (D "$Mon 17:00") (D "$Mon 18:00")))
T '1' (Hm (Slots $Mon 60 $busy)[0].Candidates) @('15:00','16:00')
# 2 free 13:30-15:30 -> 13:30,14:30
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 12:30")), (New-Busy (D "$Mon 15:30") (D "$Mon 18:00")))
T '2' (Hm (Slots $Mon 60 $busy)[0].Candidates) @('13:30','14:30')
# 3 only 30 min free -> none
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 12:00")), (New-Busy (D "$Mon 12:30") (D "$Mon 18:00")))
T '3' (Hm (Slots $Mon 60 $busy)[0].Candidates) @()
# 4 free 16:30-18:00, 1h -> 16:30 only
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 12:30")), (New-Busy (D "$Mon 13:30") (D "$Mon 16:30")))
T '4' (Hm (Slots $Mon 60 $busy)[0].Candidates) @('16:30')
# 5 lunch boundary: morning free 12:00-12:30 plus afternoon free; not joined
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 12:00")), (New-Busy (D "$Mon 14:00") (D "$Mon 18:00")))
T '5' (Hm (Slots $Mon 60 $busy)[0].Candidates) @()
T '5b' (Hm (Slots $Mon 30 $busy)[0].Candidates) @('12:00','13:30')
# 6 busy outside working hours clipped
$busy = @((New-Busy (D "$Mon 08:30") (D "$Mon 09:30")), (New-Busy (D "$Mon 12:00") (D "$Mon 14:00")))
T '6' (Hm (Slots $Mon 60 $busy)[0].Candidates) @('09:30','10:30','14:00','15:00','16:00','17:00')
# 7 overlapping / contained / touching busy blocks
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 10:00")), (New-Busy (D "$Mon 10:00") (D "$Mon 11:00")), (New-Busy (D "$Mon 09:30") (D "$Mon 10:30")), (New-Busy (D "$Mon 10:00") (D "$Mon 10:15")))
T '7' (Hm (Slots $Mon 60 $busy)[0].Candidates | Select-Object -First 2) @('11:00','13:30')
T '7b' (@(Merge-Intervals @((New-Interval (D "$Mon 09:00") (D "$Mon 10:00")), (New-Interval (D "$Mon 10:00") (D "$Mon 11:00")))).Count) @(1)
# 8 duplicate busy same as single
$one = @((New-Busy (D "$Mon 09:00") (D "$Mon 12:30")))
$dup = @($one[0], $one[0], $one[0])
T '8' (Hm (Slots $Mon 60 $dup)[0].Candidates) (Hm (Slots $Mon 60 $one)[0].Candidates)
# 9 all-day closed
$busy = @((New-Busy (D "$Mon 00:00") (D "$Mon 00:00").AddDays(1) 'closed'))
$r = (Slots $Mon 60 $busy)[0]
T '9' @($r.Candidates.Count, $r.Reason) @(0, 'closed')
# 10 busy spanning midnight (Fri 18:00 -> Sun 12:00): Friday after 18 irrelevant, Monday unaffected
$fri = '2027-01-08'
$busy = @((New-Busy (D "$fri 17:00") (D '2027-01-10 12:00') 'closed'))
$rs = Slots $fri 60 $busy 3
T '10' @((Hm $rs[0].Candidates)) @('09:00','10:00','11:00','13:30','14:30','15:30')
# 11 holiday / override
$rs = Slots '2027-01-01' 60 @(); T '11' @($rs[0].Reason, $rs[0].Candidates.Count) @('holiday', 0)
$cfg2 = $cfg.PSObject.Copy(); $cfg2.HolidayRemove = @('2027-01-01'); $cfg2.HolidayAdd = @('2027-01-04')
$r1 = @(Find-Slots ([datetime]'2027-01-01') 1 ([timespan]::FromMinutes(60)) @() $cfg2)[0]
$r2 = @(Find-Slots ([datetime]'2027-01-04') 1 ([timespan]::FromMinutes(60)) @() $cfg2)[0]
T '11b' @(($r1.Candidates.Count -gt 0), $r2.Reason) @($true, 'holiday')
# 12 weekend
$rs = Slots '2027-01-02' 60 @(); T '12' @($rs[0].Reason, $rs[0].Candidates.Count) @('weekend', 0)
# 13 range crosses year
$rs = Slots '2026-12-28' 60 @() 7; T '13' @($rs.Count, $rs[4].Date.ToString('yyyy-MM-dd')) @(7, '2027-01-01')
# 14 duration longer than any block
$r = (Slots $Mon 300 @())[0]; T '14' @($r.Candidates.Count, $r.Reason) @(0, 'full')
# 15 non multiple of 30 (45 min)
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 12:30")), (New-Busy (D "$Mon 13:30") (D "$Mon 18:00")))
T '15' (Hm (Slots $Mon 45 @((New-Busy (D "$Mon 11:00") (D "$Mon 18:00"))))[0].Candidates) @('09:00','09:45')
# 16 no busy, 1h
T '16' (Hm (Slots $Mon 60 @())[0].Candidates) @('09:00','10:00','11:00','13:30','14:30','15:30','16:30')

# grid rule: free 09:10-12:30, 60 min -> starts on :00/:30 grid
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 09:10")), (New-Busy (D "$Mon 13:30") (D "$Mon 18:00")))
T 'grid1' (Hm (Slots $Mon 60 $busy)[0].Candidates) @('09:30','10:30','11:30')
# grid rule: free 09:40-10:40, 60 min -> 10:00 does not fit (10:00-11:00 > 10:40): none in that gap
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 09:40")), (New-Busy (D "$Mon 10:40") (D "$Mon 18:00")))
T 'grid2' (Hm (Slots $Mon 60 $busy)[0].Candidates) @()
# grid off (0): anchored at 09:10
$c0 = $cfg.PSObject.Copy(); $c0.SlotGrid = 0
$busy = @((New-Busy (D "$Mon 09:00") (D "$Mon 09:10")), (New-Busy (D "$Mon 10:10") (D "$Mon 18:00")))
T 'grid0' (Hm (Find-Slots ([datetime]::Parse($Mon)) 1 ([timespan]::FromMinutes(60)) $busy $c0)[0].Candidates) @('09:10')
# busy blocks carry optional patient text (memory only); text never changes free-time results
$b0 = New-Busy (D "$Mon 09:00") (D "$Mon 09:30") 'appt'
T 'busy-null' @(($null -eq $b0.Name), ($null -eq $b0.PtNo), ($null -eq $b0.Plan), ($null -eq $b0.Memo), ($null -eq $b0.Label)) @($true, $true, $true, $true, $true)
$b1 = New-Busy (D "$Mon 09:00") (D "$Mon 09:30") 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan '크라운' -Memo ''
T 'busy-fields' @($b1.Kind, $b1.Name, $b1.PtNo, $b1.Plan, ($b1.Memo -eq '')) @('appt', 'ZZ테스트', '99887766', '크라운', $true)
$plain = @((New-Busy (D "$Mon 09:00") (D "$Mon 10:10") 'appt'), (New-Busy (D "$Mon 13:30") (D "$Mon 15:00") 'appt'))
$texty = @($plain | ForEach-Object { New-Busy $_.Start $_.End 'appt' -Name '(판독 불가)' -PtNo '(판독 불가)' -Plan '(판독 불가)' -Memo '(판독 불가)' })
$sk = { param($r) (@($r) | ForEach-Object { "$($_.Reason)|$((Hm $_.Candidates) -join ' ')|" + ((@($_.Free) | ForEach-Object { $_.Start.ToString('HH:mm') + '-' + $_.End.ToString('HH:mm') }) -join ' ') }) -join ';' }
T 'text-no-effect' (& $sk (Slots $Mon 60 $texty 5)) (& $sk (Slots $Mon 60 $plain 5))
if ($script:fail -eq 0) { Write-Host "ALL $($script:n) CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }




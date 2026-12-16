# EMR row merge / session block tests (synthetic; no EMR access).
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\EmrAutomation.ps1'); . (Join-Path $root 'io\ScreenReader.ps1'); . (Join-Path $root 'io\SessionReader.ps1'); . (Join-Path $root 'io\FastEmr.ps1'); . (Join-Path $root 'io\TabSwitch.ps1'); . (Join-Path $root 'io\Credential.ps1'); . (Join-Path $root 'io\Flow.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
$cfg = Import-SlotConfig $root
function New-TestRow($s, $e, $no, $nm) { [pscustomobject]@{ Start = [timespan]$s; End = [timespan]$e; Y = 0; Name = $nm; PtNo = $no; Plan = ''; Memo = '' } }
$p1 = @((New-TestRow '09:00' '09:30' '11111111' 'A'), (New-TestRow '09:00' '09:30' '22222222' 'B'))
$acc = @(Merge-EmrPageRows @() $p1); T 'merge-same-page-keeps-both' $acc.Count 2
T 'merge-overlap-dropped' @(Merge-EmrPageRows $acc @((New-TestRow '09:00' '09:30' '22222222' 'B'), (New-TestRow '10:00' '10:30' '33333333' 'C'))).Count 3
$da = @([pscustomobject]@{ Start = [timespan]'09:00'; End = [timespan]'09:30'; Y = 0; Name = 'A'; PtNo = '11111111'; Plan = ''; Memo = ''; Dept = '' })
$db = @([pscustomobject]@{ Start = [timespan]'09:00'; End = [timespan]'09:30'; Y = 0; Name = 'A'; PtNo = '11111111'; Plan = ''; Memo = ''; Dept = 'PR' })
T 'merge-dept-filled-from-repeat' @(Merge-EmrPageRows $da $db)[0].Dept 'PR'
T 'merge-dept-kept' @(Merge-EmrPageRows $db $da)[0].Dept 'PR'
T 'merge-dept-absent-prop-ok' @(Merge-EmrPageRows $acc @((New-TestRow '09:00' '09:30' '22222222' 'B'))).Count 2
T 'merge-name-fallback' @(Merge-EmrPageRows $acc @((New-TestRow '09:00' '09:30' '(판독 불가)' 'B'))).Count 2
T 'merge-fully-unread-dropped' @(Merge-EmrPageRows $acc @((New-TestRow '09:00' '09:30' '(판독 불가)' '(판독 불가)'))).Count 2
T 'merge-new-patient-same-time' @(Merge-EmrPageRows $acc @((New-TestRow '09:00' '09:30' '44444444' 'D'))).Count 3
T 'merge-each-acc-once' @(Merge-EmrPageRows $acc @((New-TestRow '09:00' '09:30' '(판독 불가)' '(판독 불가)'), (New-TestRow '09:00' '09:30' '(판독 불가)' '(판독 불가)'), (New-TestRow '09:00' '09:30' '(판독 불가)' '(판독 불가)'))).Count 3
# unreadable rows: only the page just before can hold their repeat
function New-PageRow($s, $e, $no, $nm, $pg) { $r = New-TestRow $s $e $no $nm; $r | Add-Member -NotePropertyName Page -NotePropertyValue $pg; $r }
$u = '(판독 불가)'; $pa = @(Merge-EmrPageRows @() @((New-PageRow '09:00' '09:30' $u $u 0)))
T 'merge-unread-next-page' @(Merge-EmrPageRows $pa @((New-PageRow '09:00' '09:30' $u $u 1))).Count 1
T 'merge-unread-far-page' @(Merge-EmrPageRows $pa @((New-PageRow '09:00' '09:30' $u $u 2))).Count 2
$pr = @(Merge-EmrPageRows @() @((New-PageRow '09:00' '09:30' '11111111' 'A' 0)))
T 'merge-readable-far-page' @(Merge-EmrPageRows $pr @((New-PageRow '09:00' '09:30' '11111111' 'A' 2))).Count 1
# which EMR window the free-slot lookup may drive (never 환자진료 / chart, never a guess between two)
function P($id, $t) { [pscustomobject]@{ Id = $id; MainWindowTitle = $t; MainWindowHandle = [IntPtr]($id * 10) } }
$m = '가상의사  [REAL] 가상 치과병원 - [EMR Main]'; $c = '가상의사  [REAL] 가상 치과병원 - [환자진료]'; $rl = '가상의사  [REAL] 가상 치과병원 - [외래예약리스트]'
$pk = { param($ps, $pref) $r = Select-SlotEmrProcess $ps $pref; "$(if ($r.Proc) { $r.Proc.Id } else { 0 })/$($r.Reason)" }
T 'pick-one' (& $pk @((P 1 $m), (P 2 $c)) 0) '1/'
T 'pick-two-ambiguous' (& $pk @((P 1 $m), (P 2 $m)) 0) '0/ambiguous'
T 'pick-two-preferred' (& $pk @((P 1 $m), (P 2 $m)) 2) '2/'
T 'pick-pref-chart-refused' (& $pk @((P 1 $m), (P 2 $c)) 2) '1/'
T 'pick-resv-list' (& $pk @((P 1 $m), (P 2 $rl)) 0) '2/'
T 'pick-only-chart' (& $pk @((P 2 $c)) 0) '0/window'
T 'pick-login-only' (& $pk @((P 3 '로그인')) 0) '0/window'
T 'pick-chart-name-in-user-part' (& $pk @((P 4 '진료부  [REAL] 가상 치과병원 - [EMR Main]')) 0) '4/'
T 'ocr-fit' @((Get-OcrFitFactor 5000 900 10000), ([math]::Round((Get-OcrFitFactor 12000 900 10000) * 12000)), (Get-OcrFitFactor 100 100 0)) @(1, 9999, 1)
T 'ptno-valid' @((Test-EmrPtNoValid '123456'), (Test-EmrPtNoValid '12345'), (Test-EmrPtNoValid '12a4'), (Test-EmrPtNoValid '(판독 불가)')) @($true, $false, $false, $false)
$sb = New-SessionBusy ([datetime]'2027-01-05') 0 'assist' $cfg
T 'sess-am' @($sb.Kind, $sb.Start.ToString('HH:mm'), $sb.End.ToString('HH:mm'), $sb.Label) @('session', '09:00', '12:30', '오전 Assist')
T 'sess-pm-newpt' (New-SessionBusy ([datetime]'2027-01-05') 1 'newpt' $cfg).Label '오후 신환'
T 'sess-closed' (New-SessionBusy ([datetime]'2027-01-05') 0 'closed' $cfg).Label '오전 휴진·휴가'
T 'sess-unknown' (New-SessionBusy ([datetime]'2027-01-05') 1 'unknown' $cfg).Label '오후 판독 불가'
if ($script:fail -eq 0) { Write-Host "ALL $($script:n) EMR ROW CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

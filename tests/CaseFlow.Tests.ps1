# Case tally day read / restore / worker loop tests. Fake EMR functions and a fake clock only; fake patients only.
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
foreach ($f in 'core\Core.ps1', 'io\Config.ps1', 'io\EmrAutomation.ps1', 'io\ScreenReader.ps1', 'io\SessionReader.ps1', 'io\FastEmr.ps1', 'io\TabSwitch.ps1', 'io\Credential.ps1', 'io\Flow.ps1',
                 'core\CaseCore.ps1', 'io\CaseStore.ps1', 'io\EmrLock.ps1', 'io\EmrDateTyped.ps1', 'io\AgentCursor.ps1', 'io\CaseFlow.ps1') { . (Join-Path $root $f) }
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
$cfg = Import-SlotConfig $root
$cfg.DoctorName = 'ZZ의사'
function Get-Stage([scriptblock]$Block) { try { & $Block; $null } catch { $_.Exception.Data['Stage'] } }

# ---------------- Read-CaseDay with fake EMR functions ----------------
$script:calls = New-Object System.Collections.ArrayList
function Add-Call($s) { [void]$script:calls.Add($s) }
# the real Open-EmrReservationList with -NoLogin never signs in when the window is gone (M2 #1)
$realOpen = ${function:Open-EmrReservationList}
function Get-EmrProcess($Cfg) { $null }; function Start-EmrLogin($Cfg, $Log) { Add-Call 'login' }
T 'open-nologin-window' @((Get-Stage { & $realOpen $cfg { param($m) } @{} -NoLogin }), @($script:calls | Where-Object { $_ -eq 'login' }).Count) @('window', 0)
$script:proc = [pscustomobject]@{ Id = 1; MainWindowHandle = [IntPtr]5 }
function Get-EmrProcess($Cfg) { $script:proc }
function Test-EmrPopupOpen($Cfg) { $script:popup }
function Test-EmrLocked($Cfg) { $false }
function Start-EmrLogin($Cfg, $Log) { Add-Call 'login' }
function Initialize-CuaDaemon($Cfg) { }
function Open-EmrReservationList($Cfg, $Log, $State, [switch]$NoLogin) { Add-Call "open:$([bool]$NoLogin)"; if (-not $State.PrevTab) { $State.PrevTab = 'EMR Main' }; [pscustomobject]@{} }
function Get-FrontEmrScreen($Cfg) { 'dept' }
function Get-FrontEmrTabName($Cfg) { $null }
function Switch-EmrScreen($Cfg, $Which) { Add-Call "switch:$Which" }
function Get-EmrScreen($Cfg) { [pscustomobject]@{ Pid = 1; Hwnd = 7 } }
$script:origN = 0
$script:initThrow = $false
function Initialize-EmrDoctorScreen($Cfg, $Scr, $State) { Add-Call 'init'; $script:origN++; $State.Orig = [pscustomobject]@{ ClnDr = $false; Doctor = "D$($script:origN)" }; if ($script:initThrow) { throw (New-EmrError 'screen' 'x') }; $State.Orig }
function Get-EmrFastHandles($Cfg, $Scr) { [pscustomobject]@{ Pid = [uint32]1; Form = [IntPtr]7; Picker = [IntPtr]8; Left = [IntPtr]9; Right = [IntPtr]10; Search = [IntPtr]11 } }
$script:pickerDate = [datetime]'2026-12-07'
function Get-EmrFastDate($H) { $script:pickerDate }
function Set-EmrDate($H, $Target) { Add-Call ('date:' + ([datetime]$Target).ToString('MM-dd')); $script:onClickSeen = [bool]$H.OnClick; $script:pickerDate = [datetime]$Target; $false }
function Invoke-EmrFastSearch($H) { Add-Call 'search'; $false }
function Read-EmrDayFast($H, $Day) { @(New-Busy ($Day.AddHours(9)) ($Day.AddHours(9.5)) 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan 'cr prep' -Memo 'ZZ비밀메모') }
function Update-AgentCursorVisibility($h) { $true }
$script:starts = 0
function Start-AgentCursor($Cfg, $Session, $EmrHwnd) { $script:starts++; $script:AgentCursor.Session = $Session }
function Restore-EmrDoctorScreen($Cfg, $Orig) { Add-Call "doctor:$($Orig.Doctor)" }
function Select-EmrTab($Cfg, $Label, $Row = 'tab', $ProcId = 0) { Add-Call "tab:$Label" }

$script:proc = $null; $script:popup = $false; $script:calls.Clear()
$sess = @{ Captured = $false }
T 'readday-no-login' @((Get-Stage { Read-CaseDay $cfg ([datetime]'2026-12-01') $sess }), @($script:calls | Where-Object { $_ -in 'open', 'login' }).Count) @('window', 0)
$script:proc = [pscustomobject]@{ Id = 1; MainWindowHandle = [IntPtr]5 }; $script:popup = $true; $script:calls.Clear()
T 'readday-popup-no-click' @((Get-Stage { Read-CaseDay $cfg ([datetime]'2026-12-01') $sess }), @($script:calls | Where-Object { $_ -eq 'init' -or $_ -like 'date:*' }).Count) @('popup', 0)
$script:popup = $false; $script:calls.Clear(); $script:AgentCursor.Session = $null; $script:starts = 0
$sess = @{ Captured = $false }
$r1 = Read-CaseDay $cfg ([datetime]'2026-12-01') $sess; $r2 = Read-CaseDay $cfg ([datetime]'2026-12-02') $sess
T 'readday-reestablish' @(@($script:calls | Where-Object { $_ -eq 'switch:doctor' }).Count, @($script:calls | Where-Object { $_ -eq 'init' }).Count, @($script:calls | Where-Object { $_ -like 'date:*' }).Count, $sess.Orig.Doctor) @(2, 2, 2, 'D1')
T 'readday-result' @($r2.Empty, @($r2.Blocks).Count, $sess.Captured, $sess.OrigDate.ToString('MM-dd'), $script:onClickSeen) @($false, 1, $true, '12-07', $true)
T 'readday-cursor-once' $script:starts 1
T 'readday-open-nologin' @($script:calls | Where-Object { $_ -like 'open:*' } | Select-Object -Unique) @('open:True')
Stop-AgentCursor; [void](Read-CaseDay $cfg ([datetime]'2026-12-03') $sess)
T 'readday-cursor-restarts-after-stop' $script:starts 2

# restore order: date -> doctor/radio -> inner tab -> outer tab (keep in step with Invoke-EmrFlow / Read-EmrRange finally)
$script:calls.Clear(); Restore-CaseSession $cfg $sess
T 'restore-order' (@($script:calls | Where-Object { $_ -notlike 'switch:doctor' }) -join ',') 'date:12-07,doctor:D1,switch:dept,tab:EMR Main'
T 'restore-clears' $sess.Captured $false
$script:calls.Clear(); Restore-CaseSession $cfg $sess; T 'restore-noop-when-not-captured' $script:calls.Count 0

# first call failing midway still keeps what it saw first; a later day does not overwrite it (M2 #2)
$sess = @{ Captured = $false }; $script:origN = 10; $script:pickerDate = [datetime]'2026-12-07'
$script:initThrow = $true; [void](Get-Stage { Read-CaseDay $cfg ([datetime]'2026-12-01') $sess }); $script:initThrow = $false
[void](Read-CaseDay $cfg ([datetime]'2026-12-02') $sess)
T 'readday-first-fail-keeps-orig' @($sess.Orig.Doctor, $sess.Front, $sess.OrigDate.ToString('MM-dd')) @('D11', 'dept', '12-07')

# the EMR window was closed and opened again: the new window's state is recorded and the cursor restarts (M2 #3)
$script:starts = 0; $script:proc = [pscustomobject]@{ Id = 2; MainWindowHandle = [IntPtr]6 }
[void](Read-CaseDay $cfg ([datetime]'2026-12-03') $sess)
T 'readday-new-window-recaptures' @($sess.Orig.Doctor, $sess.Pid, $script:starts) @('D13', 2, 1)
$script:proc = [pscustomobject]@{ Id = 1; MainWindowHandle = [IntPtr]5 }

# ---------------- worker loop with a fake day reader and a fake clock ----------------
$script:clock = [datetime]'2026-12-03 10:00'; $now = { $script:clock }; $sleep = { param($ms) $script:clock = $script:clock.AddMilliseconds($ms) }
$script:read = @(); $script:readAt = @(); $script:restores = 0; $script:failMap = @{}; $script:onRead = $null; $script:order = @()
function Read-CaseDay($Cfg, $Day, $Session) {
    $Session.Captured = $true; $k = $Day.ToString('MM-dd'); $script:read += $k; $script:readAt += $script:clock
    if ($script:onRead) { & $script:onRead $Day }
    if ($script:failMap[$k]) { $st = $script:failMap[$k]; if ($st -eq 'boom') { throw 'boom' }; throw (New-EmrError $st 'x') }
    [pscustomobject]@{ Blocks = @(New-Busy ($Day.AddHours(9)) ($Day.AddHours(9.5)) 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan 'cr prep' -Memo 'ZZ비밀메모'); Empty = $false }
}
$script:restoreLocked = @()
function Restore-CaseSession($Cfg, $Session) { $script:restores++; $script:order += 'restore'; $script:restoreLocked += [bool]$script:EmrLockHeld['Local\nextchair-emr']; $Session.Captured = $false }
function Stop-AgentCursor { $script:order += 'stopcursor' }
$script:allText = New-Object System.Collections.ArrayList
function New-TestRun([string]$Start = '2026-11-30', $Clock = '2026-12-03 10:00', $Tmp = $null) {
    if (-not $Tmp) { $Tmp = Join-Path $env:TEMP ('caseflow_' + [guid]::NewGuid().ToString('N')) }
    $cfg.CaseTally.startDate = $Start; $script:clock = [datetime]$Clock
    $script:read = @(); $script:readAt = @(); $script:restores = 0; $script:onRead = $null; $script:order = @()
    $s = [hashtable]::Synchronized(@{ Stop = $false; Yield = $false; Events = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'; Root = $Tmp; Doctor = 'ZZ의사'; PauseSeconds = 0 })
    $s
}
function Get-Events($s) { $out = @(); $ev = $null; while ($s.Events.TryDequeue([ref]$ev)) { $out += , $ev; if ($ev.Type -in 'log', 'status') { [void]$script:allText.Add("$($ev.Text)") } }; $out }
$script:proc = [pscustomobject]@{ Id = 1; MainWindowHandle = [IntPtr]5 }

$s = New-TestRun; Invoke-CaseWorkerLoop $cfg $s $now $sleep 5
T 'loop-order' ($script:read -join ',') '11-30,12-01,12-02,12-03'
$st = Import-CaseStore $s.Root 'ZZ의사'; T 'loop-saved' @($st.Days['2026-12-02'].Status, $st.Days['2026-12-03'].Status) @('done', 'provisional')
T 'loop-restore-on-idle' $script:restores 1
T 'loop-idle-restore-then-cursor-off' ($script:order -join ',') 'restore,stopcursor'
$ev = Get-Events $s; T 'loop-day-events' @($ev | Where-Object { $_.Type -eq 'day' }).Count 4

# Stop is applied at a day boundary: the day in progress is saved, then restore and 'ended off'
$s = New-TestRun; $script:onRead = { param($d) if ($d.ToString('MM-dd') -eq '12-01') { $s.Stop = $true } }
Invoke-CaseWorkerLoop $cfg $s $now $sleep 10
$ev = Get-Events $s; $st = Import-CaseStore $s.Root 'ZZ의사'
T 'loop-stop-at-boundary' @(($script:read -join ','), $st.Days['2026-12-01'].Status, $script:restores, $ev[-1].Type, $ev[-1].Reason) @('11-30,12-01', 'done', 1, 'ended', 'off')
T 'loop-stop-lock-free' (Enter-EmrLock 0) $true; Exit-EmrLock

# Yield: no reads, no restore, lock released; reading continues after Yield is cleared
$s = New-TestRun; $script:onRead = { param($d) if ($d.ToString('MM-dd') -eq '12-01') { $s.Yield = $true } }
Invoke-CaseWorkerLoop $cfg $s $now $sleep 5
T 'loop-yield-no-restore' @(($script:read -join ','), $script:restores) @('11-30,12-01', 0)
T 'loop-yield-lock-free' (Enter-EmrLock 0) $true; Exit-EmrLock
$s.Yield = $false; $script:onRead = $null; Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'loop-yield-resume' ($script:read -join ',') '11-30,12-01,12-02'
[void](Get-Events $s)

# days reset by the UI while reading is on are picked up again (M3 I3)
Add-CaseDayStatus $s.Root 'ZZ의사' @([datetime]'2026-11-30') 'reset'; $s.Reload = $true; $script:read = @()
Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'loop-reload-after-reset' @(($script:read -join ','), $s.Reload) @('11-30', $false)
[void](Get-Events $s)

# a failed day is counted, the loop moves on; second failure -> Fails 2 -> skipped from then on
$tmp = Join-Path $env:TEMP ('caseflow_' + [guid]::NewGuid().ToString('N')); $script:failMap = @{ '12-01' = 'ocr' }
$s = New-TestRun -Tmp $tmp; Invoke-CaseWorkerLoop $cfg $s $now $sleep 4
$st = Import-CaseStore $tmp 'ZZ의사'
T 'loop-fail-ocr-moves-on' @(($script:read -join ','), $st.Days['2026-12-01'].Status, $st.Days['2026-12-01'].Fails) @('11-30,12-01,12-02,12-03', 'failed', 1)
$s = New-TestRun -Tmp $tmp; Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'loop-fail-ocr-retried' @(($script:read -join ','), (Import-CaseStore $tmp 'ZZ의사').Days['2026-12-01'].Fails) @('12-01', 2)
$s = New-TestRun -Tmp $tmp; Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'loop-fail-ocr-skipped' ($script:read -join ',') '12-03'
[void](Get-Events $s)

# today's read failing is never stored as 'failed' (M1 #10)
$script:failMap = @{ '12-03' = 'ocr' }; $s = New-TestRun -Start '2026-12-03'; Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'loop-today-fail-not-stored' ($null -eq (Import-CaseStore $s.Root 'ZZ의사').Days['2026-12-03']) $true
[void](Get-Events $s)

# an 'ocr' failure while the EMR window is gone is a wait, not a failed day (Review Focus 1)
$script:failMap = @{ '11-30' = 'ocr' }; $s = New-TestRun; $script:onRead = { param($d) $script:proc = $null }
Invoke-CaseWorkerLoop $cfg $s $now $sleep 3
$ev = Get-Events $s
T 'loop-fail-window-gone' @(($null -eq (Import-CaseStore $s.Root 'ZZ의사').Days['2026-11-30']), [bool](@($ev | Where-Object { $_.Type -eq 'log' -and $_.Text -match 'case wait reason=window' }).Count), ($script:readAt[1] - $script:readAt[0]).TotalMinutes) @($true, $true, 1)
$script:proc = [pscustomobject]@{ Id = 1; MainWindowHandle = [IntPtr]5 }

# waits back off 1, 2, 5, 10 minutes
$script:failMap = @{ '11-30' = 'window' }; $s = New-TestRun; Invoke-CaseWorkerLoop $cfg $s $now $sleep 9
T 'loop-wait-backoff' @(for ($i = 1; $i -lt 5; $i++) { ($script:readAt[$i] - $script:readAt[$i - 1]).TotalMinutes }) @(1, 2, 5, 10)
[void](Get-Events $s)

# finishing today's read after midnight: saved as done, not provisional (Review Focus 2)
$script:failMap = @{}; $s = New-TestRun -Start '2026-12-03' -Clock '2026-12-03 23:59:50'; $script:onRead = { param($d) $script:clock = [datetime]'2026-12-04 00:00:05' }
Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'loop-midnight' (Import-CaseStore $s.Root 'ZZ의사').Days['2026-12-03'].Status 'done'
$script:onRead = $null; Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'loop-midnight-new-today-read' ($script:read -join ',') '12-03,12-04'
[void](Get-Events $s)

# idle restore that cannot get the lock: not claimed as restored, cursor kept, tried again in a minute (M2 #5)
$script:failMap = @{}; $s = New-TestRun -Start '2026-12-03'; $script:lockN = 0
$origLock = ${function:Enter-CaseLock}
function Enter-CaseLock($Sync, $TotalMs, [switch]$IgnoreYield) { $script:lockN++; if ($script:lockN -le 1) { Enter-EmrLock 0 } else { $false } }
Invoke-CaseWorkerLoop $cfg $s $now $sleep 2
$ev = Get-Events $s
T 'loop-idle-no-lock' @($script:restores, ($script:order -join ','), [bool](@($ev | Where-Object { $_.Type -eq 'log' -and $_.Text -eq 'case idle restored=0' }).Count), $script:clock.ToString('HH:mm')) @(0, '', $true, '10:01')
Set-Item function:Enter-CaseLock $origLock

# the same unexpected error three times in a row ends the loop (with restore)
$script:failMap = @{ '11-30' = 'boom' }; $s = New-TestRun; Invoke-CaseWorkerLoop $cfg $s $now $sleep 20
$ev = Get-Events $s
T 'loop-crash-three' @(($script:read -join ','), $script:restores, $ev[-1].Type, $ev[-1].Reason) @('11-30,11-30,11-30', 1, 'ended', 'crash')

# a store failure stops the loop (with restore)
$script:failMap = @{}; $origAdd = ${function:Add-CaseDay}
function Add-CaseDay { throw (New-EmrError 'store' 'x') }
$s = New-TestRun; Invoke-CaseWorkerLoop $cfg $s $now $sleep 5
$ev = Get-Events $s
T 'loop-store-fail-stops' @(($script:read -join ','), $script:restores, $ev[-1].Type, $ev[-1].Reason) @('11-30', 1, 'ended', 'store')
Set-Item function:Add-CaseDay $origAdd

T 'loop-restore-always-locked' (@($script:restoreLocked | Where-Object { -not $_ }).Count) 0
T 'loop-log-clean' @($script:allText | Where-Object { $_ -match 'ZZ테스트|99887766|cr prep|ZZ비밀메모' }).Count 0
T 'loop-log-seen' ([bool](@($script:allText | Where-Object { $_ -match '^case day \d\d-\d\d rows=1 unread=0' }).Count)) $true

# ---- Task 7: memo backfill in the worker loop (old days read again once, owner only, new days first) ----
function Seed-Old($tmp, $doc, [string[]]$days) { foreach ($d in $days) { [void](Add-CaseDay $tmp $doc ([datetime]$d) @(New-Busy (([datetime]$d).AddHours(9)) (([datetime]$d).AddHours(9.5)) 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan 'prep') $false ([datetime]'2026-12-02 09:00')) } }
$cfg.DoctorName = 'ZZ의사'
$tmp = Join-Path $env:TEMP ('caseflow_' + [guid]::NewGuid().ToString('N')); Seed-Old $tmp 'ZZ의사' @('2026-11-30', '2026-12-01', '2026-12-02')
$s = New-TestRun -Tmp $tmp; Invoke-CaseWorkerLoop $cfg $s $now $sleep 4
$st = Import-CaseStore $tmp 'ZZ의사'
T 'backfill-loop-reads' ($script:read -join ',') '11-30,12-01,12-02,12-03'
T 'backfill-loop-marked' @($st.Days['2026-11-30'].MemoFilled, $st.Days['2026-12-02'].MemoFilled, $st.Days['2026-12-02'].Status) @($true, $true, 'done')
T 'backfill-loop-memo-saved' @(@($st.Rows | Where-Object { $_.Date.ToString('MM-dd') -eq '11-30' }).Count, (@($st.Rows | Where-Object { $_.Date.ToString('MM-dd') -eq '11-30' })[0]).Memo) @(1, 'ZZ비밀메모')
[void](Get-Events $s)
$s = New-TestRun -Tmp $tmp; Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'backfill-once-loop' ($script:read -join ',') '12-03'
[void](Get-Events $s)
# another resident is selected: nothing is filled in
$tmp2 = Join-Path $env:TEMP ('caseflow_' + [guid]::NewGuid().ToString('N')); Seed-Old $tmp2 'ZZ다른' @('2026-11-30', '2026-12-01', '2026-12-02')
$s = New-TestRun -Tmp $tmp2; $s.Doctor = 'ZZ다른'; Invoke-CaseWorkerLoop $cfg $s $now $sleep 1
T 'backfill-not-for-others' ($script:read -join ',') '12-03'
[void](Get-Events $s)
# a new unread day comes before the backfill
$tmp3 = Join-Path $env:TEMP ('caseflow_' + [guid]::NewGuid().ToString('N')); Seed-Old $tmp3 'ZZ의사' @('2026-11-30')
$s = New-TestRun -Tmp $tmp3; Invoke-CaseWorkerLoop $cfg $s $now $sleep 4
T 'backfill-after-new' ($script:read -join ',') '12-01,12-02,11-30,12-03'
[void](Get-Events $s)
# a backfill read that fails never writes a failed stamp (the day stays done) and is not tried again in this run
$tmp4 = Join-Path $env:TEMP ('caseflow_' + [guid]::NewGuid().ToString('N')); Seed-Old $tmp4 'ZZ의사' @('2026-11-30', '2026-12-01', '2026-12-02'); $script:failMap = @{ '11-30' = 'ocr' }
$s = New-TestRun -Tmp $tmp4; Invoke-CaseWorkerLoop $cfg $s $now $sleep 4
$st = Import-CaseStore $tmp4 'ZZ의사'; $script:failMap = @{}
T 'backfill-fail-no-stamp' @(($script:read -join ','), $st.Days['2026-11-30'].Status, $st.Days['2026-11-30'].Fails, $st.Days['2026-11-30'].MemoFilled) @('11-30,12-01,12-02,12-03', 'done', 0, $false)
[void](Get-Events $s)

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) CASE FLOW CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

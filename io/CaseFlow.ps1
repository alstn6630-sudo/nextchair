# CaseFlow.ps1 - case tally: read one day from the dedicated EMR window, put the EMR back, and the always-on worker loop.
# Runs in the worker runspace. Never signs in or starts the EMR, never presses a message box it does not know,
# never touches the user's mouse or focus (native messages, UIA and cua only). Logs and status texts carry dates,
# counts and reasons only - patient fields stay in the 'day' event (memory) and in CaseStore files.

function Test-EmrPopupOpen($Cfg) {
    $p = Get-EmrProcess $Cfg
    if (-not $p) { return $false }
    [EmrFast]::FindMsgBox([uint32]$p.Id) -ne [IntPtr]::Zero
}

# Reads $Day on the doctor screen. The window state is never assumed: tab, 진료의 option, doctor and date are set again
# every day (a free-slot lookup may have changed them). The user's original state is recorded on the first call only.
function Read-CaseDay($Cfg, [datetime]$Day, [hashtable]$Session) {
    $p = Get-EmrProcess $Cfg
    if (-not $p -and $script:CaseEmrPickReason -eq 'ambiguous') { throw (New-EmrError 'ambiguous' 'More than one EMR window could be the one to use.') }
    if (-not $p -or [IntPtr]$p.MainWindowHandle -eq [IntPtr]::Zero) { throw (New-EmrError 'window' 'EMR Main is not open (or not signed in).') }
    if (Test-EmrPopupOpen $Cfg) { throw (New-EmrError 'popup' 'A message box is open in the EMR; it is left alone.') }
    if (Test-EmrLocked $Cfg) { throw (New-EmrError 'locked' 'The EMR is locked (screen saver).') }
    Initialize-CuaDaemon $Cfg
    $hw = [IntPtr]$p.MainWindowHandle
    if ($Session.Captured -and ($Session.Pid -ne $p.Id -or [IntPtr]$Session.Hwnd -ne $hw)) {   # the EMR was closed and opened again: nothing of the old window applies
        $Session.Captured = $false
        try { Stop-AgentCursor } catch {}
    }
    if (-not $script:AgentCursor.Session) { Start-AgentCursor $Cfg "$($Cfg.CuaSession)" $hw }   # again after an idle stop or a new window
    if (-not $Session.Captured) {   # start a new record; each item below is kept from the first time it is seen
        $Session.Opened = @{ Restored = [IntPtr]::Zero; PrevTab = $null; ProcId = 0 }; $Session.OpenDone = $false; $Session.FrontDone = $false
        $Session.Front = $null; $Session.FrontName = $null; $Session.Orig = $null; $Session.OrigDate = $null
        $Session.Pid = $p.Id; $Session.Hwnd = $hw; $Session.Captured = $true
    }
    # until one opening has succeeded, its record is the session's own (filled before each change, even if it throws)
    $opened = if ($Session.OpenDone) { @{ Restored = [IntPtr]::Zero; PrevTab = $null; ProcId = 0 } } else { $Session.Opened }
    [void](Open-EmrReservationList $Cfg { param($m) } $opened -NoLogin)
    $Session.OpenDone = $true
    if (-not $Session.FrontDone) {
        $Session.Front = Get-FrontEmrScreen $Cfg
        if (-not $Session.Front -and -not $Session.Opened.PrevTab) { $Session.FrontName = Get-FrontEmrTabName $Cfg }
        $Session.FrontDone = $true
    }
    Switch-EmrScreen $Cfg 'doctor'
    $scr = Get-EmrScreen $Cfg
    [void](Update-AgentCursorVisibility ([IntPtr]$scr.Hwnd))   # hidden while covered, before the cua clicks below
    $st = @{ Orig = $null }
    try { [void](Initialize-EmrDoctorScreen $Cfg $scr $st) }
    finally { if ($null -eq $Session.Orig -and $st.Orig) { $Session.Orig = $st.Orig } }   # recorded before it changes anything
    $H = Get-EmrFastHandles $Cfg $scr
    $H | Add-Member -NotePropertyName OnClick -NotePropertyValue ({ param($c) Move-AgentCursorTo ([IntPtr]$c) }) -Force
    if ($null -eq $Session.OrigDate) { $Session.OrigDate = Get-EmrFastDate $H }
    $empty = Set-EmrDate $H $Day
    if (-not $empty) { $empty = Invoke-EmrFastSearch $H }
    if ($empty) { return [pscustomobject]@{ Blocks = @(); Empty = $true } }
    [pscustomobject]@{ Blocks = @(Read-EmrDayFast $H $Day); Empty = $false }
}

# Puts the EMR back as it was before the first Read-CaseDay (best effort). Caller holds the EMR lock.
function Restore-CaseSession($Cfg, [hashtable]$Session) {
    if (-not $Session -or -not $Session.Captured) { return }
    try {
        $p = Get-EmrProcess $Cfg
        if (-not $p -or (Test-EmrPopupOpen $Cfg) -or (Test-EmrLocked $Cfg)) { return }   # nothing safe to do
        $opened = $Session.Opened
        # keep in step with Invoke-EmrFlow / Read-EmrRange finally
        if ($Session.OrigDate) {
            try {
                Switch-EmrScreen $Cfg 'doctor'
                $H = Get-EmrFastHandles $Cfg (Get-EmrScreen $Cfg)
                $H | Add-Member -NotePropertyName OnClick -NotePropertyValue ({ param($c) Move-AgentCursorTo ([IntPtr]$c) }) -Force
                for ($k = 0; $k -lt 2; $k++) { try { [void](Set-EmrDate $H $Session.OrigDate); break } catch { Start-Sleep -Seconds 1 } }
            } catch {}
        }
        try { Restore-EmrDoctorScreen $Cfg $Session.Orig } catch {}
        if ($Session.Front) { try { Switch-EmrScreen $Cfg $Session.Front } catch {} }
        elseif ($Session.FrontName) { try { [void](Select-EmrTab $Cfg $Session.FrontName 'tab' $opened.ProcId) } catch {} }
        if ($opened -and $opened.PrevTab) { try { [void](Select-EmrTab $Cfg $opened.PrevTab 'tab' $opened.ProcId) } catch {} }
        if ($opened -and $opened.Restored -and [IntPtr]$opened.Restored -ne [IntPtr]::Zero) { [EmrWinState]::MinimizeQuiet([IntPtr]$opened.Restored) }
    } catch {
    } finally { $Session.Captured = $false }
}

# Takes the EMR lock in 1-second tries for up to $TotalMs; gives up early on Yield (but not on Stop: stopping needs it).
function Enter-CaseLock($Sync, [int]$TotalMs, [switch]$IgnoreYield) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do {
        if (-not $IgnoreYield -and $Sync.Yield) { return $false }
        if (Enter-EmrLock ([math]::Min(1000, [math]::Max(0, $TotalMs))) ) { return $true }
    } while ($sw.ElapsedMilliseconds -lt $TotalMs)
    $false
}

$script:CaseWaitText = @{ window = 'EMR Main 창이 없어 기다리는 중'; ambiguous = 'EMR 창이 여러 개라 어느 창인지 몰라 기다리는 중 (환자진료 외 EMR 창을 하나만 두세요)'; locked = 'EMR 잠금을 풀면 이어 읽음'; popup = 'EMR에 메시지 창이 떠 있어 기다리는 중'; network = 'EMR 네트워크 오류로 기다리는 중' }

# The always-on loop (design 4.2-4.5). $MaxSteps (tests): loop turns, one turn = one day read or one rest/wait; 0 = endless.
function Invoke-CaseWorkerLoop($Cfg, $Sync, [scriptblock]$Now = { Get-Date }, [scriptblock]$Sleep = $null, [int]$MaxSteps = 0) {
    if (-not $Sleep) {   # sleeps in slices so Stop is seen quickly
        $Sleep = { param($ms) $end = [DateTime]::UtcNow.AddMilliseconds($ms); while ([DateTime]::UtcNow -lt $end -and -not $Sync.Stop) { Start-Sleep -Milliseconds 200 } }.GetNewClosure()
    }
    $root = $Sync.Root; $doc = "$($Sync.Doctor)"
    $pause = if ($null -ne $Sync.PauseSeconds) { [int]$Sync.PauseSeconds } else { [int]$Cfg.CaseTally.pauseSeconds }
    $refresh = [int]$Cfg.CaseTally.todayRefreshMinutes
    $log = { param($t) $Sync.Events.Enqueue(@{ Type = 'log'; Text = "$t" }) }.GetNewClosure()
    $status = { param($t) $Sync.Events.Enqueue(@{ Type = 'status'; Text = "$t" }) }.GetNewClosure()
    $session = @{ Captured = $false }
    $waitUntil = $null; $waitCount = 0; $lastToday = $null; $crashKey = $null; $crashN = 0; $steps = 0
    $skipRun = @{}   # days that failed in this run: retried in the next run, not right away
    $endReason = $null
    $finish = {   # restore (with the lock) and stop the cursor
        param([bool]$HaveLock)
        $got = $HaveLock -or (Enter-CaseLock $Sync 30000 -IgnoreYield)
        if ($got) { try { Restore-CaseSession $Cfg $session } catch {} }
        if ($got -and -not $HaveLock) { Exit-EmrLock }
        try { Stop-AgentCursor } catch {}
        $got
    }
    try {
        $start = ConvertFrom-CaseDateText "$($Cfg.CaseTally.startDate)"
        $owner = "$($Cfg.DoctorName)".Trim()
        $getBack = { if ($doc -and $doc -eq $owner) { $s0 = Import-CaseStore $root $doc; $l = New-Object System.Collections.ArrayList; foreach ($x in @(Get-MemoBackfillDays $s0.Rows $s0.Days $owner)) { [void]$l.Add(([datetime]$x).Date) }; ,$l } else { ,(New-Object System.Collections.ArrayList) } }
        $days = (Import-CaseStore $root $doc).Days
        $back = & $getBack   # old days of the owner whose memo was never read (D18); read once each, after every new day
        & $log 'case on'
        while ($true) {
            if ($MaxSteps -gt 0 -and $steps -ge $MaxSteps) { return }
            if ($Sync.Stop) {
                $ok = & $finish $false
                & $log "case off restored=$([int][bool]$ok)"; $endReason = 'off'; return
            }
            if ($Sync.Reload) { $Sync.Reload = $false; $days = (Import-CaseStore $root $doc).Days; $skipRun = @{}; $back = & $getBack }   # the UI reset days: read them again
            if ($Sync.Yield) { & $status '빈 시간 조회가 끝나길 기다리는 중'; & $Sleep 1000; $steps++; continue }
            $tNow = & $Now
            $pending = @(Get-CasePendingDays $days $start $tNow $Cfg | Where-Object { -not $skipRun.ContainsKey($_.ToString('yyyy-MM-dd')) })
            $todayWork = ($tNow.Date -ge $start.Date) -and (Test-CaseWorkday $tNow.Date $Cfg)
            $act = Get-CaseNextAction $pending $tNow $waitUntil $lastToday $refresh $todayWork
            $isBack = $false
            if ($act.Reason -ne 'backoff' -and $act.Kind -ne 'read' -and $pending.Count -eq 0 -and $back.Count) { $act = [pscustomobject]@{ Kind = 'read'; Date = $back[0]; Until = $null; Reason = 'backfill' }; $isBack = $true }
            if ($act.Kind -ne 'read') {
                if ($act.Kind -eq 'idle') {
                    if ($session.Captured) {   # caught up: put the EMR back once and hide the cursor
                        if (-not (Enter-CaseLock $Sync 30000)) {   # a lookup holds the EMR: try again in a minute, claim nothing
                            & $log 'case idle restored=0'; & $Sleep 60000; $steps++; continue
                        }
                        try { Restore-CaseSession $Cfg $session } catch {} finally { Exit-EmrLock }
                        try { Stop-AgentCursor } catch {}
                        & $log 'case idle restored=1'
                    }
                    & $status ('다 읽음. 다음 확인 ' + ([datetime]$act.Until).ToString('MM-dd HH:mm'))
                }
                $ms = [math]::Max(0.0, (([datetime]$act.Until) - $tNow).TotalMilliseconds)
                & $Sleep ([int][math]::Min($ms, [double][int]::MaxValue)); $steps++; continue
            }
            $day = ([datetime]$act.Date).Date; $key = $day.ToString('yyyy-MM-dd'); $mmdd = $day.ToString('MM-dd')
            if (-not (Enter-CaseLock $Sync 1000)) { & $status '다른 조회가 EMR을 쓰는 중'; $steps++; continue }
            if ($Sync.PreferPid) { $script:CaseEmrPickPid = [int]$Sync.PreferPid }   # the window the user picked in the free-slot lookup
            $readOk = $false
            try {
                & $status ($key + $(if ($isBack) { ' 메모 읽는 중' } else { ' 읽는 중' }))
                $sw = [Diagnostics.Stopwatch]::StartNew()
                $r = Read-CaseDay $Cfg $day $session
                $at = & $Now
                $prov = ($at.Date -eq $day)   # decided when saving: a day finished after midnight is final
                $rows = @(Add-CaseDay $root $doc $day @($r.Blocks) $prov $at)
                $stat = if ($prov) { 'provisional' } elseif ($rows.Count) { 'done' } else { 'empty' }
                $days[$key] = [pscustomobject]@{ Status = $stat; Fails = 0; ReadAt = $at; MemoFilled = $false }
                if ($isBack) { Add-CaseDayStatus $root $doc @($day) 'memo-filled'; $days[$key].MemoFilled = $true; $back.Remove($day) }
                if ($day -eq $at.Date) { $lastToday = $at }   # a read that ended after midnight says nothing about the new today
                $u = (Get-TextReadStats @($r.Blocks)).Unread
                $Sync.Events.Enqueue(@{ Type = 'day'; Date = $day; Rows = $rows; Provisional = $prov; Unread = $u })
                & $log ('case day {0} rows={1} unread={2} t={3}s' -f $mmdd, $rows.Count, $u, [int]$sw.Elapsed.TotalSeconds)
                $waitUntil = $null; $waitCount = 0; $crashKey = $null; $crashN = 0; $readOk = $true
            } catch {
                $stage = $_.Exception.Data['Stage']
                if ($stage -eq 'store') { & $finish $true | Out-Null; & $log 'case off reason=store'; & $status '저장하지 못해 멈췄습니다'; $endReason = 'store'; return }
                if (-not $stage) {   # unexpected: wait 5 minutes; the same error three times in a row ends the loop
                    $k = $_.Exception.GetType().FullName + '|' + $_.Exception.Message
                    if ($k -eq $crashKey) { $crashN++ } else { $crashKey = $k; $crashN = 1 }
                    & $log ('case error type={0} n={1}' -f $_.Exception.GetType().Name, $crashN)
                    if ($crashN -ge 3) { & $finish $true | Out-Null; & $status '예상 못 한 오류가 반복되어 멈췄습니다'; $endReason = 'crash'; return }
                    $waitUntil = $tNow.AddMinutes(5); & $status '예상 못 한 오류. 5분 뒤 다시 시도'
                } else {
                    $crashKey = $null; $crashN = 0
                    $kind = Get-CaseErrorKind $stage
                    if ($kind -eq 'failed') {   # the window may have closed or locked mid-read: then it is not the day's fault
                        $proc = $null; $lockedNow = $false
                        try { $proc = Get-EmrProcess $Cfg; $lockedNow = [bool](Test-EmrLocked $Cfg) } catch {}
                        if (-not $proc -or $lockedNow) { $kind = 'wait'; $stage = $(if ($proc) { 'locked' } elseif ($script:CaseEmrPickReason -eq 'ambiguous') { 'ambiguous' } else { 'window' }) }
                    }
                    if ($kind -eq 'failed' -and $isBack) { $back.Remove($day); $readOk = $true; & $log "case memo fail $mmdd stage=$stage" }   # never stamps the day failed: it is already counted
                    elseif ($kind -eq 'failed') {
                        if ($day -eq $tNow.Date) { $lastToday = $tNow; & $log "case fail today stage=$stage" }   # today: try again at the next refresh, never stored
                        else {
                            Add-CaseDayStatus $root $doc @($day) 'failed'
                            $prev = $days[$key]; $days[$key] = [pscustomobject]@{ Status = 'failed'; Fails = $(if ($prev) { [int]$prev.Fails } else { 0 }) + 1; ReadAt = $tNow }
                            $skipRun[$key] = $true
                            & $log "case fail $mmdd stage=$stage"
                        }
                        $readOk = $true   # moves on (pause as usual)
                    } else {
                        $waitCount++
                        $min = switch ("$stage") { 'popup' { 5 } 'network' { 2 } default { Get-CaseBackoff $waitCount } }
                        $waitUntil = $tNow.AddMinutes($min)
                        $txt = $script:CaseWaitText["$stage"]; if (-not $txt) { $txt = 'EMR 화면을 맞추지 못해 기다리는 중' }
                        & $status ('{0} ({1}분 뒤 다시)' -f $txt, $min)
                        & $log ('case wait reason={0} n={1}' -f $stage, $waitCount)
                    }
                }
            } finally { Exit-EmrLock }
            $steps++
            if ($readOk -and $pause -gt 0 -and -not $Sync.Stop) { & $Sleep ($pause * 1000) }
        }
    } catch {
        $stage = $_.Exception.Data['Stage']
        & $finish $false | Out-Null
        $endReason = $(if ($stage -eq 'store') { 'store' } else { 'crash' })
        & $log "case off reason=$endReason"
    } finally {
        Exit-EmrLock
        if ($endReason) { $Sync.Events.Enqueue(@{ Type = 'ended'; Reason = $endReason }) }
    }
}

# Flow.ps1 - the full automatic read: department screen (session types) -> doctor screen (patient times) -> busy blocks + notes.
# Needs Core, Config, EmrAutomation, ScreenReader, SessionReader, TabSwitch loaded.

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class EmrWinState {
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  // Restore a minimized window WITHOUT activating it, then send it behind the other windows (no focus, no cursor).
  public static bool RestoreBehind(IntPtr h) {
    if (!IsIconic(h)) return false;
    ShowWindow(h, 4);                                   // SW_SHOWNOACTIVATE
    SetWindowPos(h, (IntPtr)1, 0, 0, 0, 0, 0x13);       // HWND_BOTTOM, NOSIZE|NOMOVE|NOACTIVATE
    return true;
  }
  public static void MinimizeQuiet(IntPtr h) { ShowWindow(h, 7); }   // SW_SHOWMINNOACTIVE
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool LockSetForegroundWindow(uint code);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  public static uint PidOf(IntPtr h) { uint p = 0; if (h != IntPtr.Zero) GetWindowThreadProcessId(h, out p); return p; }
}
'@

# Restore the minimized EMR window behind the others. The EMR sometimes activates itself while restoring (seen live 2026-12-08),
# so other apps' activation is locked meanwhile, and if the EMR still took the front, the window that had it gets it back.
function Restore-EmrBehind([IntPtr]$H, [int]$WaitMs = 1200) {
    $prev = [EmrWinState]::GetForegroundWindow()
    $locked = [EmrWinState]::LockSetForegroundWindow(1)   # works only while this app is in front; harmless otherwise
    try {
        if (-not [EmrWinState]::RestoreBehind($H)) { return $false }
        Start-Sleep -Milliseconds $WaitMs
        $now = [EmrWinState]::GetForegroundWindow()
        if ($prev -ne [IntPtr]::Zero -and $now -ne $prev -and [EmrWinState]::PidOf($now) -eq [EmrWinState]::PidOf($H)) {
            $script:EmrFrontPutBack = [int]$script:EmrFrontPutBack + 1
            [void][EmrWinState]::SetForegroundWindow($prev)
        }
        return $true
    } finally { if ($locked) { [void][EmrWinState]::LockSetForegroundWindow(2) } }
}

# If the reservation-list window is minimized, bring it back in the background. Returns the handle when it was restored (to minimize again later).
function Restore-EmrWindow($Cfg) {
    $p = Get-EmrProcess $Cfg
    if (-not $p -or $p.MainWindowHandle -eq [IntPtr]::Zero) { throw (New-EmrError 'window' 'EMR reservation-list window not found. Open the EMR menu 외래예약리스트 first.') }
    if (Restore-EmrBehind $p.MainWindowHandle) { return $p.MainWindowHandle }
    [IntPtr]::Zero
}


# ---- Opening the reservation list / logging in -----------------------------------------------------------------------
# If sign-in details were saved in the program (encrypted, see Credential.ps1) they are filled in and the login button pressed
# ONCE (no retry, so a wrong password cannot lock the account). Otherwise the user signs in by hand and the program waits.
function Start-EmrLogin($Cfg, [scriptblock]$Log = { param($m) }) {
    $exe = $Cfg.Emr.exePath
    if (-not $exe -or -not (Test-Path $exe)) { throw (New-EmrError 'window' 'EMR is not running and emr.exePath in config\settings.json does not point to FKHIS.Main.Exe. Start and sign in to the EMR first.') }
    # a login window that is already open (left over or waiting for the user): never start a second EMR next to it
    if (@(Get-Process $Cfg.Emr.processName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -eq '로그인' }).Count -gt 0) { throw (New-EmrError 'login' 'An EMR login window is already open. Sign in there yourself, then search again.') }
    $argLine = if ($Cfg.Emr.exeArgs) { [string]$Cfg.Emr.exeArgs } else { '' }
    $null = & $Log 'login: EMR 시작 중'
    $proc = if ($argLine) { Start-Process $exe -ArgumentList $argLine -PassThru } else { Start-Process $exe -PassThru }
    # wait for the login window of the new process
    $lw = [IntPtr]::Zero
    for ($i = 0; $i -lt 120 -and $lw -eq [IntPtr]::Zero; $i++) {
        Start-Sleep -Milliseconds 500; $proc.Refresh()
        if ($proc.HasExited) { throw (New-EmrError 'login' 'The EMR closed right after starting.') }
        if ($proc.MainWindowTitle -eq '로그인') { $lw = $proc.MainWindowHandle }
    }
    if ($lw -eq [IntPtr]::Zero) { throw (New-EmrError 'login' 'The EMR login window did not appear.') }
    $cred = if (Test-EmrLoginRefused $Cfg.Root) { $null } else { Get-EmrCredential $Cfg.Root }
    if ($cred) {
        Start-Sleep -Milliseconds 800
        $h = Get-EmrLoginHandles $lw
        if (-not $h) { throw (New-EmrError 'login' 'Login window fields not found; sign in by hand.') }
        $null = & $Log 'login: 저장된 정보로 로그인 중'
        # the person and department are picked in the login window (its user list); switch when they differ (e.g. another user, or 임플란트 instead of 보철과)
        $deptWant = if ($Cfg.Emr.loginDept) { [string]$Cfg.Emr.loginDept } else { '보철과' }
        $who = if ($h.Name -ne [IntPtr]::Zero) { ([EmrFast]::GetText($h.Name) -replace '\s', '') } else { '' }
        $dp = if ($h.Dept -ne [IntPtr]::Zero) { [EmrFast]::GetText($h.Dept) } else { '' }
        if ($Cfg.DoctorName -and ($who -ne ($Cfg.DoctorName -replace '\s', '') -or $dp -ne $deptWant)) {
            $null = & $Log 'login: 사용자·부서 선택 중'
            Select-EmrLoginUser $lw $h $Cfg.DoctorName $deptWant
        }

        [EmrLogin]::SetSecret($h.Password, $cred.Password); Start-Sleep -Milliseconds 300
        [EmrLogin]::Click($h.Button)
    } else {
        $null = & $Log 'login: 로그인 창에서 직접 로그인해 주세요'
    }
    $limit = if ($Cfg.Emr.loginTimeoutSeconds) { [int]$Cfg.Emr.loginTimeoutSeconds } else { 300 }
    for ($i = 0; $i -lt $limit * 2; $i++) {
        Start-Sleep -Milliseconds 500
        $p = @(Get-Process $Cfg.Emr.processName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match '치과병원 - \[' }) | Select-Object -First 1
        if ($p) { Start-Sleep -Seconds 3; return $p }
        if ($cred) {   # a message box on the login process after the automatic attempt = refused (wrong password, locked account...)
            $box = [EmrFast]::FindMsgBox([uint32]$proc.Id)
            if ($box -ne [IntPtr]::Zero) {
                Set-EmrLoginRefused $Cfg.Root   # remembered: no automatic sign-in again until the password is saved again
                throw (New-EmrError 'login' 'Automatic sign-in was refused. Check the message in the EMR login window and save the login details again; the program does not retry.')
            }
        }
    }
    throw (New-EmrError 'login' 'EMR sign-in was not completed in time.')
}
# Makes sure an EMR window shows the 외래예약리스트 form. Returns the handle of a window that was restored from minimized (else zero).
# $State (hashtable) is filled BEFORE each change, so the caller's finally can undo whatever was done even when this throws.
# -NoLogin (case tally worker): a missing window is an error, the EMR is never started or signed in.
function Open-EmrReservationList($Cfg, [scriptblock]$Log = { param($m) }, $State = @{}, [switch]$NoLogin) {
    $p = Get-EmrProcess $Cfg
    if (-not $p -and $script:SlotEmrPickReason -eq 'ambiguous' -and -not $NoLogin) { throw (New-EmrError 'ambiguous' 'More than one EMR window could be used; pick the one the program may use.') }
    if (-not $p -and -not $NoLogin -and @(Get-Process $Cfg.Emr.processName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match '치과병원 - \[' }).Count -gt 0) {
        throw (New-EmrError 'window' 'The only signed-in EMR window shows 환자진료 (or a chart); the program never uses it. Open another EMR window (EMR Main) and search again.')   # never start a second EMR next to it
    }
    if (-not $p -or $p.MainWindowHandle -eq [IntPtr]::Zero) {
        if ($NoLogin) { throw (New-EmrError 'window' 'EMR Main is not open (or not signed in).') }
        $p = Start-EmrLogin $Cfg $Log
    }
    $State.ProcId = $p.Id
    $restored = [IntPtr]::Zero
    if (Restore-EmrBehind $p.MainWindowHandle) { $restored = $p.MainWindowHandle; $State.Restored = $restored }
    $p.Refresh()
    $prevTab = $null
    if ($p.MainWindowTitle -notlike '*예약리스트*') {
        $prevTab = [regex]::Match($p.MainWindowTitle, '- \[([^\]]+)\]\s*$').Groups[1].Value   # e.g. 'EMR Main': put back afterwards
        $State.PrevTab = $prevTab
        $done = $false
        foreach ($row in 'tab', 'toolbar') {   # already-open tab first, then the top menu button
            try { [void](Select-EmrTab $Cfg '외래예약리스트' $row $p.Id) } catch { continue }
            for ($i = 0; $i -lt 40; $i++) { Start-Sleep -Milliseconds 500; $p.Refresh(); if ($p.MainWindowTitle -like '*예약리스트*') { $done = $true; break } }
            if ($done) { break }
        }
        if (-not $done) { throw (New-EmrError 'window' 'Could not open the 외래예약리스트 menu in the EMR.') }
        Start-Sleep -Milliseconds 1500
    }
    [pscustomobject]@{ Restored = $restored; PrevTab = $prevTab; ProcId = $p.Id }
}
# The EMR shows a lock screen (ScreenSaverForm) after being idle; nothing can be read while it is up.
function Test-EmrLocked($Cfg) {
    foreach ($p in @(Get-Process $Cfg.Emr.processName -ErrorAction SilentlyContinue)) {
        $c = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $p.Id)
        foreach ($w in [System.Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $c)) {
            if (($w.Current.Name + '|' + $w.Current.AutomationId) -match 'ScreenSaver' -and -not $w.Current.IsOffscreen) { return $true }
        }
    }
    $false
}

function Get-FrontEmrScreen($Cfg) {   # 'dept' | 'doctor' | $null
    foreach ($pair in @(@('dept', $Cfg.Emr.deptScreenName), @('doctor', $Cfg.Emr.screenName))) {
        try { $c = New-ScreenCfg $Cfg $pair[1]; if (Get-EmrScreen $c) { return $pair[0] } } catch {}
    }
    $null
}

# Title of the inner list tab the user is looking at (e.g. a weekly list), to put it back when it is neither the dept nor the doctor screen.
function Get-FrontEmrTabName($Cfg) {
    try {
        $p = Get-EmrProcess $Cfg; if (-not $p) { return $null }
        $w = @([EmrWalk]::Children($p.MainWindowHandle) | Where-Object { $_.Visible -and $_.W -gt 200 -and $_.H -gt 200 -and $_.Text -match '리스트' -and $_.Text -notmatch '외래\s*예약\s*리스트' } | Sort-Object { $_.W * $_.H }) | Select-Object -First 1
        if ($w) { $n = (($w.Text -replace '\[[^\]]*\]', '') -replace '\s+', ' ').Trim(); if ($n) { return $n } }
    } catch {}
    $null
}

function Switch-EmrScreen($Cfg, [string]$Which) {   # 'dept' | 'doctor'
    $name = if ($Which -eq 'dept') { $Cfg.Emr.deptScreenName } else { $Cfg.Emr.screenName }
    if ((Get-FrontEmrScreen $Cfg) -eq $Which) { return }
    for ($try = 0; $try -lt 3; $try++) {
        [void](Select-EmrTab $Cfg $name)
        if (Wait-EmrScreen $Cfg $name 6) { return }
    }
    throw (New-EmrError 'tab' "Could not switch to the '$name' tab.")
}

$script:SessionLabel = @{ assist = 'Assist'; newpt = '신환'; closed = '휴진·휴가'; unknown = '판독 불가' }

# Excluded half-day block with its label (e.g. '오전 Assist') for the timetable.
function New-SessionBusy([datetime]$Day, [int]$Half, [string]$SessionKind, $Cfg) {
    $w = Get-WorkHalf $Cfg $Half
    New-Busy ($Day.Date + [timespan]$w[0]) ($Day.Date + [timespan]$w[1]) 'session' -Label ('{0} {1}' -f @('오전', '오후')[$Half], $script:SessionLabel[$SessionKind])
}

# Stage-1 results (session types, no patient data) are kept in memory for a while so a second search (other dates, next 5 days) is faster.
$script:SessionCache = @{}
$script:SessionCacheMinutes = 120

# Returns @{ Blocks; EmptyDays; Notes (yyyy-MM-dd -> text); Unknown (count of half-days); CachedSessions (days taken from the cache) }.
# $OnDay (optional) is called as & $OnDay <date> <blocks of that day> <note> once a day is completely read, for progressive display.
function Invoke-EmrFlow($Cfg, [datetime]$Start, [datetime]$End, [scriptblock]$SkipDay, [scriptblock]$Log = { param($m) }, [scriptblock]$OnDay = $null, [switch]$NoCache) {
    if (-not $Cfg.DoctorName) { throw (New-EmrError 'config' 'Set emr.doctorName in config\settings.json first.') }
    [void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]; [void][Windows.Globalization.Language, Windows.Foundation, ContentType = WindowsRuntime]
    if (-not [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage([Windows.Globalization.Language]::new('ko'))) { throw (New-EmrError 'ocr' '이 PC에 한국어 OCR이 설치되어 있지 않습니다. (Windows 설정 > 시간 및 언어 > 언어 및 지역 > 한국어 > 언어 옵션)') }
    if (Test-EmrLocked $Cfg) { throw (New-EmrError 'locked' 'The EMR is locked (screen saver). Unlock the EMR and try again.') }
    $null = & $Log 'open'
    # cua clicks and the overlay cursor share one session; its name is the badge colleagues see next to the cursor
    $Cfg = $Cfg.PSObject.Copy(); $Cfg | Add-Member -NotePropertyName CuaSession -NotePropertyValue '빈 시간 조회 중' -Force
    $useCursor = [bool](Get-Command Start-AgentCursor -ErrorAction SilentlyContinue)
    $opened = @{ Restored = [IntPtr]::Zero; PrevTab = $null; ProcId = 0 }; $front = $null; $frontName = $null
    $blocks = @(); $notes = @{}; $unknown = 0
    try {
        [void](Open-EmrReservationList $Cfg $Log $opened)   # inside try: a failed opening is undone too
        if ($useCursor) { $ep = Get-EmrProcess $Cfg; if ($ep) { Initialize-CuaDaemon $Cfg; Start-AgentCursor $Cfg $Cfg.CuaSession ([IntPtr]$ep.MainWindowHandle) } }
        $front = Get-FrontEmrScreen $Cfg   # $null right after opening the menu: the first stage then picks its own tab
        if (-not $front -and -not $opened.PrevTab) { $frontName = Get-FrontEmrTabName $Cfg }   # list was open on another inner tab
        # stage 1: session type per day (department screen)
        $null = & $Log 'stage 1/2'
        $cached = @(); $cacheKey = { param($d) (Get-ScheduleDoctor $Cfg) + '|' + $d.ToString('yyyy-MM-dd') }
        if (-not $NoCache) {
            for ($d = $Start.Date; $d -le $End.Date; $d = $d.AddDays(1)) {
                $e = $script:SessionCache[(& $cacheKey $d)]
                if ($e -and ((Get-Date) - $e.At).TotalMinutes -lt $script:SessionCacheMinutes) { $cached += $e.Value }
            }
        }
        $cachedSet = @{}; foreach ($c in $cached) { $cachedSet[$c.Date.ToString('yyyy-MM-dd')] = $true }
        $skip1 = { param($d) (& $SkipDay $d) -or $cachedSet.ContainsKey($d.ToString('yyyy-MM-dd')) }.GetNewClosure()
        $need1 = $false; for ($d = $Start.Date; $d -le $End.Date; $d = $d.AddDays(1)) { if (-not (& $skip1 $d)) { $need1 = $true } }
        $fresh = @()
        if ($need1) {
            Switch-EmrScreen $Cfg 'dept'
            $fresh = @(Read-EmrSessions $Cfg $Start $End $skip1 $Log)
            foreach ($s in $fresh) { $script:SessionCache[(& $cacheKey $s.Date)] = [pscustomobject]@{ At = (Get-Date); Value = $s } }
        }
        $sess = @(@($fresh) + @($cached) | Sort-Object Date)
        $cachedCount = $cached.Count
        $needDoctor = @{}
        foreach ($s in $sess) {
            $key = $s.Date.ToString('yyyy-MM-dd'); $txt = @()
            $am = if ($s.AM -eq 'nodata') { 'work' } else { $s.AM }; $pm = if ($s.PM -eq 'nodata') { 'work' } else { $s.PM }
            if ($s.AM -eq 'nodata') { $txt += '과별 화면에 조회 결과 없음(진료로 가정)' }
            foreach ($h in @(@('AM', $am, 0), @('PM', $pm, 1))) {
                if ($h[1] -ne 'work') {
                    $blocks += New-SessionBusy $s.Date $h[2] $h[1] $Cfg
                    $lbl = $script:SessionLabel[$h[1]]; $txt += ('{0} {1} 제외' -f $(if ($h[0] -eq 'AM') { '오전' } else { '오후' }), $lbl)
                    if ($h[1] -eq 'unknown') { $unknown++ }
                }
            }
            if ($txt.Count -gt 0) { $notes[$key] = ($txt -join ', ') }
            if ($am -eq 'work' -or $pm -eq 'work') { $needDoctor[$key] = $true }
        }
        # days with nothing workable are already complete
        if ($OnDay) { foreach ($s in $sess) { if (-not $needDoctor.ContainsKey($s.Date.ToString('yyyy-MM-dd'))) { $null = & $OnDay $s.Date.Date @($blocks | Where-Object { $_.Start.Date -eq $s.Date.Date }) $notes[$s.Date.ToString('yyyy-MM-dd')] } } }
        # stage 2: patient times (doctor screen) only for days with a workable half-day
        $null = & $Log 'stage 2/2'
        $emptyDays = 0; $textRows = 0; $textUnread = 0
        if ($needDoctor.Count -gt 0) {
            Switch-EmrScreen $Cfg 'doctor'
            $skip2 = { param($d) (& $SkipDay $d) -or (-not $needDoctor.ContainsKey($d.ToString('yyyy-MM-dd'))) }.GetNewClosure()
            $sessBlocks = $blocks
            $onDay2 = if ($OnDay) { { param($d, $b) $null = & $OnDay $d (@($sessBlocks | Where-Object { $_.Start.Date -eq $d.Date }) + @($b)) $notes[$d.ToString('yyyy-MM-dd')] }.GetNewClosure() } else { $null }
            $r = Read-EmrRange $Cfg $Start $End $skip2 $Log $onDay2
            $blocks += @($r.Blocks); $emptyDays = $r.EmptyDays; $textRows = [int]$r.TextRows; $textUnread = [int]$r.TextUnread
        }
    } catch {
        # a lock screen that came up during the run explains most failures: say so
        if ($_.Exception.Data['Stage'] -ne 'cancel' -and (Test-EmrLocked $Cfg)) { throw (New-EmrError 'locked' 'The EMR got locked (screen saver) while reading. Unlock the EMR and try again.') }
        throw
    } finally {
        if ($front) { try { Switch-EmrScreen $Cfg $front } catch {} }
        elseif ($frontName) { try { [void](Select-EmrTab $Cfg $frontName 'tab' $opened.ProcId) } catch {} }   # another inner tab the user was on
        if ($opened.PrevTab) { try { [void](Select-EmrTab $Cfg $opened.PrevTab 'tab' $opened.ProcId) } catch {} }   # the outer EMR tab the user was on
        if ($opened.Restored -ne [IntPtr]::Zero) { [EmrWinState]::MinimizeQuiet($opened.Restored) }   # put it back as the user had it
        if ($useCursor) { try { Stop-AgentCursor } catch {} }
    }
    [pscustomobject]@{ Blocks = $blocks; EmptyDays = $emptyDays; Notes = $notes; Unknown = $unknown; CachedSessions = $cachedCount; TextRows = $textRows; TextUnread = $textUnread }
}

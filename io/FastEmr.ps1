# FastEmr.ps1 - fast EMR driving with native window messages (no cursor, no focus, no per-click helper process).
# The EMR buttons are clicked with a posted BM_CLICK, the date is read from the date picker window text, message boxes are
# found/closed natively. Needs EmrAutomation.ps1 (Get-EmrScreen, New-EmrError), ScreenReader, SessionReader loaded.

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Text; using System.Runtime.InteropServices;
public class EmrFast {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, StringBuilder l, uint f, uint t, out IntPtr r);
  public static string GetText(IntPtr h) {
    StringBuilder sb = new StringBuilder(256); IntPtr r;
    IntPtr ok = SendMessageTimeout(h, 0xD, (IntPtr)255, sb, 2, 500, out r);
    return ok == IntPtr.Zero ? null : sb.ToString();
  }
  public static bool Click(IntPtr h) { return PostMessage(h, 0xF5, IntPtr.Zero, IntPtr.Zero); }
  static string Cls(IntPtr h) { StringBuilder sb = new StringBuilder(128); GetClassName(h, sb, 128); return sb.ToString(); }
  // first visible top-level message box (#32770) of the process, or zero
  public static IntPtr FindMsgBox(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p);
      if (p == pid && IsWindowVisible(h) && Cls(h) == "#32770") { found = h; return false; } return true; }, IntPtr.Zero);
    return found;
  }
  public static string DialogText(IntPtr dlg) {
    StringBuilder all = new StringBuilder(); StringBuilder t = new StringBuilder(512); GetWindowText(dlg, t, 512); all.Append(t.ToString());
    EnumChildWindows(dlg, (h, l) => { StringBuilder s = new StringBuilder(512); GetWindowText(h, s, 512); if (s.Length > 0) { all.Append('|'); all.Append(s.ToString()); } return true; }, IntPtr.Zero);
    return all.ToString();
  }
  // click the first push button of the box (OK); true if posted
  public static bool PressOk(IntPtr dlg) {
    IntPtr btn = IntPtr.Zero;
    EnumChildWindows(dlg, (h, l) => { if (Cls(h).ToUpper().Contains("BUTTON")) { btn = h; return false; } return true; }, IntPtr.Zero);
    return btn != IntPtr.Zero && PostMessage(btn, 0xF5, IntPtr.Zero, IntPtr.Zero);
  }
}
'@

# One UIA pass: window handles of the date picker, its previous/next-day buttons and the search button.
function Get-EmrFastHandles($Cfg, $Scr) {
    $kids = @([EmrWalk]::Children([IntPtr]$Scr.Hwnd) | Where-Object { $_.Visible })
    $pk = @($kids | Where-Object { $_.Cls -like '*SysDateTimePick32*' } | Sort-Object L) | Select-Object -First 1
    if (-not $pk) { throw (New-EmrError 'screen' 'Date picker not found on the EMR screen.') }
    $py = $pk.T + $pk.H / 2
    $btns = @($kids | Where-Object { $_.Cls -like '*BUTTON*' })
    $row = @($btns | Where-Object { ($_.Text -replace '\s', '') -eq '' -and [math]::Abs(($_.T + $_.H / 2) - $py) -lt 20 })
    $left = $row | Where-Object { $_.L -lt $pk.L } | Sort-Object L -Descending | Select-Object -First 1
    $right = $row | Where-Object { $_.L -gt $pk.L + $pk.W - 2 } | Sort-Object L | Select-Object -First 1
    $search = @($btns | Where-Object { ($_.Text -replace '\s', '') -eq '조회' }) | Select-Object -First 1
    if (-not $left -or -not $right -or -not $search) { throw (New-EmrError 'screen' 'Date arrows or the search button not found on the EMR screen.') }
    [pscustomobject]@{ Pid = [uint32]$Scr.Pid; Form = [IntPtr]$Scr.Hwnd; Picker = $pk.Hwnd; Left = $left.Hwnd; Right = $right.Hwnd; Search = $search.Hwnd }
}

function Get-EmrFastDate($H) {
    $t = $null; for ($i = 0; $i -lt 4 -and -not $t; $i++) { if ($i) { Start-Sleep -Milliseconds 500 }; $t = [EmrFast]::GetText($H.Picker) }   # retry: the picker can be busy right after a search
    if (-not $t) { throw (New-EmrError 'date' 'Could not read the date shown in the EMR.') }
    $m = [regex]::Match($t, '(\d{4})\D+(\d{1,2})\D+(\d{1,2})')
    if (-not $m.Success) { throw (New-EmrError 'date' 'Could not read the date shown in the EMR.') }
    [datetime]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value)
}

# Waits up to $Ms for a message box. 'nodata' / 'neterror' (after pressing OK), $null (none); any other box -> error.
# Network trouble shows an error box; the user's rule: press OK and do it again (callers retry once or twice).
function Wait-EmrPopup($H, [int]$Ms) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do {
        $box = [EmrFast]::FindMsgBox($H.Pid)
        if ($box -ne [IntPtr]::Zero) {
            $txt = [EmrFast]::DialogText($box)
            $kind = if ($txt -match '조회된 데이터가 없습니다') { 'nodata' } elseif ($txt -match '예기치|오류|네트워크|연결|시간 초과|timeout|error|exception') { 'neterror' } else { $null }
            if (-not $kind) { throw (New-EmrError 'popup' 'An unexpected message box appeared in the EMR; stopped. Check the EMR window.') }   # its text may hold patient data: never logged
            if (-not [EmrFast]::PressOk($box)) { throw (New-EmrError 'popup' 'Could not press OK on the EMR message box.') }
            Start-Sleep -Milliseconds 120
            if ($kind -eq 'neterror') { Start-Sleep -Milliseconds 1500 }
            return $kind
        }
        Start-Sleep -Milliseconds 60
    } while ($sw.ElapsedMilliseconds -lt $Ms)
    $null
}

# Moves the EMR date to $Target one day at a time (the picker's own arrows). Returns $true if arriving on $Target raised 'no data'.
function Set-EmrDateFast($H, [datetime]$Target) {
    $emptyOnArrival = $false
    $lim = [math]::Max(400, [math]::Abs(($Target.Date - (Get-EmrFastDate $H).Date).Days) + 50); for ($i = 0; $i -lt $lim; $i++) {
        $cur = Get-EmrFastDate $H
        if ($cur.Date -eq $Target.Date) { return $emptyOnArrival }
        $btn = if ($cur.Date -lt $Target.Date) { $H.Right } else { $H.Left }
        $moved = $false
        for ($try = 0; $try -lt 3 -and -not $moved; $try++) {
            if ($H.OnClick) { try { $null = & $H.OnClick $btn } catch {} }
            [void][EmrFast]::Click($btn)
            for ($w = 0; $w -lt 50; $w++) { Start-Sleep -Milliseconds 60; if ((Get-EmrFastDate $H).Date -ne $cur.Date) { $moved = $true; break } }
        }
        if (-not $moved) { throw (New-EmrError 'date' 'The EMR date did not change.') }
        $emptyOnArrival = ((Wait-EmrPopup $H 450) -eq 'nodata')
    }
    throw (New-EmrError 'date' 'Could not reach the requested date.')
}

# Presses search for the day on screen; $true when the EMR answers 'no data'.
function Invoke-EmrFastSearch($H) {
    for ($try = 0; $try -lt 3; $try++) {
        if ($H.OnClick) { try { $null = & $H.OnClick $H.Search } catch {} }
        [void][EmrFast]::Click($H.Search)
        $r = Wait-EmrPopup $H 1400
        if ($r -ne 'neterror') { return ($r -eq 'nodata') }
    }
    throw (New-EmrError 'network' 'The EMR kept reporting an error (network?); stopped after 3 tries.')
}

# Doctor screen (daily per-doctor list): make sure radio=진료의 and the doctor is set (once per run).
# Returns the original state (radio was 진료의?, doctor) so Restore-EmrDoctorScreen can put it back.
function Initialize-EmrDoctorScreen($Cfg, $Scr, $State = @{}) {
    $tree = Read-EmrTree $Cfg $Scr
    $rb = Find-CuaElement $tree.Elements 'rbtnClnDrGb'; $cb = Find-CuaElement $tree.Elements 'cboClnDr'
    $orig = [pscustomobject]@{ ClnDr = [bool]($rb -and $rb.Rest -match 'selected=true'); Doctor = $(if ($cb) { [regex]::Match($cb.Rest, 'value="([^"]*)"').Groups[1].Value } else { '' }) }
    $State.Orig = $orig   # before anything is changed
    if ($rb -and $rb.Rest -notmatch 'selected=true') {
        [void](Invoke-Cua $Cfg 'click' @{ pid = $Scr.Pid; window_id = $Scr.Hwnd; element_token = "$($tree.Snapshot):$($rb.Index)" })
        Start-Sleep -Milliseconds 500; $tree = Read-EmrTree $Cfg $Scr; $rb = Find-CuaElement $tree.Elements 'rbtnClnDrGb'; $cb = Find-CuaElement $tree.Elements 'cboClnDr'
    }
    if (-not $rb -or $rb.Rest -notmatch 'selected=true') { throw (New-EmrError 'screen' "Could not select the '진료의' option on the EMR screen.") }
    $sd = Get-ScheduleDoctor $Cfg
    $want = 'value="' + $sd + '"'
    if ($sd -and $cb -and $cb.Rest -notmatch [regex]::Escape($want)) {
        [void](Invoke-Cua $Cfg 'set_value' @{ pid = $Scr.Pid; window_id = $Scr.Hwnd; element_token = "$($tree.Snapshot):$($cb.Index)"; value = $sd })
        Start-Sleep -Milliseconds 500; $tree = Read-EmrTree $Cfg $Scr; $cb = Find-CuaElement $tree.Elements 'cboClnDr'
    }
    if ($sd -and (-not $cb -or $cb.Rest -notmatch [regex]::Escape($want))) { throw (New-EmrError 'screen' "The doctor on the EMR screen is not $sd.") }
    $orig
}

# Puts the doctor screen's doctor and 진료의/보조의 option back as the user had them (best effort).
function Restore-EmrDoctorScreen($Cfg, $Orig) {
    if (-not $Orig) { return }
    try {
        $scr = Get-EmrScreen $Cfg; $tree = Read-EmrTree $Cfg $scr
        $cb = Find-CuaElement $tree.Elements 'cboClnDr'
        # Seen live 2026-12-08: one set_value right after the date was moved back was ignored (EMR still loading). Check and retry.
        for ($k = 0; $k -lt 4 -and $Orig.Doctor -and $cb -and $cb.Rest -notmatch [regex]::Escape('value="' + $Orig.Doctor + '"'); $k++) {
            if ($k -gt 0) { Start-Sleep -Milliseconds 1000 }
            try { [void](Invoke-Cua $Cfg 'set_value' @{ pid = $scr.Pid; window_id = $scr.Hwnd; element_token = "$($tree.Snapshot):$($cb.Index)"; value = $Orig.Doctor }) } catch {}
            Start-Sleep -Milliseconds 600; $tree = Read-EmrTree $Cfg $scr; $cb = Find-CuaElement $tree.Elements 'cboClnDr'
        }
        if (-not $Orig.ClnDr) {
            $other = @($tree.Elements | Where-Object { ($_.Name -replace '\s', '') -eq '보조의' -and $_.Type -match 'Radio' }) | Select-Object -First 1
            if ($other) { [void](Invoke-Cua $Cfg 'click' @{ pid = $scr.Pid; window_id = $scr.Hwnd; element_token = "$($tree.Snapshot):$($other.Index)" }) }
        }
    } catch {}
}

function Test-EmrPtNoValid($s) { [bool]("$s" -match '^\d{6,10}$') }

# Same patient row seen again on the next scroll page? Times must match; then number, else name; a row with neither readable matches.
function Test-EmrSameRow($A, $B) {
    if ($A.Start -ne $B.Start -or $A.End -ne $B.End) { return $false }
    if ((Test-EmrPtNoValid $A.PtNo) -and (Test-EmrPtNoValid $B.PtNo)) { return ($A.PtNo -eq $B.PtNo) }
    $okName = { param($n) $n -and $n -ne '(판독 불가)' }
    if ((& $okName $A.Name) -and (& $okName $B.Name)) { return ($A.Name -eq $B.Name) }
    # a row with neither readable: only a row of the page just before can be its repeat (pages overlap by a few rows only),
    # so two unreadable patients at the same time on pages further apart both stay
    $pa = $A.PSObject.Properties['Page']; $pb = $B.PSObject.Properties['Page']
    if ($pa -and $pb -and $null -ne $pa.Value -and $null -ne $pb.Value -and [math]::Abs([int]$pa.Value - [int]$pb.Value) -ne 1) { return $false }
    foreach ($r in $A, $B) { if (-not (Test-EmrPtNoValid $r.PtNo) -and -not (& $okName $r.Name)) { return $true } }
    $false
}

# Same row with certainty: same times and the same patient number (both valid), or the same name (both read, numbers not both valid).
function Test-EmrStrongSame($A, $B) {
    if ($A.Start -ne $B.Start -or $A.End -ne $B.End) { return $false }
    if ((Test-EmrPtNoValid $A.PtNo) -and (Test-EmrPtNoValid $B.PtNo)) { return ($A.PtNo -eq $B.PtNo) }
    $okName = { param($n) $n -and $n -ne '(판독 불가)' }
    ((& $okName $A.Name) -and (& $okName $B.Name) -and $A.Name -eq $B.Name)
}

# Adds a page's rows to the rows read so far; each earlier row absorbs at most one repeated row (two patients at the same time both stay).
# Two steps: certain matches first, then the unreadable rows among what is left (so an unreadable row cannot take another patient's repeat).
# An unreadable earlier row that meets its readable repeat is filled in (name, number, plan, memo, clinic) instead of being dropped.
function Merge-EmrPageRows($Acc, $PageRows) {
    $acc = @($Acc); $new = @($PageRows); $out = New-Object System.Collections.ArrayList; foreach ($a in $acc) { [void]$out.Add($a) }
    $used = @{}; $done = @{}
    $absorb = {
        param($i, $r)
        $p = $acc[$i]
        foreach ($f in 'Dept') { $pd = $p.PSObject.Properties[$f]; $rd = $r.PSObject.Properties[$f]; if ($pd -and $rd -and -not $pd.Value -and $rd.Value) { $pd.Value = $rd.Value } }
        $unread = (-not (Test-EmrPtNoValid $p.PtNo)) -and (-not $p.Name -or $p.Name -eq '(판독 불가)')
        if ($unread -and ((Test-EmrPtNoValid $r.PtNo) -or ($r.Name -and $r.Name -ne '(판독 불가)'))) {
            foreach ($f in 'Name', 'PtNo', 'Plan', 'Memo') { $pd = $p.PSObject.Properties[$f]; $rd = $r.PSObject.Properties[$f]; if ($pd -and $rd) { $pd.Value = $rd.Value } }
        }
    }
    for ($n = 0; $n -lt $new.Count; $n++) {
        for ($i = 0; $i -lt $acc.Count; $i++) { if (-not $used[$i] -and (Test-EmrStrongSame $acc[$i] $new[$n])) { $used[$i] = $true; $done[$n] = $true; & $absorb $i $new[$n]; break } }
    }
    for ($n = 0; $n -lt $new.Count; $n++) {
        if ($done[$n]) { continue }
        $hit = -1
        for ($i = 0; $i -lt $acc.Count -and $hit -lt 0; $i++) { if (-not $used[$i] -and (Test-EmrSameRow $acc[$i] $new[$n])) { $hit = $i } }
        if ($hit -ge 0) { $used[$hit] = $true; & $absorb $hit $new[$n] } else { [void]$out.Add($new[$n]) }
    }
    $out.ToArray()   # callers wrap in @()
}
# Signature of the first page of the day last read: a search that did not refresh the grid shows the previous day's rows again.
$script:EmrLastDaySig = ''

# Reads the patient times of the day already searched and shown (grid fully loaded or loading).
function Read-EmrDayFast($H, [datetime]$Day, [scriptblock]$Log = { param($m) }) {
    Start-Sleep -Milliseconds 500
    [void][GridScroll]::ToTop($H.Form); Start-Sleep -Milliseconds 300
    $readPage = {
        param([int]$page, [bool]$more)
        $bmp = Get-WindowBitmap $H.Form; $res = $null
        for ($try = 0; $try -lt 3 -and $null -eq $res; $try++) {
            if ($try -gt 0) { Start-Sleep -Milliseconds 700; $bmp.Dispose(); $bmp = Get-WindowBitmap $H.Form }
            try { $res = Read-DailyTimes $bmp $more } catch { if ($try -eq 2) { $bmp.Dispose(); throw } }
        }
        $txt = Read-DailyRowText $bmp $res   # same bitmap; never throws; patient text stays in memory
        $bmp.Dispose()
        $times = @($res.Rows)
        $rows = @(for ($i = 0; $i -lt $times.Count; $i++) { $x = $txt.Rows[$i]; [pscustomobject]@{ Start = $times[$i].Start; End = $times[$i].End; Y = $times[$i].Y; Page = $page; Name = $x.Name; PtNo = $x.PtNo; Dept = $x.Dept; Plan = $x.Plan; Memo = $x.Memo } })
        @{ Res = $res; Rows = $rows; Key = (($times | ForEach-Object { "$($_.Start)-$($_.End)" }) -join ',') }
    }
    $all = @(); $prevKey = $null; $stuck = 0
    for ($page = 0; $page -lt 8; $page++) {
        $pg = & $readPage $page ($page -lt 7)
        if ($page -eq 0 -and $script:EmrLastDaySig) {
            # the grid may still show the previous day: look again (1 s apart, 3 times), then search once more, then accept
            for ($again = 0; $again -lt 3 -and -not (Test-GridChanged $script:EmrLastDaySig (Get-GridSignature $pg.Rows)); $again++) { Start-Sleep -Milliseconds 1000; $pg = & $readPage 0 $true }
            if (-not (Test-GridChanged $script:EmrLastDaySig (Get-GridSignature $pg.Rows))) {
                [void](Invoke-EmrFastSearch $H); Start-Sleep -Milliseconds 1000; $pg = & $readPage 0 $true
                if (-not (Test-GridChanged $script:EmrLastDaySig (Get-GridSignature $pg.Rows))) { $null = & $Log 'day-same-as-prev' }
            }
        }
        if ($page -eq 0) { $script:EmrLastDaySig = Get-GridSignature $pg.Rows }
        $res = $pg.Res; $key = $pg.Key
        if ($page -gt 0 -and $key -eq $prevKey) {
            $verdict = if ($res.PSObject.Properties['BmpHeight']) { Get-ScrollVerdict $prevKey $key ([double]$res.LastBandBottom) ([double]$res.BmpHeight) ([double]$res.RowH) } else { 'end' }
            if ($verdict -eq 'stuck') {
                if ($stuck -ge 1) { throw (New-EmrError 'ocr' 'The patient list could not be scrolled to its end.') }
                $stuck++; [void][GridScroll]::Page($H.Form); Start-Sleep -Milliseconds 700; continue
            }
            break
        }
        $all = @(Merge-EmrPageRows $all $pg.Rows)   # pages overlap; two patients at the same time both stay
        $prevKey = $key
        [void][GridScroll]::Page($H.Form); Start-Sleep -Milliseconds 350
        if ($page -eq 7) { throw (New-EmrError 'ocr' 'The patient list is longer than 8 screens; not read.') }
    }
    [void][GridScroll]::ToTop($H.Form)
    if ((Get-EmrFastDate $H).Date -ne $Day.Date) { throw (New-EmrError 'date' 'The EMR date changed while reading; stopped.') }
    if ($all.Count -eq 0) { throw (New-EmrError 'ocr' 'No appointment rows could be read although the EMR showed data.') }
    @($all | ForEach-Object { New-Busy ($Day.Date + $_.Start) ($Day.Date + $_.End) 'appt' -Name $_.Name -PtNo $_.PtNo -Plan $_.Plan -Memo $_.Memo -Clinic $_.Dept })
}
# Stage 2: patient times for each non-skipped day.
function Read-EmrRange($Cfg, [datetime]$Start, [datetime]$End, [scriptblock]$SkipDay = { param($d) $false }, [scriptblock]$Log = { param($m) }, [scriptblock]$OnDay = $null) {
    Initialize-CuaDaemon $Cfg
    $scr = Get-EmrScreen $Cfg
    $st = @{ Orig = $null }; $H = $null; $orig = $null; $blocks = @(); $emptyDays = 0; $tr = 0; $tu = 0
    try {
        [void](Initialize-EmrDoctorScreen $Cfg $scr $st)   # records the user's settings before changing them
        $H = Add-EmrClickHook (Get-EmrFastHandles $Cfg $scr)
        $orig = Get-EmrFastDate $H
        $script:EmrLastDaySig = ''
        for ($d = $Start.Date; $d -le $End.Date; $d = $d.AddDays(1)) {
            if (& $SkipDay $d) { continue }
            $null = & $Log ('day ' + $d.ToString('MM-dd'))
            $empty = Move-EmrDate $H $d
            if (-not $empty) { $empty = Invoke-EmrFastSearch $H }
            if ($empty) { $script:EmrLastDaySig = ''; $emptyDays++; if ($OnDay) { $null = & $OnDay $d @() }; continue }
            $dayBlocks = @(Read-EmrDayFast $H $d $Log); $blocks += $dayBlocks
            $ts = Get-TextReadStats $dayBlocks; $tr += $ts.Rows; $tu += $ts.Unread   # not $st: that holds the user's settings to restore
            if ($OnDay) { $null = & $OnDay $d $dayBlocks }
        }
    } finally {
        if ($H -and $orig) { for ($k = 0; $k -lt 2; $k++) { try { [void](Move-EmrDate $H $orig); break } catch { Start-Sleep -Seconds 1 } } }
        Restore-EmrDoctorScreen $Cfg $st.Orig
    }
    [pscustomobject]@{ Blocks = $blocks; EmptyDays = $emptyDays; TextRows = $tr; TextUnread = $tu }
}

function New-ScreenCfg($Cfg, [string]$ScreenName) {
    $c = $Cfg.PSObject.Copy(); $c.Emr = $Cfg.Emr.PSObject.Copy(); $c.Emr.screenName = $ScreenName; $c
}

# Stage 1: per working day @{ Date; AM; PM } (work|assist|newpt|closed|unknown|nodata) from the department screen.
function Read-EmrSessions($Cfg, [datetime]$Start, [datetime]$End, [scriptblock]$SkipDay = { param($d) $false }, [scriptblock]$Log = { param($m) }) {
    $c = New-ScreenCfg $Cfg $Cfg.Emr.deptScreenName; $sd = Get-ScheduleDoctor $Cfg
    Initialize-CuaDaemon $c
    $scr = Get-EmrScreen $c; $tree = Read-EmrTree $c $scr; $cb = Find-CuaElement $tree.Elements 'cboClnDr'
    if (-not $cb) { throw (New-EmrError 'screen' 'Doctor selector not found on the department screen.') }
    $origDoc = [regex]::Match($cb.Rest, 'value="([^"]*)"').Groups[1].Value
    $H = Add-EmrClickHook (Get-EmrFastHandles $c $scr)
    $orig = Get-EmrFastDate $H; $out = @()
    try {
        if ($origDoc -ne $sd) {
            [void](Invoke-Cua $c 'set_value' @{ pid = $scr.Pid; window_id = $scr.Hwnd; element_token = "$($tree.Snapshot):$($cb.Index)"; value = $sd })
            Start-Sleep -Milliseconds 500; $tv = Read-EmrTree $c $scr; $cv = Find-CuaElement $tv.Elements 'cboClnDr'
            if (-not $cv -or $cv.Rest -notmatch [regex]::Escape('value="' + $sd + '"')) { throw (New-EmrError 'screen' "Could not select doctor $($sd) on the department screen.") }
        }
        for ($d = $Start.Date; $d -le $End.Date; $d = $d.AddDays(1)) {
            if (& $SkipDay $d) { continue }
            $null = & $Log ('sched ' + $d.ToString('MM-dd'))
            $empty = Move-EmrDate $H $d
            if (-not $empty) { $empty = Invoke-EmrFastSearch $H }
            if ($empty) { $out += [pscustomobject]@{ Date = $d; AM = 'nodata'; PM = 'nodata' }; continue }
            Start-Sleep -Milliseconds 600
            [void][GridScroll]::ToTop($H.Form); Start-Sleep -Milliseconds 400
            $bmp = Get-WindowBitmap $H.Form
            try { $r = Read-ScheduleRow $bmp $sd } finally { $bmp.Dispose() }
            if ((Get-EmrFastDate $H).Date -ne $d.Date) { throw (New-EmrError 'date' 'The EMR date changed while reading; stopped.') }
            $out += [pscustomobject]@{ Date = $d; AM = $r.AM; PM = $r.PM }
        }
    } finally {
        for ($k = 0; $k -lt 2; $k++) { try { [void](Move-EmrDate $H $orig); break } catch { Start-Sleep -Seconds 1 } }
        if ($origDoc -and $origDoc -ne $sd) {
            for ($k = 0; $k -lt 4; $k++) {
                try {
                    if ($k -gt 0) { Start-Sleep -Milliseconds 1000 }
                    $s2 = Get-EmrScreen $c; $t2 = Read-EmrTree $c $s2; $cb2 = Find-CuaElement $t2.Elements 'cboClnDr'
                    if (-not $cb2 -or $cb2.Rest -match [regex]::Escape('value="' + $origDoc + '"')) { break }
                    [void](Invoke-Cua $c 'set_value' @{ pid = $s2.Pid; window_id = $s2.Hwnd; element_token = "$($t2.Snapshot):$($cb2.Index)"; value = $origDoc })
                    Start-Sleep -Milliseconds 600
                } catch {}
            }
        }
    }
    $out
}

# The free-slot lookup moves the date like the case tally: typing it (Set-EmrDate, EmrDateTyped.ps1) when loaded, else the arrows.
function Move-EmrDate($H, [datetime]$Target) {
    if (Get-Command Set-EmrDate -ErrorAction SilentlyContinue) { return (Set-EmrDate $H $Target) }
    Set-EmrDateFast $H $Target
}

# Lets the overlay cursor (AgentCursor.ps1, when a cursor session is running) glide to each control pressed.
function Add-EmrClickHook($H) {
    if ($script:AgentCursor -and $script:AgentCursor.Session -and -not $H.OnClick) {
        $H | Add-Member -NotePropertyName OnClick -NotePropertyValue ({ param($c) Move-AgentCursorTo ([IntPtr]$c) }) -Force
    }
    $H
}
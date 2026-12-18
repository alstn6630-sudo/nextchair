# CaseTallyView.ps1 - the '케이스 집계' tab: on/off button, progress numbers, status line, the grouped list and re-read buttons.
# Needs CaseCore, CaseStore, CaseWorker (and Config/Core). The list is read from the store once and then updated from the
# worker's 'day' events (no file re-read). This tab never copies anything out of the program (user decision 2026-12-07).

$script:CaseViewCodeRoot = Split-Path $PSScriptRoot -Parent

function New-CaseViewCtl($Page, $Ctl, [int]$X, [int]$Y, [int]$W, [int]$H, $Anchor) {
    $Ctl.Location = New-Object System.Drawing.Point($X, $Y); $Ctl.Size = New-Object System.Drawing.Size($W, $H)
    $Ctl.Anchor = $Anchor; $Page.Controls.Add($Ctl); $Ctl
}

function New-CaseTallyView($Page, $Cfg, [string]$Root) {
    $cw = [math]::Max($Page.ClientSize.Width, 600); $ch = [math]::Max($Page.ClientSize.Height, 420)
    $T = [Windows.Forms.AnchorStyles]::Top; $L = [Windows.Forms.AnchorStyles]::Left; $R = [Windows.Forms.AnchorStyles]::Right; $B = [Windows.Forms.AnchorStyles]::Bottom
    $cv = @{ Cfg = $Cfg; Root = $Root; Worker = $null; Store = $null; Busy = $false; Log = { param($t) } }
    $cv.Toggle = New-CaseViewCtl $Page (New-Object Windows.Forms.Button) 12 10 150 30 ($T -bor $L); $cv.Toggle.Text = '자동 읽기 켜기'
    $cv.AutoStart = New-CaseViewCtl $Page (New-Object Windows.Forms.CheckBox) 176 14 300 24 ($T -bor $L); $cv.AutoStart.Text = '프로그램 시작 때 자동 읽기'
    $cv.AutoStart.Checked = [bool]$Cfg.CaseTally.autoStart
    $lblR = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 490 15 50 20 ($T -bor $L); $lblR.Text = '전공의'
    $cv.Resident = New-CaseViewCtl $Page (New-Object Windows.Forms.ComboBox) 542 12 280 24 ($T -bor $L); $cv.Resident.DropDownStyle = 'DropDownList'
    $cv.ResidentEdit = New-CaseViewCtl $Page (New-Object Windows.Forms.Button) 830 10 120 28 ($T -bor $L); $cv.ResidentEdit.Text = '전공의 관리…'
    $sel = "$($Cfg.CaseTally.selected)"
    $cv.SelOwner = -not $sel -or -not @(Get-CaseResidents $Cfg | Where-Object { -not $_.Owner -and $_.Name -eq $sel }).Count
    $cv.Doctor = if ($cv.SelOwner) { "$($Cfg.DoctorName)" } else { $sel }
    $cv.Progress = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 12 48 ($cw - 24) 20 ($T -bor $L -bor $R)
    $cv.Estimate = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 12 70 ($cw - 24) 20 ($T -bor $L -bor $R)
    $cv.Status = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 12 92 ($cw - 24) 20 ($T -bor $L -bor $R); $cv.Status.Text = '상태: 꺼짐'
    $lbl = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 12 125 40 20 ($T -bor $L); $lbl.Text = '찾기'
    $cv.Search = New-CaseViewCtl $Page (New-Object Windows.Forms.TextBox) 56 122 220 24 ($T -bor $L)
    $lblC = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 288 125 40 20 ($T -bor $L); $lblC.Text = '분류'
    $cv.CatFilter = New-CaseViewCtl $Page (New-Object Windows.Forms.ComboBox) 330 122 130 24 ($T -bor $L); $cv.CatFilter.DropDownStyle = 'DropDownList'
    [void]$cv.CatFilter.Items.Add('전체'); foreach ($c in $script:CaseCategories) { [void]$cv.CatFilter.Items.Add($c) }; $cv.CatFilter.SelectedIndex = 0
    $cv.Totals = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 472 125 ($cw - 484) 20 ($T -bor $L -bor $R)
    $cv.CatSummary = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 12 150 ($cw - 24) 20 ($T -bor $L -bor $R); $cv.CatSummary.AutoEllipsis = $true; $cv.CatSummary.UseMnemonic = $false
    $cv.Tree = New-CaseViewCtl $Page (New-Object Windows.Forms.TreeView) 12 176 ($cw - 24) ($ch - 176 - 84) ($T -bor $L -bor $R -bor $B)
    $cv.Tree.HideSelection = $false
    $cv.Failed = New-CaseViewCtl $Page (New-Object Windows.Forms.Label) 12 ($ch - 74) ($cw - 200) 20 ($L -bor $R -bor $B)
    $cv.RetryDay = New-CaseViewCtl $Page (New-Object Windows.Forms.Button) ($cw - 180) ($ch - 78) 168 28 ($R -bor $B); $cv.RetryDay.Text = '그날 다시 읽기'
    $cv.RangeReset = New-CaseViewCtl $Page (New-Object Windows.Forms.Button) 12 ($ch - 40) 150 28 ($L -bor $B); $cv.RangeReset.Text = '기간 다시 읽기…'
    $script:CaseView = $cv
    $cv.StartDate = Get-CaseViewStartText
    $cv.Sync = New-CaseSync $Root $cv.Doctor $cv.StartDate
    $cv.Timer = New-Object Windows.Forms.Timer; $cv.Timer.Interval = 500
    Update-CaseResidentCombo
    $cv.Resident.Add_SelectedIndexChanged({
        $v = $script:CaseView; if ($v.FillingCombo -or $v.Resident.SelectedIndex -lt 0) { return }
        $name = $v.ResidentNames[$v.Resident.SelectedIndex]
        if (-not (Select-CaseResident $name)) { $v.Status.Text = '상태: 지금은 전공의를 바꿀 수 없습니다 (빈 시간 조회 중이거나 끄는 중)' }
    })
    $cv.ResidentEdit.Add_Click({ if (Show-ResidentDialog $script:CaseView.Cfg $script:CaseView.ResidentEdit.FindForm()) { Update-ResidentViews } })

    $cv.Toggle.Add_Click({
        if ($script:CaseView.Busy) { return }
        if ($script:CaseView.Worker) { [void](Stop-CaseAuto); $on = $false } else { $on = [bool](Start-CaseAuto) }
        $script:CaseView.SavingBox = $true
        try { $script:CaseView.AutoStart.Checked = $on; Save-CaseAutoStart $script:CaseView.Root $on } catch {} finally { $script:CaseView.SavingBox = $false }
    })
    $cv.AutoStart.Add_CheckedChanged({ if (-not $script:CaseView.SavingBox) { try { Save-CaseAutoStart $script:CaseView.Root $script:CaseView.AutoStart.Checked } catch {} } })
    # the tree is rebuilt once typing pauses (300 ms), not on every key (thousands of rows took ~0.8 s per key)
    $cv.SearchTimer = New-Object Windows.Forms.Timer; $cv.SearchTimer.Interval = 300
    $cv.SearchTimer.Add_Tick({ $script:CaseView.SearchTimer.Stop(); Update-CaseTree })
    $cv.CatFilter.Add_SelectedIndexChanged({ Update-CaseTree })
    $cv.Search.Add_TextChanged({ $script:CaseView.SearchTimer.Stop(); $script:CaseView.SearchTimer.Start() })
    $cv.RetryDay.Add_Click({ Invoke-CaseRetryFailed })
    $cv.RangeReset.Add_Click({ $r = Show-CaseRangeDialog; if ($r) { Invoke-CaseRangeReset $r[0] $r[1] } })
    $cv.Timer.Add_Tick({ Invoke-CaseViewTick })

    Update-CaseViewStore
    $cv.Timer.Start()
}

# Reads the store again (start, doctor change, re-read buttons) and redraws everything.
function Update-CaseViewStore {
    $cv = $script:CaseView
    if ($cv.SelOwner) { $cv.Doctor = "$($cv.Cfg.DoctorName)" }   # the PC owner's name may have been changed
    $cv.StartDate = Get-CaseViewStartText
    $st = Import-CaseStore $cv.Root "$($cv.Doctor)"
    $from = ConvertFrom-CaseDateText $cv.StartDate
    $rows = New-Object System.Collections.ArrayList; foreach ($r in @($st.Rows)) { if (([datetime]$r.Date).Date -ge $from) { [void]$rows.Add($r) } }   # rows before this resident's start are not counted
    $cv.Store = @{ Rows = $rows; Days = $st.Days; BadLines = $st.BadLines }
    Update-CaseTree; Update-CaseNumbers
}

function Test-CaseTextHas([string]$Text, [string]$Part) { $Text.IndexOf($Part, [StringComparison]::OrdinalIgnoreCase) -ge 0 }

function Update-CaseTree {
    $cv = $script:CaseView; if (-not $cv -or -not $cv.Store) { return }
    $groups = @(Group-CaseRows $cv.Store.Rows.ToArray())
    # expanded groups are remembered across rebuilds, also while a filter hides them
    if (-not $cv.Open) { $cv.Open = @{} }
    $open = $cv.Open; foreach ($nd in $cv.Tree.Nodes) { if ($nd.IsExpanded) { $open["$($nd.Tag)"] = $true } else { $open.Remove("$($nd.Tag)") } }
    $f = $cv.Search.Text.Trim()
    $catF = if ($cv.CatFilter -and $cv.CatFilter.SelectedIndex -gt 0) { [string]$cv.CatFilter.SelectedItem } else { $null }
    $cv.Tree.BeginUpdate()
    try {
        $cv.Tree.Nodes.Clear()
        foreach ($g in $groups) {
            if ($f -and -not (Test-CaseTextHas $g.Label $f) -and -not (Test-CaseTextHas $g.Key $f) -and -not @($g.Rows | Where-Object { $_.PSObject.Properties['Memo'] -and $_.Memo -and (Test-CaseTextHas ([string]$_.Memo) $f) }).Count) { continue }   # [찾기] also looks in the memo
            $rowsShown = @(if ($catF) { $g.Rows | Where-Object { $_.RowCategory -eq $catF } } else { $g.Rows })
            if ($catF -and $rowsShown.Count -eq 0) { continue }
            $text = if ($g.Rank -gt 0) { '[{2}] {0}    {1}건' -f $g.Label, $g.Count, $g.Category } else { '[{3}] {0}    {1}건 · 환자 {2}명' -f $g.Label, $g.Count, $g.Patients, $g.Category }
            $nd = [Windows.Forms.TreeNode]::new($text); $nd.Tag = $g.Key
            $kids = New-Object 'System.Windows.Forms.TreeNode[]' ($rowsShown.Count); $i = 0
            foreach ($r in $rowsShown) {   # inline Format-CaseLine: thousands of rows on every saved day
                $s = '{0}  {1}  {2}  {3}' -f $r.Plan, ([datetime]$r.Date).ToString('yyyy-MM-dd'), $r.PtNo, $r.Name; if ($r.Memo) { $s += "  메모: $($r.Memo)" }; if ($r.Provisional) { $s += ' (임시)' }
                $kids[$i] = [Windows.Forms.TreeNode]::new($s); $i++
            }
            if ($kids.Count) { $nd.Nodes.AddRange($kids) }
            [void]$cv.Tree.Nodes.Add($nd)
            if ($open.ContainsKey($g.Key)) { $nd.Expand() }
        }
    } finally { $cv.Tree.EndUpdate() }
    $plain = @($groups | Where-Object { $_.Rank -eq 0 }).Count
    $unread = @($groups | Where-Object { $_.Key -eq $script:CaseUnread } | ForEach-Object { $_.Count })
    # per category over everything (not filtered); counts only
    $cv.CatSummary.Text = (@(Get-CaseCategorySummary $groups) | ForEach-Object { '{0} {1}건·{2}명' -f $_.Category, $_.Count, $_.Patients }) -join ' | '
    $cv.Totals.Text = '총 {0}건 · 치료계획 {1}가지 · 판독 불가 {2}건' -f $cv.Store.Rows.Count, $plain, $(if ($unread.Count) { $unread[0] } else { 0 })
}

function Update-CaseNumbers {
    $cv = $script:CaseView; if (-not $cv -or -not $cv.Store) { return }
    $cfg = $cv.Cfg; $start = ConvertFrom-CaseDateText $cv.StartDate; $today = (Get-Date).Date
    $days = $cv.Store.Days; $total = 0; $done = 0; $last = $null; $failed = New-Object System.Collections.ArrayList
    for ($d = $start; $d -lt $today; $d = $d.AddDays(1)) {
        if (-not (Test-CaseWorkday $d $cfg)) { continue }
        $total++
        $e = $days[(ConvertTo-CaseDateText $d)]
        if (-not $e) { continue }
        if ($e.Status -in 'done', 'empty') { $done++; $last = $d }
        elseif ($e.Status -eq 'failed' -and [int]$e.Fails -ge 2) { [void]$failed.Add($d) }
    }
    $cv.Progress.Text = '수련 시작일 {0}   읽은 날 {1} / {2}일{3}' -f (ConvertTo-CaseDateText $start), $done, $total, $(if ($last) { ' ({0}까지)' -f (ConvertTo-CaseDateText $last) } else { '' })
    $left = @(Get-CasePendingDays $days $start $today $cfg).Count
    if ($left -gt 0) {
        $est = Get-CaseEstimate $left 18 ([int]$cfg.CaseTally.pauseSeconds)
        $cv.Estimate.Text = '남은 {0}일 · 예상 약 {1}시간 {2}분 (프로그램을 켜 두면 계속 읽음)' -f $left, [int][math]::Floor($est.TotalHours), $est.Minutes
    } else { $cv.Estimate.Text = '남은 날 없음 (오늘 예약은 켜 두면 1시간마다 다시 읽음)' }
    $cv.FailedDays = $failed.ToArray()
    if ($failed.Count) {
        $shown = @($failed | Select-Object -First 5 | ForEach-Object { ConvertTo-CaseDateText $_ }) -join ', '
        if ($failed.Count -gt 5) { $shown += ' …' }
        $cv.Failed.Text = '읽지 못한 날 {0}일: {1}' -f $failed.Count, $shown; $cv.RetryDay.Enabled = $true
    } else { $cv.Failed.Text = '읽지 못한 날 없음'; $cv.RetryDay.Enabled = $false }
}

# Empties the worker's queue: status line, day results (replacing that day's rows), log lines, end of the worker.
function Invoke-CaseViewTick {
    $cv = $script:CaseView; if (-not $cv) { return }
    $changed = $false; $ended = $null; $ev = $null
    while ($cv.Sync.Events.TryDequeue([ref]$ev)) {
        switch ($ev.Type) {
            'status' { $cv.Status.Text = '상태: ' + $ev.Text }
            'log' { try { & $cv.Log $ev.Text } catch {} }
            'day' {
                $d = ([datetime]$ev.Date).Date
                foreach ($r in @($cv.Store.Rows.ToArray() | Where-Object { ([datetime]$_.Date).Date -eq $d })) { $cv.Store.Rows.Remove($r) }
                foreach ($r in @($ev.Rows | Where-Object { $null -ne $_ })) { [void]$cv.Store.Rows.Add($r) }
                $st = if ($ev.Provisional) { 'provisional' } elseif (@($ev.Rows).Count) { 'done' } else { 'empty' }
                $cv.Store.Days[(ConvertTo-CaseDateText $d)] = [pscustomobject]@{ Status = $st; Fails = 0; ReadAt = (Get-Date) }
                $changed = $true
            }
            'ended' { $cv.PendingEnd = "$($ev.Reason)" }
        }
    }
    if ($changed) { Update-CaseTree; Update-CaseNumbers }
    # the end is handled only when nothing is starting/stopping and the runspace has really finished (else next tick)
    if ($cv.PendingEnd -and -not $cv.Busy -and (-not $cv.Worker -or $cv.Worker.Handle.IsCompleted)) { $ended = $cv.PendingEnd; $cv.PendingEnd = $null }
    if ($ended) {
        Close-CaseWorker $cv.Worker; $cv.Worker = $null
        $cv.Toggle.Text = '자동 읽기 켜기'; $cv.Toggle.Enabled = $true
        $cv.Status.Text = switch ($ended) { 'store' { '상태: 저장하지 못해 멈췄습니다 (data 폴더를 확인하세요)' } 'crash' { '상태: 오류로 멈췄습니다' } default { '상태: 꺼짐' } }
    }
}

# $true when reading started.
function Start-CaseAuto {
    $cv = $script:CaseView
    if ($cv.Worker) { return $true }
    if (-not (Assert-KoreanOcr)) { $cv.Status.Text = '상태: 한국어 OCR이 없어 읽지 않았습니다'; return $false }
    if ($cv.SelOwner) { $cv.Doctor = "$($cv.Cfg.DoctorName)" }
    if (-not "$($cv.Doctor)".Trim()) { $cv.Status.Text = '상태: 의사 이름을 먼저 설정하세요'; return $false }
    if ($cv.Sync.Doctor -ne "$($cv.Doctor)") { Update-CaseViewStore }   # doctor changed: that doctor's data
    $cv.Sync = New-CaseSync $cv.Root "$($cv.Doctor)" $cv.StartDate
    $cv.Worker = Start-CaseWorker $script:CaseViewCodeRoot $cv.Sync
    $cv.Toggle.Text = '자동 읽기 끄기'; $cv.Status.Text = '상태: 시작하는 중'
    $true
}

# Stops reading and waits for the EMR to be put back. $true when nothing is left running.
function Stop-CaseAuto {
    $cv = $script:CaseView
    if (-not $cv -or -not $cv.Worker) { return $true }
    if ($script:EmrLockHeld -and $script:EmrLockHeld[$script:EmrLockName]) { return $false }   # a lookup on this thread holds the EMR: the worker could not restore
    $wasBusy = $cv.Busy; $cv.Busy = $true   # the timer keeps updating the list but leaves the worker alone meanwhile
    $cv.Toggle.Enabled = $false; $cv.RangeReset.Enabled = $false; $cv.RetryDay.Enabled = $false
    $cv.Status.Text = '상태: 끄는 중: EMR 원래대로 되돌리는 중'
    $w = $cv.Worker
    try { $ok = Stop-CaseWorker $w $cv.Sync 120000 } finally { $cv.Busy = $wasBusy }
    if ($ok) { $cv.PendingEnd = $null; if ($cv.Worker -eq $w) { $cv.Worker = $null } }
    Invoke-CaseViewTick
    if ($ok) { $cv.Toggle.Text = '자동 읽기 켜기'; if ($cv.Status.Text -like '*끄는 중*') { $cv.Status.Text = '상태: 꺼짐' } }
    $cv.Toggle.Enabled = $true; $cv.RangeReset.Enabled = $true; Update-CaseNumbers
    [bool]$ok
}

# settings.json caseTally.autoStart (UTF-8 with BOM, like the doctor name).
function Save-CaseAutoStart([string]$Root, [bool]$On) {
    $p = Join-Path $Root 'config\settings.json'
    $r = Read-JsonFile $p; if (-not $r.Ok) { throw (New-SettingsBrokenError) }; $s = $r.Data
    if (-not $s.caseTally) { $s | Add-Member -NotePropertyName caseTally -NotePropertyValue ([pscustomobject]@{ startDate = '2025-03-01'; autoStart = $On; pauseSeconds = 3; todayRefreshMinutes = 60 }) -Force }
    else { $s.caseTally.autoStart = $On }
    Write-JsonFileAtomic $p $s 8
}

# Marks working days between the two dates as unread; reading picks them up again in order. Shown rows stay until then.
function Invoke-CaseRangeReset([datetime]$From, [datetime]$To) {
    $cv = $script:CaseView
    if ($To -lt $From) { $x = $From; $From = $To; $To = $x }
    $list = New-Object System.Collections.Generic.List[datetime]
    for ($d = $From.Date; $d -le $To.Date; $d = $d.AddDays(1)) { if (Test-CaseWorkday $d $cv.Cfg) { $list.Add($d) } }
    if ($list.Count) { Add-CaseDayStatus $cv.Root "$($cv.Doctor)" $list.ToArray() 'reset' }
    $cv.Sync.Reload = $true   # a running worker reads its day list again
    Update-CaseViewStore
}

# Free-slot lookup running (it holds the EMR lock): the case buttons wait.
function Set-CaseButtonsEnabled([bool]$On) {
    $cv = $script:CaseView; if (-not $cv) { return }
    if ($On -and $cv.Busy) { return }   # a stop is still in progress: it turns the buttons back on itself
    $cv.Toggle.Enabled = $On; $cv.RangeReset.Enabled = $On
    if ($On) { Update-CaseNumbers } else { $cv.RetryDay.Enabled = $false }
}

function Invoke-CaseRetryFailed {
    $cv = $script:CaseView
    $days = @($cv.FailedDays)
    if ($days.Count) { Add-CaseDayStatus $cv.Root "$($cv.Doctor)" ([datetime[]]$days) 'reset' }
    $cv.Sync.Reload = $true
    Update-CaseViewStore
}

# Small window with two dates; returns @(from, to) or $null.
function Show-CaseRangeDialog {
    $f = New-Object Windows.Forms.Form; $f.Text = '기간 다시 읽기'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.StartPosition = 'CenterParent'; $f.ClientSize = New-Object System.Drawing.Size(330, 150)
    $l = New-Object Windows.Forms.Label; $l.Text = '이 기간의 날들을 다시 읽습니다 (기존 목록은 새로 읽을 때까지 보임).'; $l.SetBounds(12, 10, 306, 36); $f.Controls.Add($l)
    $a = New-Object Windows.Forms.DateTimePicker; $a.Format = 'Short'; $a.SetBounds(12, 52, 140, 24); $f.Controls.Add($a)
    $b = New-Object Windows.Forms.DateTimePicker; $b.Format = 'Short'; $b.SetBounds(178, 52, 140, 24); $f.Controls.Add($b)
    $ok = New-Object Windows.Forms.Button; $ok.Text = '다시 읽기'; $ok.DialogResult = 'OK'; $ok.SetBounds(132, 104, 90, 30); $f.Controls.Add($ok)
    $no = New-Object Windows.Forms.Button; $no.Text = '취소'; $no.DialogResult = 'Cancel'; $no.SetBounds(228, 104, 90, 30); $f.Controls.Add($no)
    $f.AcceptButton = $ok; $f.CancelButton = $no
    try { if ($f.ShowDialog([System.Windows.Forms.Form]::ActiveForm) -eq 'OK') { return @($a.Value.Date, $b.Value.Date) } } finally { $f.Dispose() }
    $null
}

# ---- residents (user 2026-12-08): the tally is for one resident at a time, from that resident's training start ----
# settings.json caseTally: yearStarts {"1","2","3"}, ownerYear (the PC owner), residents [{name, year}] (others), selected.
# The PC owner is always first and cannot be removed; their name is emr.doctorName.
$script:CaseOldFixedYearStarts = @{ '1' = '2026-03-02'; '2' = '2025-03-01'; '3' = '2024-03-01' }   # the 1.0.x built-in values: treated as 'not set by the user'

function Get-CaseYearStart($Cfg, [int]$Year) {
    $ys = $Cfg.CaseTally.yearStarts
    $v = if ($ys -and $ys."$Year" -and "$($ys."$Year")" -ne $script:CaseOldFixedYearStarts["$Year"]) { "$($ys."$Year")" } else { ConvertTo-CaseDateText (Get-CaseYearDefaults (Get-Date))["$Year"] }
    ConvertFrom-CaseDateText $v
}

function Get-CaseOwnerYear($Cfg) {
    $y = [int]$Cfg.CaseTally.ownerYear
    if ($y -ge 1 -and $y -le 3) { return $y }
    $s = ConvertFrom-CaseDateText "$($Cfg.CaseTally.startDate)"   # older settings: the year whose start matches startDate
    foreach ($k in 1..3) { if ((Get-CaseYearStart $Cfg $k) -eq $s) { return $k } }
    $ay = (Get-CaseYearDefaults (Get-Date))['1'].Year
    [math]::Max(1, [math]::Min(3, $ay - $s.Year + 1))
}

# Same list as the free-slot tab (io\Config.ps1 Get-ResidentRows): year order 3 -> 2 -> 1, the owner first of their year, no '(나)'.
function Get-CaseResidents($Cfg) { Get-ResidentRows $Cfg }

function Get-CaseViewStartText {
    $cv = $script:CaseView
    $me = @(Get-CaseResidents $cv.Cfg | Where-Object { $_.Name -eq $cv.Doctor }) | Select-Object -First 1
    $y = if ($me) { $me.Year } else { Get-CaseOwnerYear $cv.Cfg }
    ConvertTo-CaseDateText (Get-CaseYearStart $cv.Cfg $y)
}

# Changes caseTally in settings.json (UTF-8 with BOM) and the same object in memory.
function Update-CaseTallySettings([scriptblock]$Change) {
    $cv = $script:CaseView
    $p = Join-Path $cv.Root 'config\settings.json'
    $r = Read-JsonFile $p; if (-not $r.Ok) { throw (New-SettingsBrokenError) }; $s = $r.Data
    if (-not $s.caseTally) { $s | Add-Member -NotePropertyName caseTally -NotePropertyValue ([pscustomobject]@{ startDate = '2025-03-01'; autoStart = $false; pauseSeconds = 3; todayRefreshMinutes = 60 }) -Force }
    & $Change $s.caseTally
    Write-JsonFileAtomic $p $s
    if ($cv.Cfg.CaseTally -ne $s.caseTally) { & $Change $cv.Cfg.CaseTally }
}

function Update-CaseResidentCombo {
    $cv = $script:CaseView
    $list = @(Get-CaseResidents $cv.Cfg)
    $cv.FillingCombo = $true
    try {
        $cv.Resident.Items.Clear(); $cv.ResidentNames = @($list | ForEach-Object { $_.Name })
        foreach ($r in $list) {
            [void]$cv.Resident.Items.Add(('{0} · {1}년차 · {2}부터' -f $r.Name, $r.Year, (ConvertTo-CaseDateText (Get-CaseYearStart $cv.Cfg $r.Year))))
        }
        $i = [array]::IndexOf([string[]]$cv.ResidentNames, "$($cv.Doctor)")
        if ($i -lt 0) { $i = [array]::IndexOf([string[]]$cv.ResidentNames, "$($cv.Cfg.DoctorName)") }
        $cv.Resident.SelectedIndex = $(if ($i -ge 0) { $i } else { 0 })
    } finally { $cv.FillingCombo = $false }
}

# Shows that resident's cases; reading (if on) stops, the EMR is put back, and reading starts again for that resident.
# $false when reading could not be stopped now (a free-slot lookup holds the EMR).
function Select-CaseResident([string]$Name, [switch]$Force) {
    $cv = $script:CaseView
    $me = @(Get-CaseResidents $cv.Cfg | Where-Object { $_.Name -eq $Name }) | Select-Object -First 1
    if (-not $me) { return $false }
    if ($Name -eq $cv.Doctor -and -not $Force) { Update-CaseResidentCombo; return $true }
    $wasOn = [bool]$cv.Worker
    if ($wasOn -and -not (Stop-CaseAuto)) { Update-CaseResidentCombo; return $false }
    $cv.Doctor = $Name; $cv.SelOwner = [bool]$me.Owner
    Update-CaseTallySettings { param($t) $t | Add-Member -NotePropertyName selected -NotePropertyValue $(if ($me.Owner) { '' } else { $Name }) -Force }
    $cv.StartDate = Get-CaseViewStartText
    $cv.Sync = New-CaseSync $cv.Root $cv.Doctor $cv.StartDate
    $cv.Open = @{}
    Update-CaseViewStore; Update-CaseResidentCombo
    if ($wasOn) { [void](Start-CaseAuto) }
    $true
}

# The PC owner's name changed (settings): reading stops, and if the owner's cases were on screen the new name takes them over.
function Update-CaseOwner([string]$OldName, [string]$NewName) {
    $cv = $script:CaseView; if (-not $cv) { return }
    [void](Stop-CaseAuto)
    if ($cv.SelOwner -or "$($cv.Doctor)" -eq $OldName) {
        $cv.Doctor = $NewName; $cv.SelOwner = $true; $cv.StartDate = Get-CaseViewStartText
        $cv.Sync = New-CaseSync $cv.Root $cv.Doctor $cv.StartDate; $cv.Open = @{}
    }
    Update-CaseResidentCombo; Update-CaseViewStore
}

# [설정 ▾] -> 학년 시작일: the day each year's training starts (the tally counts from there). Saving also marks this academic year as checked.
function Show-CaseYearStartDialog {
    $cv = $script:CaseView; if (-not $cv) { return }
    $f = New-Object Windows.Forms.Form; $f.Text = '학년 시작일'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.StartPosition = 'CenterParent'; $f.ClientSize = New-Object System.Drawing.Size(300, 190); $f.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)
    $pk = @{}
    foreach ($y in 1..3) {
        $l = New-Object Windows.Forms.Label; $l.Text = "$y년차"; $l.SetBounds(16, 18 + ($y - 1) * 40, 60, 24); $f.Controls.Add($l)
        $d = New-Object Windows.Forms.DateTimePicker; $d.Format = 'Short'; $d.SetBounds(86, 16 + ($y - 1) * 40, 190, 26); $d.Value = (Get-CaseYearStart $cv.Cfg $y); $f.Controls.Add($d); $pk[$y] = $d
    }
    $ok = New-Object Windows.Forms.Button; $ok.Text = '저장'; $ok.DialogResult = 'OK'; $ok.SetBounds(100, 142, 84, 30); $f.Controls.Add($ok)
    $no = New-Object Windows.Forms.Button; $no.Text = '취소'; $no.DialogResult = 'Cancel'; $no.SetBounds(192, 142, 84, 30); $f.Controls.Add($no)
    $f.AcceptButton = $ok; $f.CancelButton = $no
    try {
        if ($f.ShowDialog([System.Windows.Forms.Form]::ActiveForm) -ne 'OK') { return }
        $vals = @{}; foreach ($y in 1..3) { $vals["$y"] = ConvertTo-CaseDateText $pk[$y].Value.Date }
        $yr = (Get-CaseYearDefaults (Get-Date))['1'].Year
        Update-CaseTallySettings { param($t) $t | Add-Member -NotePropertyName yearStarts -NotePropertyValue ([pscustomobject]$vals) -Force; $t | Add-Member -NotePropertyName yearCheckedFor -NotePropertyValue $yr -Force }
    } finally { $f.Dispose() }
    [void](Select-CaseResident "$($cv.Doctor)" -Force)
}

# Adds a resident or changes a year (the owner's too). $false for an empty name or a year outside 1-3.
function Set-CaseResident([string]$Name, [int]$Year) {
    $cv = $script:CaseView; $Name = $Name.Trim()
    if (-not (Set-ResidentEntry $cv.Cfg $Name $Year)) { return $false }
    if ($Name -eq $cv.Doctor) { [void](Select-CaseResident $Name -Force) } else { Update-CaseResidentCombo }
    $true
}

# Removes a resident from the list (their saved cases stay in the data folder). The owner cannot be removed.
function Remove-CaseResident([string]$Name) {
    $cv = $script:CaseView
    if (-not $Name -or $Name -eq "$($cv.Cfg.DoctorName)") { return $false }
    if ($Name -eq $cv.Doctor -and -not (Select-CaseResident "$($cv.Cfg.DoctorName)")) { return $false }
    if (-not (Remove-ResidentEntry $cv.Cfg $Name)) { return $false }
    Update-CaseResidentCombo
    $true
}
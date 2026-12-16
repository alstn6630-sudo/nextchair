# SlotFlow.ps1 - the free-slot tab as three panels in one window: 1 pick a doctor -> 2 conditions -> 3 timetable (filled by App.ps1).
# Needs core\SlotPlan.ps1 and io\Config.ps1. Self-contained otherwise (own scale, colours and button style) so it can be built headless in tests.
# No patient data here: doctor names and treatment names only.

$script:SlotUi = $null; $script:PickedDoctor = ''; $script:SlotStart = (Get-Date).Date; $script:SlotWhen = '1개월'
$script:SfCfg = $null; $script:SfRoot = ''; $script:SfDocChoices = @(); $script:SfTreatChoices = @(); $script:SfLoading = $false

function Get-SfPx([double]$v) { [int][math]::Round($v * $script:SfS) }
function Get-SfColor([string]$h) { [System.Drawing.ColorTranslator]::FromHtml($h) }
function Set-SfBtn($b, $back, $fore, $border) {
    $b.FlatStyle = 'Flat'; $b.UseVisualStyleBackColor = $false; $b.BackColor = $back; $b.ForeColor = $fore
    if ($border) { $b.FlatAppearance.BorderColor = $border; $b.FlatAppearance.BorderSize = 1 } else { $b.FlatAppearance.BorderSize = 0 }
}
function Set-SfStatus([string]$t) { if (Get-Command Set-Status -ErrorAction SilentlyContinue) { Set-Status $t } }
function New-SfCtl($Parent, [string]$Type, [int]$X, [int]$Y, [int]$W, [int]$H, $Anchor = $null) {
    $c = New-Object "System.Windows.Forms.$Type"
    $c.Location = New-Object System.Drawing.Point($X, $Y); $c.Size = New-Object System.Drawing.Size($W, $H)
    if ($Anchor) { $c.Anchor = $Anchor }
    $Parent.Controls.Add($c); $c
}

# $Page: the '빈 시간 조회' TabPage. The panels leave $StatusH pixels at the bottom for the shared status line.
function New-SlotFlowPages($Page, $Cfg, [string]$Root, [int]$StatusH = -1) {
    if (-not $script:TtS) { $g0 = $Page.CreateGraphics(); $script:TtS = if ($script:TtSOverride) { [double]$script:TtSOverride } else { $g0.DpiX / 96 }; $g0.Dispose() }
    $script:SfS = [double]$script:TtS
    $script:SfCfg = $Cfg; $script:SfRoot = $Root
    if ($StatusH -lt 0) { $StatusH = Get-SfPx 26 }
    $cw = $Page.ClientSize.Width; $chp = $Page.ClientSize.Height - $StatusH
    $bg = Get-SfColor '#F4F6F4'; $white = [System.Drawing.Color]::White; $green = Get-SfColor '#15803D'; $line = Get-SfColor '#C5CEC7'
    $ink1 = Get-SfColor '#181D19'; $ink2 = Get-SfColor '#3B433D'; $ink3 = Get-SfColor '#6E7770'
    $fTitle = New-Object System.Drawing.Font('Malgun Gothic', 14, [System.Drawing.FontStyle]::Bold)
    $fBody = New-Object System.Drawing.Font('Malgun Gothic', 11); $fSmall = New-Object System.Drawing.Font('Malgun Gothic', 9)
    $fBold = New-Object System.Drawing.Font('Malgun Gothic', 11, [System.Drawing.FontStyle]::Bold)
    $anchorAll = 'Top, Bottom, Left, Right'
    $mk = { $p = New-Object System.Windows.Forms.Panel; $p.Location = New-Object System.Drawing.Point(0, 0); $p.Size = New-Object System.Drawing.Size($cw, $chp); $p.Anchor = $anchorAll; $p.BackColor = $bg; $Page.Controls.Add($p); $p }
    $pick = & $mk; $cond = & $mk; $result = & $mk

    # ---- screen 1: pick a doctor ----
    # brand header (name in Korean + English, one line of cheer): about 60 px tall
    $bk = New-SfCtl $pick 'Label' (Get-SfPx 24) (Get-SfPx 8) (Get-SfPx 150) (Get-SfPx 36); $bk.Text = $script:AppNameKo; $bk.Font = (New-Object System.Drawing.Font('Malgun Gothic', 18, [System.Drawing.FontStyle]::Bold)); $bk.ForeColor = $green; $bk.UseMnemonic = $false
    $be = New-SfCtl $pick 'Label' (Get-SfPx 176) (Get-SfPx 20) (Get-SfPx 120) (Get-SfPx 22); $be.Text = $script:AppNameEn; $be.Font = $fSmall; $be.ForeColor = $ink3
    $bs = New-SfCtl $pick 'Label' (Get-SfPx 26) (Get-SfPx 44) (Get-SfPx 400) (Get-SfPx 20); $bs.Text = '보철과 전공의 화이팅!'; $bs.Font = $fSmall; $bs.ForeColor = $ink2
    $t1 = New-SfCtl $pick 'Label' (Get-SfPx 24) (Get-SfPx 76) (Get-SfPx 520) (Get-SfPx 34); $t1.Text = '누구의 시간표를 볼까요?'; $t1.Font = $fTitle; $t1.ForeColor = $ink1
    $h1 = New-SfCtl $pick 'Label' (Get-SfPx 26) (Get-SfPx 112) (Get-SfPx 600) (Get-SfPx 22); $h1.Font = $fSmall; $h1.ForeColor = $ink3
    $h1.Text = '이름은 EMR에 표시되는 그대로 적어야 합니다. 두 번 누르거나 Enter를 누르면 다음으로 넘어갑니다.'
    $lst = New-SfCtl $pick 'ListBox' (Get-SfPx 24) (Get-SfPx 140) (Get-SfPx 380) (Get-SfPx 280); $lst.Font = $fBody; $lst.IntegralHeight = $false; $lst.BorderStyle = 'FixedSingle'
    $btnAdd = New-SfCtl $pick 'Button' (Get-SfPx 24) (Get-SfPx 430) (Get-SfPx 110) (Get-SfPx 32); $btnAdd.Text = '이름 추가'; Set-SfBtn $btnAdd $white $ink2 $line
    $btnRemove = New-SfCtl $pick 'Button' (Get-SfPx 142) (Get-SfPx 430) (Get-SfPx 110) (Get-SfPx 32); $btnRemove.Text = '이름 지우기'; Set-SfBtn $btnRemove $white $ink2 $line
    $btnNext = New-SfCtl $pick 'Button' (Get-SfPx 284) (Get-SfPx 430) (Get-SfPx 120) (Get-SfPx 32); $btnNext.Text = '다음 →'; $btnNext.Font = $fBold; Set-SfBtn $btnNext $green $white $null

    # ---- screen 2: conditions ----
    $lblCond = New-SfCtl $cond 'Label' (Get-SfPx 24) (Get-SfPx 20) (Get-SfPx 560) (Get-SfPx 34); $lblCond.Font = $fTitle; $lblCond.ForeColor = $ink1; $lblCond.AutoEllipsis = $true; $lblCond.UseMnemonic = $false
    $btnBackPick = New-SfCtl $cond 'Button' ($cw - (Get-SfPx (12 + 76 + 8 + 160))) (Get-SfPx 7) (Get-SfPx 160) (Get-SfPx 30) 'Top, Right'; $btnBackPick.Text = '← 의사 다시 고르기'; Set-SfBtn $btnBackPick $white $ink2 $line
    $lx = Get-SfPx 28; $cx = Get-SfPx 132; $y0 = Get-SfPx 74; $dy = Get-SfPx 52
    $row = { param($i, $text) $l = New-SfCtl $cond 'Label' $lx ($y0 + $i * $dy + (Get-SfPx 4)) (Get-SfPx 100) (Get-SfPx 26); $l.Text = $text; $l.Font = $fBody; $l.ForeColor = $ink2 }
    & $row 0 '진료'; & $row 1 '소요 시간'; & $row 2 '언제'; & $row 3 '읽을 날짜'; & $row 4 '오전/오후'
    $cmbTreat = New-SfCtl $cond 'ComboBox' $cx ($y0) (Get-SfPx 440) (Get-SfPx 30); $cmbTreat.DropDownStyle = 'DropDownList'; $cmbTreat.Font = $fBody; $cmbTreat.MaxDropDownItems = 20
    $num = New-SfCtl $cond 'NumericUpDown' $cx ($y0 + $dy) (Get-SfPx 80) (Get-SfPx 30); $num.Font = $fBody; $num.Minimum = 5; $num.Maximum = 480; $num.Increment = 10
    $num.Value = [decimal]([math]::Min(480, [math]::Max(5, $(if ($Cfg.DefaultDur -gt 0) { $Cfg.DefaultDur } else { 60 }))))
    $lu = New-SfCtl $cond 'Label' ($cx + (Get-SfPx 86)) ($y0 + $dy + (Get-SfPx 4)) (Get-SfPx 30) (Get-SfPx 26); $lu.Text = '분'; $lu.Font = $fBody; $lu.ForeColor = $ink2
    $lh = New-SfCtl $cond 'Label' ($cx + (Get-SfPx 124)) ($y0 + $dy + (Get-SfPx 7)) (Get-SfPx 420) (Get-SfPx 22); $lh.Text = '진료를 고르면 자동으로 채워집니다. 직접 고칠 수도 있습니다.'; $lh.Font = $fSmall; $lh.ForeColor = $ink3
    $whenBtns = @(); $labels = @(Get-SlotWhenLabels)
    for ($i = 0; $i -lt $labels.Count; $i++) {
        $b = New-SfCtl $cond 'Button' ($cx + $i * (Get-SfPx 70)) ($y0 + 2 * $dy) (Get-SfPx 66) (Get-SfPx 32); $b.Text = $labels[$i]; $b.Tag = $labels[$i]; $b.Font = $fBody
        Set-SfBtn $b $white $ink2 $line; $b.Add_Click({ param($s, $e) Set-SlotWhen ([string]$s.Tag) }); $whenBtns += $b
    }
    $lblRange = New-SfCtl $cond 'Label' $cx ($y0 + 3 * $dy + (Get-SfPx 4)) (Get-SfPx 290) (Get-SfPx 26); $lblRange.Font = $fBold; $lblRange.ForeColor = $ink1; $lblRange.UseMnemonic = $false
    $btnPrevDay = New-SfCtl $cond 'Button' ($cx + (Get-SfPx 296)) ($y0 + 3 * $dy) (Get-SfPx 84) (Get-SfPx 32); $btnPrevDay.Text = '◀ 하루'; Set-SfBtn $btnPrevDay $white $ink2 $line
    $btnNextDay = New-SfCtl $cond 'Button' ($cx + (Get-SfPx 386)) ($y0 + 3 * $dy) (Get-SfPx 84) (Get-SfPx 32); $btnNextDay.Text = '하루 ▶'; Set-SfBtn $btnNextDay $white $ink2 $line
    $cmbHalf = New-SfCtl $cond 'ComboBox' $cx ($y0 + 4 * $dy) (Get-SfPx 120) (Get-SfPx 30); $cmbHalf.DropDownStyle = 'DropDownList'; $cmbHalf.Font = $fBody
    [void]$cmbHalf.Items.AddRange(@('종일', '오전만', '오후만')); $cmbHalf.SelectedIndex = 0
    $btnRun = New-SfCtl $cond 'Button' ($cx + (Get-SfPx 330)) ($y0 + 5 * $dy + (Get-SfPx 6)) (Get-SfPx 140) (Get-SfPx 40); $btnRun.Text = '조회'
    $btnRun.Font = New-Object System.Drawing.Font('Malgun Gothic', 12, [System.Drawing.FontStyle]::Bold); Set-SfBtn $btnRun $green $white $null

    $script:SlotUi = [pscustomobject]@{
        Pick = $pick; Cond = $cond; Result = $result; DoctorList = $lst; BtnAdd = $btnAdd; BtnRemove = $btnRemove; BtnNext = $btnNext
        CmbTreat = $cmbTreat; NumMin = $num; WhenBtns = $whenBtns; LblRange = $lblRange; BtnPrevDay = $btnPrevDay; BtnNextDay = $btnNextDay
        CmbHalf = $cmbHalf; BtnRun = $btnRun; BtnBackPick = $btnBackPick; LblCondTitle = $lblCond; Green = $green; White = $white; Ink2 = $ink2
    }

    # events
    $lst.Add_SelectedIndexChanged({ Update-SfRemoveButton })
    $lst.Add_DoubleClick({ if ($script:SlotUi.DoctorList.SelectedIndex -ge 0) { Invoke-SlotPickNext } })
    $lst.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; Invoke-SlotPickNext } })
    $btnNext.Add_Click({ Invoke-SlotPickNext })
    $btnAdd.Add_Click({ Invoke-SlotManageResidents })
    $btnRemove.Add_Click({ Invoke-SlotManageResidents })
    $btnBackPick.Add_Click({ Show-SlotPage 'pick' })
    $cmbTreat.Add_SelectedIndexChanged({
        if ($script:SfLoading) { return }
        $n = [string]$script:SlotUi.CmbTreat.SelectedItem
        $m = Get-TreatmentMinutes $script:SfTreatChoices $n ([int]$script:SlotUi.NumMin.Value)
        $script:SlotUi.NumMin.Value = [decimal]([math]::Min(480, [math]::Max(5, $m))) })
    $btnPrevDay.Add_Click({ Step-SlotDay -1 }); $btnNextDay.Add_Click({ Step-SlotDay 1 })

    Update-SlotDoctorList ''
    Update-SlotTreatments
    Set-SlotWhen '1개월'
    Show-SlotPage 'pick'
    $script:SlotUi
}

function Show-SlotPage([string]$Name) {
    $u = $script:SlotUi; if (-not $u) { return }
    if ($Name -eq 'cond') {
        Update-SlotTreatments
        $u.LblCondTitle.Text = "$($script:PickedDoctor) 선생님의 빈 시간 찾기"
        $u.LblRange.Text = Format-SlotReadRange $script:SlotStart $script:SfCfg
    }
    $u.Pick.Visible = ($Name -eq 'pick'); $u.Cond.Visible = ($Name -eq 'cond'); $u.Result.Visible = ($Name -eq 'result')
    $script:SlotPage = $Name
}

function Update-SfRemoveButton {
    $u = $script:SlotUi; $i = $u.DoctorList.SelectedIndex
    $u.BtnRemove.Enabled = $true   # opens the resident window; the owner row is protected there
}

# Refills screen 1 from the shared resident list (config\doctors.json via Get-DoctorChoices), sorted by training year (no '(나)').
# Selects $Select, else the last picked name, else the first.
function Update-SlotDoctorList([string]$Select) {
    $u = $script:SlotUi; if (-not $u) { return }
    $dl = Import-ResidentList $script:SfRoot
    $script:SfDocChoices = Get-DoctorChoices $script:SfCfg   # returns the array itself (no @(): it would nest)
    $u.DoctorList.BeginUpdate(); $u.DoctorList.Items.Clear()
    foreach ($c in $script:SfDocChoices) { [void]$u.DoctorList.Items.Add($c.Label) }
    $u.DoctorList.EndUpdate()
    $want = if ($Select) { $Select } elseif ($dl.Last) { $dl.Last } else { '' }
    $idx = -1
    for ($i = 0; $i -lt $script:SfDocChoices.Count; $i++) { if ($script:SfDocChoices[$i].Name -eq $want) { $idx = $i; break } }
    if ($idx -lt 0 -and $script:SfDocChoices.Count -gt 0) { $idx = 0 }
    $u.DoctorList.SelectedIndex = $idx
    Update-SfRemoveButton
}

function Invoke-SlotPickNext {
    $u = $script:SlotUi; $i = $u.DoctorList.SelectedIndex
    if ($i -lt 0 -or $i -ge @($script:SfDocChoices).Count) { Set-SfStatus '의사를 먼저 고르세요. 목록이 비었으면 [이름 추가]로 넣거나 [설정 ▾] → 내 이름을 설정하세요.'; return }
    $script:PickedDoctor = [string]$script:SfDocChoices[$i].Name
    try { Set-ResidentLast $script:SfRoot $script:PickedDoctor } catch { }
    Show-SlotPage 'cond'
}

# [이름 추가] and [이름 지우기] both open the one resident window (names + training years), shared with the case tab.
function Invoke-SlotManageResidents {
    $keep = ''; $u = $script:SlotUi; if ($u -and $u.DoctorList.SelectedIndex -ge 0 -and $u.DoctorList.SelectedIndex -lt @($script:SfDocChoices).Count) { $keep = [string]$script:SfDocChoices[$u.DoctorList.SelectedIndex].Name }
    $owner = $null; if ($u) { $owner = $u.Pick.FindForm() }
    if (Show-ResidentDialog $script:SfCfg $owner) { Update-ResidentViews $keep }
}
# Reloads config\treatments.json every time screen 2 is shown (R11) and keeps the current pick when it is still there.
function Update-SlotTreatments {
    $u = $script:SlotUi; if (-not $u) { return }
    $tl = Import-TreatmentList $script:SfRoot
    $script:SfTreatChoices = Get-TreatmentChoices $tl.Items   # returns the array itself (no @(): it would nest)
    $keep = [string]$u.CmbTreat.SelectedItem
    $script:SfLoading = $true
    try {
        $u.CmbTreat.BeginUpdate(); $u.CmbTreat.Items.Clear()
        foreach ($c in $script:SfTreatChoices) { [void]$u.CmbTreat.Items.Add([string]$c.Name) }
        $u.CmbTreat.EndUpdate()
        if ($keep -and $u.CmbTreat.Items.Contains($keep)) { $u.CmbTreat.SelectedItem = $keep } else { $u.CmbTreat.SelectedIndex = -1 }
    } finally { $script:SfLoading = $false }
    if ($tl.Problem) { Set-SfStatus ("※ " + $tl.Problem) }
}

function Update-SfWhenButtons {
    foreach ($b in @($script:SlotUi.WhenBtns)) {
        if ([string]$b.Tag -eq $script:SlotWhen) { $b.BackColor = $script:SlotUi.Green; $b.ForeColor = $script:SlotUi.White }
        else { $b.BackColor = $script:SlotUi.White; $b.ForeColor = $script:SlotUi.Ink2 }
    }
}

function Set-SlotWhen([string]$When) {
    $script:SlotWhen = $(if (@(Get-SlotWhenLabels) -contains $When) { $When } else { '1개월' })
    $script:SlotStart = Get-SlotTargetStart (Get-Date).Date $script:SlotWhen $script:SfCfg
    if ($script:SlotUi) { $script:SlotUi.LblRange.Text = Format-SlotReadRange $script:SlotStart $script:SfCfg; Update-SfWhenButtons }
}

function Step-SlotDay([int]$Delta) {
    $script:SlotStart = Step-SlotStart $script:SlotStart $Delta $script:SfCfg
    $script:SlotWhen = ''   # the date no longer comes from a 'when' button: none stays marked
    if ($script:SlotUi) { $script:SlotUi.LblRange.Text = Format-SlotReadRange $script:SlotStart $script:SfCfg; Update-SfWhenButtons }
}

# Treatment name for the summary line: '' when nothing or '직접 입력' is chosen.
function Get-SlotTreatmentName {
    $n = [string]$script:SlotUi.CmbTreat.SelectedItem
    if ($n -eq '직접 입력') { '' } else { $n }
}

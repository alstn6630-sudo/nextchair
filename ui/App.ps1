# App.ps1 - WinForms front end. Run via run.cmd (needs -STA).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'ui\AppInfo.ps1')
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\ExcelParser.ps1')
. (Join-Path $root 'io\EmrAutomation.ps1'); . (Join-Path $root 'io\ScreenReader.ps1'); . (Join-Path $root 'io\SessionReader.ps1'); . (Join-Path $root 'io\FastEmr.ps1'); . (Join-Path $root 'io\TabSwitch.ps1'); . (Join-Path $root 'io\Credential.ps1'); . (Join-Path $root 'io\Flow.ps1'); . (Join-Path $root 'io\OcrCheck.ps1'); . (Join-Path $root 'io\Update.ps1'); . (Join-Path $root 'ui\UpdateView.ps1'); . (Join-Path $root 'ui\Format.ps1')
foreach ($f in 'ui\ResidentDialog.ps1', 'core\CaseCore.ps1', 'io\CaseStore.ps1', 'io\EmrLock.ps1', 'io\EmrDateTyped.ps1', 'io\AgentCursor.ps1', 'io\CaseFlow.ps1', 'io\CaseWorker.ps1', 'ui\CaseTallyView.ps1') { . (Join-Path $root $f) }   # case tally tab
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

Initialize-UserConfig $root   # missing user files come from *.default.json; a leftover personal name is removed from columns.json
[void](ConvertTo-ResidentListV2 $root)   # one-time: old doctors.json + caseTally.residents become one list (backed up first)
$cfg = Import-SlotConfig $root
$map = Set-ColumnMapOwner (Import-ColumnMap $root) (Get-ExcelOwnerName $cfg)
$logDir = Join-Path $root 'logs'; New-Item -ItemType Directory -Force $logDir | Out-Null
function Write-Log([string]$m) { Add-Content (Join-Path $logDir 'nextchair.log') ("{0:s} {1}" -f (Get-Date), $m) -Encoding UTF8 }   # steps/counts only, never patient data
function Clear-Temp {   # only files this app created (rsv_*); never the project root or the watch folder
    $t = $cfg.TempFolder; $tn = $t.TrimEnd([char]92)
    if (-not (Test-Path $t) -or $tn -ieq $root.TrimEnd([char]92) -or ($cfg.WatchFolder -and $tn -ieq $cfg.WatchFolder.TrimEnd([char]92))) { return }
    $left = 0; Get-ChildItem $t -File -Filter 'rsv_*' -ErrorAction SilentlyContinue | ForEach-Object { try { Remove-Item $_.FullName -Force -ErrorAction Stop } catch { $left++ } }
    if ($left) { Write-Log "temp-left=$left" }
}
Clear-Temp

$form = New-Object System.Windows.Forms.Form
$form.Text = (Get-AppTitle ''); $form.Size = New-Object System.Drawing.Size(1180, 780); $form.MinimumSize = New-Object System.Drawing.Size(1000, 680); $form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)
# Two tabs: the free-slot lookup (everything below) and the case tally. Sizes come from the tab page.
$tabs = New-Object System.Windows.Forms.TabControl; $tabs.Dock = 'Fill'; $form.Controls.Add($tabs)
$pageSlot = New-Object System.Windows.Forms.TabPage; $pageSlot.Text = '빈 시간 조회'; $pageCase = New-Object System.Windows.Forms.TabPage; $pageCase.Text = '케이스 집계'
$tabs.TabPages.Add($pageSlot); $tabs.TabPages.Add($pageCase)
[void]$tabs.Handle; $form.PerformLayout()
# The free-slot tab holds three panels (1 doctor -> 2 conditions -> 3 timetable, ui\SlotFlow.ps1) above one shared status line.
. (Join-Path $root 'ui\TimetableView.ps1'); . (Join-Path $root 'core\AvailList.ps1'); . (Join-Path $root 'ui\AvailListView.ps1'); . (Join-Path $root 'core\SlotPlan.ps1'); . (Join-Path $root 'ui\SlotFlow.ps1'); . (Join-Path $root 'ui\FirstRun.ps1'); . (Join-Path $root 'ui\ProblemReport.ps1')
[void](New-SlotFlowPages $pageSlot $cfg $root)
$resPanel = $script:SlotUi.Result
$cw = $resPanel.ClientSize.Width; $ch = $resPanel.ClientSize.Height
$pw = $pageSlot.ClientSize.Width; $ph = $pageSlot.ClientSize.Height

function Add-Ctl($ctl, $x, $y, $w, $h, $anchor = $null) { $ctl.Location = New-Object System.Drawing.Point($x, $y); $ctl.Size = New-Object System.Drawing.Size($w, $h); if ($anchor) { $ctl.Anchor = $anchor }; $resPanel.Controls.Add($ctl); $ctl }
# Timetable first (in screen 3): the progress line type and the scale come from it.
$tt = New-TimetableView $resPanel $cfg
$uiS = $script:TtS; function Px([double]$v) { [int][math]::Round($v * $uiS) }
$hex = { param($h) [System.Drawing.ColorTranslator]::FromHtml($h) }
$cWhite = [System.Drawing.Color]::White; $cGreen = (& $hex '#15803D'); $cLine = (& $hex '#C5CEC7'); $cInk1 = (& $hex '#181D19'); $cInk2 = (& $hex '#3B433D'); $cInk3 = (& $hex '#6E7770')
function Set-FlatBtn($b, $back, $fore, $border) {
    $b.FlatStyle = 'Flat'; $b.UseVisualStyleBackColor = $false; $b.BackColor = $back; $b.ForeColor = $fore
    if ($border) { $b.FlatAppearance.BorderColor = $border; $b.FlatAppearance.BorderSize = 1 } else { $b.FlatAppearance.BorderSize = 0 }
}
$pageSlot.UseVisualStyleBackColor = $false; $pageSlot.BackColor = $script:TtGdi.Bg
# screen 3 top bar (one line): ◀ week ▶ | what was looked up | ← 조건 / ← 의사 (중단 while reading) | 설정 ▾ (shared, on the tab page)
$btnWkPrev = Add-Ctl (New-Object System.Windows.Forms.Button) (Px 12) (Px 8) (Px 28) (Px 28); $btnWkPrev.Text = '◀'; Set-FlatBtn $btnWkPrev $cWhite $cInk2 $cLine
$lblWeek = Add-Ctl (New-Object System.Windows.Forms.Label) (Px 44) (Px 10) (Px 190) (Px 24); $lblWeek.Font = New-Object System.Drawing.Font('Malgun Gothic', 11, [System.Drawing.FontStyle]::Bold)
$lblWeek.ForeColor = $cInk1; $lblWeek.BackColor = $cWhite; $lblWeek.TextAlign = 'MiddleCenter'; $lblWeek.AutoEllipsis = $true
$btnWkNext = Add-Ctl (New-Object System.Windows.Forms.Button) (Px 238) (Px 8) (Px 28) (Px 28); $btnWkNext.Text = '▶'; Set-FlatBtn $btnWkNext $cWhite $cInk2 $cLine
Set-TtWeekControls $btnWkPrev $lblWeek $btnWkNext
$lblSummary = Add-Ctl (New-Object System.Windows.Forms.Label) (Px 278) (Px 10) ($cw - (Px (278 + 384))) (Px 24) 'Top, Left, Right'
$lblSummary.Font = New-Object System.Drawing.Font('Malgun Gothic', 10, [System.Drawing.FontStyle]::Bold); $lblSummary.ForeColor = $cInk1; $lblSummary.BackColor = $cWhite
$lblSummary.TextAlign = 'MiddleLeft'; $lblSummary.AutoEllipsis = $true; $lblSummary.UseMnemonic = $false
$btnBackPick = Add-Ctl (New-Object System.Windows.Forms.Button) ($cw - (Px (12 + 76 + 8 + 136))) (Px 7) (Px 136) (Px 30) 'Top, Right'; $btnBackPick.Text = '← 의사 다시 고르기'; Set-FlatBtn $btnBackPick $cWhite $cInk2 $cLine
$btnBackCond = Add-Ctl (New-Object System.Windows.Forms.Button) ($cw - (Px (12 + 76 + 8 + 136 + 8 + 136))) (Px 7) (Px 136) (Px 30) 'Top, Right'; $btnBackCond.Text = '← 조건 다시 고르기'; Set-FlatBtn $btnBackCond $cWhite $cInk2 $cLine
$btnCancel = Add-Ctl (New-Object System.Windows.Forms.Button) ($cw - (Px (12 + 76 + 8 + 136))) (Px 7) (Px 136) (Px 30) 'Top, Right'; $btnCancel.Text = '중단'; $btnCancel.Enabled = $false; Set-FlatBtn $btnCancel $cWhite $cGreen $cGreen
$btnCancel.Visible = $false
$fontBack = New-Object System.Drawing.Font('Malgun Gothic', 9); $btnBackPick.Font = $fontBack; $btnBackCond.Font = $fontBack
$btnBackCond.Add_EnabledChanged({ $btnBackCond.Visible = $btnBackCond.Enabled; $btnBackPick.Visible = $btnBackCond.Enabled; $btnCancel.Visible = -not $btnBackCond.Enabled })   # the way back while idle, 중단 while reading
$btnBackCond.Add_Click({ Show-SlotPage 'cond' }); $btnBackPick.Add_Click({ Show-SlotPage 'pick' })
# [설정 ▾] sits on the tab page itself, above all three screens
$btnSet = New-Object System.Windows.Forms.Button; $btnSet.Location = New-Object System.Drawing.Point(($pw - (Px (12 + 76))), (Px 7)); $btnSet.Size = New-Object System.Drawing.Size((Px 76), (Px 30)); $btnSet.Anchor = 'Top, Right'
$btnSet.Text = '설정 ▾'; Set-FlatBtn $btnSet $cWhite $cInk2 $cLine; $pageSlot.Controls.Add($btnSet); $btnSet.BringToFront()
$pb = New-Object TtProgressLine; [void](Add-Ctl $pb 0 (Px 44) $cw (Px 3) 'Top, Left, Right'); $pb.Minimum = 0; $pb.Maximum = [math]::Max(1, $cfg.Workdays * 2)
$topBar = Add-Ctl (New-Object System.Windows.Forms.Panel) 0 0 $cw (Px 44) 'Top, Left, Right'; $topBar.BackColor = $cWhite; $topBar.SendToBack()
# actions behind [설정 ▾]: hidden buttons keep the enabled state Start-EmrRun switches
$btnFile = Add-Ctl (New-Object System.Windows.Forms.Button) 0 0 10 10; $btnFile.Text = '엑셀 파일 조회'; $btnFile.Visible = $false
$btnCopy = Add-Ctl (New-Object System.Windows.Forms.Button) 0 0 10 10; $btnCopy.Text = '결과 복사'; $btnCopy.Visible = $false
$btnNext = Add-Ctl (New-Object System.Windows.Forms.Button) 0 0 10 10; $btnNext.Text = '다음 5일 보기'; $btnNext.Visible = $false
$btnLogin = Add-Ctl (New-Object System.Windows.Forms.Button) 0 0 10 10; $btnLogin.Text = 'EMR 로그인 정보'; $btnLogin.Visible = $false
$btnDoc = Add-Ctl (New-Object System.Windows.Forms.Button) 0 0 10 10; $btnDoc.Text = '내 이름(PC 주인) 설정'; $btnDoc.Visible = $false
$btnTreat = Add-Ctl (New-Object System.Windows.Forms.Button) 0 0 10 10; $btnTreat.Text = '진료 목록 열기'; $btnTreat.Visible = $false
$btnDiag = Add-Ctl (New-Object System.Windows.Forms.Button) 0 0 10 10; $btnDiag.Text = '문제 보고…'; $btnDiag.Visible = $false
# body: timetable across the full width; bottom: one-line detail bar. The status line below it belongs to the tab page (all three screens).
$avW = if ($cw -lt (Px 1100)) { Px 180 } else { Px 200 }   # list of free gaps (core\AvailList.ps1) on the right of the timetable
$tt.Host.Bounds = New-Object System.Drawing.Rectangle((Px 12), (Px 53), ($cw - (Px 24) - $avW - (Px 8)), ($ch - (Px 83))); $tt.Host.Anchor = 'Top, Bottom, Left, Right'
[void](New-AvailListView $resPanel ($cw - (Px 12) - $avW) (Px 53) $avW ($ch - (Px 83)))
$script:OnTimetableFreeSelected = { param($hit) Select-AvailItemByStart $hit.Ref.Free.Start }
$tt.Detail.Bounds = New-Object System.Drawing.Rectangle((Px 12), ($ch - (Px 28)), ($cw - (Px 24)), (Px 24)); $tt.Detail.Anchor = 'Bottom, Left, Right'
$status = New-Object System.Windows.Forms.Label; $status.Location = New-Object System.Drawing.Point((Px 12), ($ph - (Px 23))); $status.Size = New-Object System.Drawing.Size(($pw - (Px 24)), (Px 20)); $status.Anchor = 'Bottom, Left, Right'
$pageSlot.Controls.Add($status); $status.AutoEllipsis = $true; $status.BackColor = [System.Drawing.Color]::Transparent; $status.UseMnemonic = $false
$fontStatus = New-Object System.Drawing.Font('Malgun Gothic', 9); $fontStatusB = New-Object System.Drawing.Font('Malgun Gothic', 9, [System.Drawing.FontStyle]::Bold)
$status.Font = $fontStatus; $status.ForeColor = $cInk3; $status.Text = '볼 의사를 고르고 [다음 →]을 누르세요.'
$cmbHalf = $script:SlotUi.CmbHalf   # half-day choice lives on screen 2
$tipStatus = New-Object System.Windows.Forms.ToolTip
$out = Add-Ctl (New-Object System.Windows.Forms.TextBox) 0 0 10 10
$out.Multiline = $true; $out.ReadOnly = $true
$out.Visible = $false   # text version, kept only for [결과 복사]; it holds that day's appointments with patient name and number (user decision 2026-12-16), so it goes to the clipboard only - never to a log or file
$btnWkPrev.Add_Click({ Step-TtWeek -1 }); $btnWkNext.Add_Click({ Step-TtWeek 1 })
$onLogin = { if (Show-EmrCredentialDialog $root) { Set-Status 'EMR 로그인 정보를 암호화해 저장했습니다.' } }
$btnLogin.Add_Click($onLogin)
# The PC owner's name exactly as the EMR shows it (EMR login user, case tally, always listed on screen 1). Saved in config\settings.json.
function Show-DoctorNameDialog {
    $f2 = New-Object System.Windows.Forms.Form; $f2.Text = '내 이름(PC 주인)';$f2.Size = New-Object System.Drawing.Size(360, 190); $f2.StartPosition = 'CenterParent'
    $f2.FormBorderStyle = 'FixedDialog'; $f2.MaximizeBox = $false; $f2.MinimizeBox = $false; $f2.Font = $form.Font
    $lb = New-Object System.Windows.Forms.Label; $lb.Location = New-Object System.Drawing.Point(16, 14); $lb.Size = New-Object System.Drawing.Size(320, 44); $lb.Text = 'EMR에 표시되는 내 이름을 그대로 입력하세요. (예: 홍길동)'; $f2.Controls.Add($lb)
    $tb = New-Object System.Windows.Forms.TextBox; $tb.Location = New-Object System.Drawing.Point(16, 62); $tb.Size = New-Object System.Drawing.Size(310, 26); $tb.Text = $cfg.DoctorName; $f2.Controls.Add($tb)
    $ok = New-Object System.Windows.Forms.Button; $ok.Location = New-Object System.Drawing.Point(16, 100); $ok.Size = New-Object System.Drawing.Size(100, 30); $ok.Text = '저장'; $ok.DialogResult = 'OK'; $f2.Controls.Add($ok); $f2.AcceptButton = $ok
    if ($f2.ShowDialog($form) -ne 'OK' -or -not $tb.Text.Trim()) { return $false }
    $name = $tb.Text.Trim()
    $p = Join-Path $root 'config\settings.json'
    $s = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json; $s.emr.doctorName = $name
    [IO.File]::WriteAllText($p, ($s | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $true))
    $cfg.DoctorName = $name; $map = Set-ColumnMapOwner $map $name; $form.Text = (Get-AppTitle $name)
    $true
}
$onDoc = { $oldOwner = $cfg.DoctorName; if (Show-DoctorNameDialog) {
    if ($script:CaseView) { [void](Stop-CaseAuto); Update-CaseViewStore }   # case reading stops (EMR put back); the new doctor's data is shown
    if ($oldOwner -and $script:PickedDoctor -eq $oldOwner) { $script:PickedDoctor = $cfg.DoctorName }   # the owner's entry follows the new name
    Update-SlotDoctorList $script:PickedDoctor
    Set-Status "내 이름을 '$($cfg.DoctorName)'(으)로 저장했습니다." } }
$btnDoc.Add_Click($onDoc)
# Treatment list: opened in Notepad only when the user asks; screen 2 reads it again each time it is shown.
$onTreat = {
    $trPath = Join-Path $root 'config\treatments.json'
    if (-not (Test-Path $trPath)) { Set-Status '※ 진료 목록 파일(config\treatments.json)이 없습니다.'; return }
    Start-Process notepad.exe $trPath
    Set-Status '메모장에서 고치고 저장하면, 조건 화면을 다시 열 때 반영됩니다.'
}
$btnTreat.Add_Click($onTreat)
# Holiday list runs out at the end of each year: warn 60 days ahead (config\holidays.json must be extended by hand)
function Get-HolidayWarning {
    $last = @($cfg.Holidays + $cfg.HolidayAdd | Where-Object { $_ } | ForEach-Object { try { [datetime]::ParseExact(([string]$_).Substring(0, 10), 'yyyy-MM-dd', $null) } catch { } } | Sort-Object) | Select-Object -Last 1
    if (-not $last) { return '※ 공휴일 목록(config\holidays.json)이 비어 있습니다.' }
    $end = Get-RangeEnd (Get-SlotTargetStart (Get-Date).Date '6개월' $cfg) $cfg   # the farthest lookup (R10)
    if ($last -lt $end -or ($last - (Get-Date).Date).TotalDays -lt 60) { return "※ 공휴일 목록이 $($last.ToString('yyyy-MM-dd'))까지만 있습니다. config\holidays.json에 다음 해 공휴일을 추가하세요." }
    ''
}
$form.Add_Shown({ $hw = Get-HolidayWarning; if ($hw) { Set-Status $hw } })
# First run on this PC / Windows user: name, login department, password (once). Runs before the case tally auto-start below.
function Update-SlotOwnerUi { $form.Text = (Get-AppTitle $cfg.DoctorName); Update-SlotDoctorList $script:PickedDoctor }
$form.Add_Shown({
    if (Test-FirstRunNeeded $cfg $root) {
        if (Show-FirstRunDialog $root $cfg) { Update-SlotOwnerUi; Set-Status '처음 설정을 저장했습니다. 볼 의사를 고르고 [다음 →]을 누르세요.' }
        else { Set-Status '※ 처음 설정을 마치지 않았습니다. 조회하려면 내 이름이 필요합니다.' }
    } })
if ($cfg.DoctorName) { $form.Text = (Get-AppTitle $cfg.DoctorName) }

# Progress text for the EMR steps
function Get-StepText([string]$s) {
    if ($s -match '^sched (.+)') { return "1단계(과별 스케줄) $($Matches[1]) 읽는 중" }
    if ($s -match '^day (.+)') { return "2단계(의사별 환자) $($Matches[1]) 읽는 중" }
    if ($s -eq 'open') { return 'EMR 외래예약리스트 여는 중' }
    if ($s -match '^login: (.+)') { return "EMR 로그인: $($Matches[1])" }
    if ($s -match '^stage') { return "EMR 조회 중 ($s)" }
    "EMR 조회 중 ($s)"
}
$onCopy = { if ($out.Text) { [System.Windows.Forms.Clipboard]::SetText($out.Text); Set-Status '결과를 복사했습니다.' } }
$btnCopy.Add_Click($onCopy)
$btnCancel.Add_Click({ $global:SlotCancel = $true; $btnCancel.Enabled = $false; Set-Status '중단하는 중... (EMR 화면을 원래대로 되돌립니다)' })

# one status line; the full text (several lines) is in its tooltip. Warnings and failures are bold and dark.
function Set-Status([string]$t) {
    $status.Text = ($t -replace '\r?\n', '  '); $tipStatus.SetToolTip($status, $t)
    $warn = ($t -match '※|실패'); $status.Font = $(if ($warn) { $fontStatusB } else { $fontStatus }); $status.ForeColor = $(if ($warn) { $cInk1 } else { $cInk3 })
    [System.Windows.Forms.Application]::DoEvents()
}
function Get-SelectedMinutes { [int]$script:SlotUi.NumMin.Value }
# One line on screen 3: whose timetable, which treatment and length, which dates. Doctor names only, no patient data.
function Update-SlotSummary([string]$Doctor = $script:PickedDoctor, $Start = $script:SlotStart, [string]$Source = '') {
    $who = if ($Doctor) { $Doctor } else { '(의사 미선택)' }
    $maxCh = [int]([math]::Floor($lblSummary.Width / (Px 13)))   # bold 10pt Korean text is about 13 px per character
    $lblSummary.Text = Format-SlotSummary $who (Get-SlotTreatmentName) (Get-SelectedMinutes) ([datetime]$Start) $cfg $Source $maxCh
    $tipStatus.SetToolTip($lblSummary, $lblSummary.Text)
}

# Last result kept in memory so a different visit length / half-day filter is shown instantly, without reading the EMR again.
$script:Last = $null
function Update-ResultView {
    $L = $script:Last; if (-not $L) { return }
    $min = Get-SelectedMinutes
    $nDays = ($L.End - $L.Start).Days + 1
    $slots = @(Find-Slots $L.Start $nDays ([timespan]::FromMinutes($min)) $L.Blocks $cfg)
    if ($cmbHalf.SelectedIndex -gt 0) {
        $pmStart = [timespan]$cfg.Work[1][0]
        foreach ($s in $slots) {
            $had = @($s.Candidates).Count
            $s.Candidates = @($s.Candidates | Where-Object { if ($cmbHalf.SelectedIndex -eq 1) { $_.Start.TimeOfDay -lt $pmStart } else { $_.Start.TimeOfDay -ge $pmStart } })
            if ($had -gt 0 -and $s.Candidates.Count -eq 0) { $s.Reason = 'filtered' }
        }
    }
    $script:ViewSlots = @($slots); $script:ViewPending = @{}
    $pending = ''
    if ($L.Done) {
        $left = @($slots | Where-Object { $_.Reason -notin 'weekend', 'holiday' -and -not $L.Done.ContainsKey($_.Date.ToString('yyyy-MM-dd')) })
        $slots = @($slots | Where-Object { $_.Reason -in 'weekend', 'holiday' -or $L.Done.ContainsKey($_.Date.ToString('yyyy-MM-dd')) })
        foreach ($x in $left) { $script:ViewPending[$x.Date.ToString('yyyy-MM-dd')] = $true }
        if ($left.Count) { $pending = "`r`n... 읽는 중: " + (($left | ForEach-Object { $_.Date.ToString('MM-dd') }) -join ', ') }
    }
    $when = if ($L.At) { "   (조회 시각 $($L.At.ToString('MM-dd HH:mm')), 이후 바뀐 예약은 반영 안 됨)" } else { '' }
    $head = if ($L.Source) { "엑셀 파일: " + $L.Source } else { "의사: " + $L.Doctor }
    $out.Text = ($head + $when + "`r`n") + (Format-SlotResult $slots $min $L.Notes @($L.Blocks)) + $pending
    Update-SlotSummary $L.Doctor $L.Start $L.Source
    Update-Timetable (Get-SelectedMinutes) $cmbHalf.SelectedIndex
    Update-AvailList @($script:ViewSlots) $min $cmbHalf.SelectedIndex $script:ViewPending $cfg (Get-Date)
}
$cmbHalf.Add_SelectedIndexChanged({ Update-ResultView })
function Show-FromFiles([string[]]$paths, [bool]$fromEmr = $false, [int]$emptyDays = 0) {
    $blocks = @(); $skipped = 0; $est = 0; $hour = $false; $minD = $null; $maxD = $null
    foreach ($p in $paths) {
        $r = Read-ScheduleFile $p $map $script:SlotStart.Date
        if ($r.Error) { $out.Text = ''; Set-Status $(if ($r.Error -eq '처음 설정에서 내 이름을 입력하세요.') { $r.Error } else { "엑셀을 해석하지 못해 결과를 표시하지 않습니다. 열 이름 설정(columns.json)을 확인하세요." }); Write-Log "parse-error"; return }
        $blocks += @($r.Blocks); $skipped += $r.Skipped; $est += $r.Estimated
        if ($r.Mode -eq 'hourblock') { $hour = $true }
        if ($r.MinDate -and (-not $minD -or $r.MinDate -lt $minD)) { $minD = $r.MinDate }
        if ($r.MaxDate -and (-not $maxD -or $r.MaxDate -gt $maxD)) { $maxD = $r.MaxDate }
    }
    $src = @($paths | ForEach-Object { Split-Path $_ -Leaf }); $srcText = if ($src.Count -gt 1) { "$($src[0]) 외 $($src.Count - 1)개" } else { "$($src[0])" }
    Show-Blocks $blocks $skipped $est $hour $minD $maxD $fromEmr $emptyDays -Source $(if ($fromEmr) { '' } else { $srcText })
}
# $RangeStart: the start date the data was read for (an EMR run passes its own; screen 2 may differ by then)
function Show-Blocks($blocks, [int]$skipped, [int]$est, [bool]$hour, $minD, $maxD, [bool]$fromEmr, [int]$emptyDays, $notes = @{}, [int]$unknownHalves = 0, $RangeStart = $null, [string]$Source = '') {
    $rs = if ($RangeStart) { ([datetime]$RangeStart).Date } else { $script:SlotStart.Date }
    $rangeEnd = Get-RangeEnd $rs $cfg
    if (-not $script:Last -or $script:Last.Start -ne $rs) { Reset-TtState }
    $script:Last = [pscustomobject]@{ Start = $rs; End = $rangeEnd; Blocks = @($blocks); Notes = $notes; Done = $null; At = $(if ($fromEmr) { Get-Date } else { $null }); Doctor = $script:PickedDoctor; Source = $Source }
    Update-ResultView
    $warn = if ($skipped -gt 0) { " / 해석 못 한 행 $skipped`개 제외" } else { '' }
    $estT = if ($est -gt 0) { " / 종료시각이 없어 30분으로 가정 $est`건" } else { '' }
    $cover = ''
    if (-not $fromEmr) {
        if (-not $minD) { $cover = "`r`n※ 주의: 파일에서 일정이 한 건도 읽히지 않았습니다. 모든 시간이 비어 보입니다." }
        elseif ($minD -gt $rs.AddDays(1) -or $maxD -lt $rangeEnd.AddDays(-2)) { $cover = "`r`n※ 주의: 파일의 일정 날짜($($minD.ToString('MM/dd')) ~ $($maxD.ToString('MM/dd')))가 조회 기간과 맞지 않을 수 있습니다. 다른 기간 파일이면 빈 시간이 실제보다 많게 나옵니다." }
    }
    $mode = if ($hour) { "`r`n※ 이 엑셀에는 예약 시작 분이 없어, 예약이 있는 시간대는 한 시간 전체를 찬 것으로 계산했습니다(실제보다 빈 시간이 적게 보일 수 있음)." } else { '' }
    $emptyT = if ($emptyDays -gt 0) { " / 예약이 없는 날 $emptyDays`일" } else { '' }
    $unkT = if ($unknownHalves -gt 0) { " / 판독 불가 $unknownHalves" + "반나절 제외" } else { '' }
    Set-Status "조회 완료: 일정 $(@($blocks).Count)건 반영$warn$estT$emptyT$unkT$mode$cover"
    Write-Log "ok blocks=$(@($blocks).Count) skipped=$skipped empty=$emptyDays"
}
function Show-FromFile([string]$path) { Show-FromFiles @($path) }

$onFile = {
    $script:Last = $null
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = '엑셀/표 파일|*.xls;*.xlsx;*.csv;*.txt;*.htm;*.html|모든 파일|*.*'
    if ($cfg.WatchFolder -and (Test-Path $cfg.WatchFolder)) { $dlg.InitialDirectory = $cfg.WatchFolder }
    if ($dlg.ShowDialog() -eq 'OK') { try { Show-SlotPage 'result'; Show-FromFile $dlg.FileName } catch { Set-Status '파일을 읽지 못했습니다.'; Write-Log "file-error $($_.Exception.GetType().Name)" } }
}
$btnFile.Add_Click($onFile)

# One EMR run for the picked doctor and the dates chosen on screen 2. Days appear in the result as soon as they are read.
# A run that stops before reading leaves the table as it was: the summary line must name the doctor and dates of that table, not the new choice.
function Restore-SlotSummaryToLast { if ($script:Last) { Update-SlotSummary $script:Last.Doctor $script:Last.Start $script:Last.Source } }
function Start-EmrRun {
    if (-not (Assert-KoreanOcr)) { Restore-SlotSummaryToLast; Set-Status '※ 한국어 OCR이 없어 조회하지 않았습니다. 안내를 따라 설치한 뒤 다시 시도하세요.'; return }
    if (-not $cfg.DoctorName) { if (Show-FirstRunDialog $root $cfg) { Update-SlotOwnerUi } else { Restore-SlotSummaryToLast; Set-Status '※ 내 이름(PC 주인)을 먼저 설정하세요. [설정 ▾] → 내 이름(PC 주인) 설정'; return } }
    if (-not $script:PickedDoctor) { Show-SlotPage 'pick'; Set-Status '볼 의사를 먼저 고르세요.'; return }
    # inputs off first: the lock wait below pumps messages, so nothing may start a second run or change the doctor or dates meanwhile
    $btnBackCond.Enabled = $false; $btnBackPick.Enabled = $false; $btnFile.Enabled = $false; $btnNext.Enabled = $false; $btnCancel.Enabled = $true; $global:SlotCancel = $false; $pb.Value = 0
    $btnDoc.Enabled = $false; $btnLogin.Enabled = $false   # the owner name and login must not change while reading
    $runDoctor = $script:PickedDoctor
    $mm = Get-EmrUserMismatch $cfg.DoctorName (Get-EmrWindowTitles $cfg)   # warn only; nothing is typed into an EMR that is already signed in
    if ($mm) { Set-Status ('※ ' + $mm) }
    Set-CaseButtonsEnabled $false
    $caseSync = if ($script:CaseView) { $script:CaseView.Sync } else { $null }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        # one EMR driver at a time: ask the case tally to pause after the day in hand, then take the EMR lock (up to 90 s)
        if ($caseSync) { $caseSync.Yield = $true }
        if ($script:CaseView -and $script:CaseView.Worker) { Set-Status '케이스 읽기가 하루를 마치길 기다리는 중' }
        $got = $false; $lw = [Diagnostics.Stopwatch]::StartNew()
        while (-not $got -and -not $global:SlotCancel -and $lw.Elapsed.TotalSeconds -lt 90) { $got = Enter-EmrLock 300; if (-not $got) { [System.Windows.Forms.Application]::DoEvents() } }
        if ($global:SlotCancel) { Restore-SlotSummaryToLast; Set-Status '중단했습니다. 아래 시간표는 이전 조회 결과입니다.'; return }
        if (-not $got) { Restore-SlotSummaryToLast; Set-Status '다른 조회가 EMR을 쓰고 있습니다. 잠시 뒤 다시 조회하세요. 아래 시간표는 이전 조회 결과입니다.'; return }
        $script:Last = $null; Reset-TtState
        $start = $script:SlotStart.Date; $end = Get-RangeEnd $start $cfg
        $skip = { param($d) ($cfg.Weekdays -notcontains [int]$d.DayOfWeek) -or (Test-Holiday $d $cfg) }
        $script:Last = [pscustomobject]@{ Start = $start; End = $end; Blocks = @(); Notes = @{}; Done = @{}; At = (Get-Date); Doctor = $runDoctor }
        Update-SlotSummary $runDoctor $start
        $out.Text = ''; Update-Timetable -Full   # clear the previous result at once
        $onDay = { param($d, $b, $note) $k = $d.ToString('yyyy-MM-dd'); $script:Last.Blocks += @($b); if ($note) { $script:Last.Notes[$k] = $note }; $script:Last.Done[$k] = $true; Update-ResultView; [System.Windows.Forms.Application]::DoEvents() }
        $log = { param($s) if ($global:SlotCancel) { throw (New-EmrError 'cancel' 'cancelled') }; if ($s -match '^(sched|day) ' -and $pb.Value -lt $pb.Maximum) { $pb.Value++ }; Set-Status (Get-StepText $s); if ($s -like 'login: *직접*') { [void][System.Windows.Forms.MessageBox]::Show($form, 'EMR 로그인 창에서 직접 로그인해 주세요.' + [Environment]::NewLine + '로그인이 끝나면 확인을 누르세요. 프로그램이 이어서 조회합니다.', 'EMR 로그인') }; Write-Log ("step {0} t={1}s" -f ($s -replace ':.*', ''), [int]$sw.Elapsed.TotalSeconds) }
        $r = Invoke-EmrFlow (New-SlotRunCfg $cfg $script:PickedDoctor) $start $end $skip $log $onDay   # login stays the PC owner (R8)
        Show-Blocks @($r.Blocks) 0 0 $false $null $null $true $r.EmptyDays $r.Notes $r.Unknown -RangeStart $start
        if ($r.CachedSessions -gt 0) { Set-Status ($status.Text + " / 과별 스케줄 $($r.CachedSessions)일은 최근 조회분 재사용") }
        if ($mm) { Set-Status ($tipStatus.GetToolTip($status) + "`r`n※ " + $mm) }
        Write-Log ("run-ok t={0}s cached={1} textcols rows={2} unread={3}" -f [int]$sw.Elapsed.TotalSeconds, $r.CachedSessions, [int]$r.TextRows, [int]$r.TextUnread)
    } catch {
        $stage = $_.Exception.Data['Stage']
        Write-Log ("emr-fail stage={0} t={1}s msg={2}" -f $stage, [int]$sw.Elapsed.TotalSeconds, ($_.Exception.Message -replace '[\r\n]', ' '))
        $script:Last = $null; $out.Text = ''; Update-Timetable -Full
        if ($stage -eq 'cancel') { Set-Status '중단했습니다. EMR 화면은 원래대로 되돌렸습니다.'; return }
        if ($stage -eq 'locked') { Set-Status 'EMR이 잠겨 있습니다(화면 보호). EMR 잠금을 풀고 다시 조회하세요.'; return }
        if ($stage -eq 'ambiguous') {
            if (Show-EmrWindowPicker) { $script:RerunEmr = $true; Set-Status '고른 EMR 창으로 다시 조회합니다.' } else { Set-Status 'EMR 창을 고르지 않아 조회하지 않았습니다. 프로그램이 쓸 EMR 창(환자진료 창이 아닌 것)을 골라야 합니다.' }
            return
        }
        if ($stage -eq 'screen' -and $runDoctor -ne $cfg.DoctorName) {
            Set-Status ("※ EMR 화면에서 '$runDoctor' 선생님을 진료의로 맞추지 못했습니다. 이름이 EMR 진료의 목록 표시와 똑같은지 확인하세요." + "`r`n→ EMR 화면은 원래대로 되돌렸습니다.")
            return
        }
        if ($stage -eq 'screen') {
            Set-Status ("※ EMR 예약 화면의 진료의 선택을 맞추지 못했습니다. EMR 외래예약리스트 화면이 열려 있는지 확인하고 다시 조회하세요." + "`r`n→ 계속 실패하면 [설정 ▾] → 문제 보고에서 만든 파일을 개발자에게 보내 주세요.")
            return
        }
        $why = if ($stage) { $_.Exception.Message } else { '예상하지 못한 오류' }
        Set-Status ("자동 조회 실패: " + $why + "`r`n→ 계속 실패하면 [설정 ▾] → 문제 보고에서 만든 파일을 개발자에게 보내 주세요.")
    } finally {
        Exit-EmrLock; if ($caseSync) { $caseSync.Yield = $false }   # case reading resumes and sets its own tab/doctor/date again
        Set-CaseButtonsEnabled $true
        Clear-Temp; $btnDoc.Enabled = $true; $btnLogin.Enabled = $true; $btnFile.Enabled = $true; $btnNext.Enabled = $true; $btnCancel.Enabled = $false; $pb.Value = 0
        $btnBackPick.Enabled = $true; $btnBackCond.Enabled = $true
    }
}
# [조회] on screen 2: go to screen 3 and read the EMR, unless the same doctor and dates were read in full less than 10 minutes ago (R9).
function Invoke-SlotRun {
    if (-not $script:PickedDoctor) { Show-SlotPage 'pick'; Set-Status '볼 의사를 먼저 고르세요.'; return }
    Show-SlotPage 'result'
    Update-SlotSummary
    if (Test-SlotNeedsRead $script:Last $script:PickedDoctor $script:SlotStart (Get-Date) $cfg) { Invoke-EmrRun }
    else { Update-ResultView; Set-Status '같은 의사·날짜를 10분 안에 읽은 결과로 다시 그렸습니다(진료 시간·오전/오후만 바뀜).' }
}
$script:SlotUi.BtnRun.Add_Click({ Invoke-SlotRun })
# Start-EmrRun, then once more if the user picked the EMR window in the middle (the lock is released in between).
function Invoke-EmrRun { $script:RerunEmr = $false; Start-EmrRun; if ($script:RerunEmr) { $script:RerunEmr = $false; Start-EmrRun } }
Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class EmrFlash {
  [StructLayout(LayoutKind.Sequential)] struct FWI { public uint cb; public IntPtr h; public uint f; public uint n; public uint t; }
  [DllImport("user32.dll")] static extern bool FlashWindowEx(ref FWI i);
  // taskbar button + caption flash only: no focus change, no window moved
  public static void Flash(IntPtr h) { FWI i = new FWI(); i.cb = (uint)Marshal.SizeOf(i); i.h = h; i.f = 3; i.n = 6; i.t = 0; FlashWindowEx(ref i); }
}
'@
# Asks which EMR window the program may drive when several could be. Remembered for this app session (and passed to the case tally).
function Show-EmrWindowPicker {
    $cands = @((Select-SlotEmrProcess @(Get-Process $cfg.Emr.processName -ErrorAction SilentlyContinue)).Cands)
    if ($cands.Count -lt 2) { return ($cands.Count -eq 1) }
    $dlg = New-Object System.Windows.Forms.Form; $dlg.Text = '프로그램이 쓸 EMR 창 고르기'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'; $dlg.Font = New-Object System.Drawing.Font('Malgun Gothic', 10); $dlg.ClientSize = New-Object System.Drawing.Size((Px 470), (Px (120 + 34 * $cands.Count)))
    $lb = New-Object System.Windows.Forms.Label; $lb.Location = New-Object System.Drawing.Point((Px 14), (Px 12)); $lb.Size = New-Object System.Drawing.Size((Px 442), (Px 44))
    $lb.Text = 'EMR 창이 여러 개라 어느 창을 써도 되는지 모릅니다. 환자를 보고 있는 창이 아닌, 프로그램이 써도 되는 창을 고르세요. [깜빡이기]를 누르면 그 창의 작업 표시줄 단추가 깜빡입니다.'
    $dlg.Controls.Add($lb); $radios = @()
    for ($i = 0; $i -lt $cands.Count; $i++) {
        $p = $cands[$i]; $tab = Get-EmrTabName $p.MainWindowTitle; if ((ConvertTo-SafeFormName $tab) -eq '(other)' -and $tab -ne 'EMR Main') { $tab = '다른 화면' }
        $t0 = try { $p.StartTime.ToString('HH:mm') } catch { '?' }
        $rb = New-Object System.Windows.Forms.RadioButton; $rb.Location = New-Object System.Drawing.Point((Px 18), (Px (62 + 34 * $i))); $rb.Size = New-Object System.Drawing.Size((Px 330), (Px 28))
        $rb.Text = "창 $($i + 1): $t0 에 연 창 · 지금 화면 [$tab]"; $rb.Tag = $p.Id; $dlg.Controls.Add($rb); $radios += $rb
        $fb = New-Object System.Windows.Forms.Button; $fb.Location = New-Object System.Drawing.Point((Px 354), (Px (60 + 34 * $i))); $fb.Size = New-Object System.Drawing.Size((Px 100), (Px 28)); $fb.Text = '깜빡이기'
        $fb.Tag = $p.MainWindowHandle; $fb.Add_Click({ param($s, $e) [EmrFlash]::Flash([IntPtr]$s.Tag) }); $dlg.Controls.Add($fb)
    }
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = '이 창 사용'; $ok.DialogResult = 'OK'; $ok.Size = New-Object System.Drawing.Size((Px 110), (Px 30)); $ok.Location = New-Object System.Drawing.Point((Px 226), (Px (72 + 34 * $cands.Count)))
    $no = New-Object System.Windows.Forms.Button; $no.Text = '취소'; $no.DialogResult = 'Cancel'; $no.Size = New-Object System.Drawing.Size((Px 110), (Px 30)); $no.Location = New-Object System.Drawing.Point((Px 344), (Px (72 + 34 * $cands.Count)))
    $dlg.Controls.Add($ok); $dlg.Controls.Add($no); $dlg.AcceptButton = $ok; $dlg.CancelButton = $no
    $res = $dlg.ShowDialog($form); $sel = @($radios | Where-Object { $_.Checked })
    $dlg.Dispose()
    if ($res -ne 'OK' -or $sel.Count -ne 1) { return $false }
    $script:SlotEmrPid = [int]$sel[0].Tag
    if ($script:CaseView -and $script:CaseView.Sync) { $script:CaseView.Sync.PreferPid = $script:SlotEmrPid }
    $true
}
# Diagnostics bundle for the developer: NO patient data (no screenshots, no OCR text), 케이스 데이터(data 폴더) 없음. Steps/timings log, PC and display info,
# EMR window structure (class names / titles of the program's own forms), settings without the saved password.
function Save-Diagnostics {
    $stamp = Get-Date -Format 'yyyyMMdd_HHmm'
    $dir = Join-Path $env:TEMP "nextchair_diag_$stamp"; New-Item -ItemType Directory -Force $dir | Out-Null
    $info = New-Object System.Collections.ArrayList
    [void]$info.Add("version: $script:AppVersion")
    [void]$info.Add("time: $(Get-Date -Format s)")
    [void]$info.Add("windows: $([Environment]::OSVersion.VersionString)  ps: $($PSVersionTable.PSVersion)")
    $g = $form.CreateGraphics(); [void]$info.Add("form dpi: $($g.DpiX)"); $g.Dispose()
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) { [void]$info.Add("screen: $($s.DeviceName) $($s.Bounds) primary=$($s.Primary)") }
    try { [void]$info.Add("ocr languages: " + (([Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]::AvailableRecognizerLanguages | ForEach-Object { $_.LanguageTag }) -join ',')) } catch { [void]$info.Add('ocr languages: (error)') }
    [void]$info.Add("cua-driver present: $(Test-Path $cfg.CuaExe)")
    foreach ($p in @(Get-Process $cfg.Emr.processName -ErrorAction SilentlyContinue)) {
        $title = ConvertTo-SafeFormName ($p.MainWindowTitle -replace '^.*?(\[REAL\]|\[)', '[')   # drop the user name; nothing that could be a patient
        $r = New-Object PwCap+RECT; [void][PwCap]::GetWindowRect($p.MainWindowHandle, [ref]$r)
        [void]$info.Add("emr process: args=$((Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine -replace '^.*?\.Exe""?\s*', '') title=$title rect=$($r.L),$($r.T),$($r.R - $r.L)x$($r.B - $r.T) iconic=$([EmrWinState]::IsIconic($p.MainWindowHandle))")
        try {
            $uroot = [System.Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle)
            $wins = $uroot.FindAll('Descendants', (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Window)))
            foreach ($w in $wins) { if ($w.Current.Name -match '\[\w+Form\]|리스트') { [void]$info.Add("   form: $(ConvertTo-SafeFormName $w.Current.Name) off=$($w.Current.IsOffscreen)") } }
        } catch {}
    }
    [void]$info.Add("locked: $(Test-EmrLocked $cfg)")
    [IO.File]::WriteAllLines((Join-Path $dir 'info.txt'), $info, (New-Object Text.UTF8Encoding $true))
    $logF = Join-Path $logDir 'nextchair.log'; if (Test-Path $logF) { Get-Content $logF -Tail 400 -Encoding UTF8 | Set-Content (Join-Path $dir 'nextchair.log') -Encoding UTF8 }
    $sj = Get-Content (Join-Path $root 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json; $sj.emr.doctorName = '(hidden)'
    [IO.File]::WriteAllText((Join-Path $dir 'settings.json'), ($sj | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $true))
    $zip = Join-Path ([Environment]::GetFolderPath('Desktop')) "nextchair_진단_$stamp.zip"
    if (Test-Path $zip) { Remove-Item $zip -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::CreateFromDirectory($dir, $zip)
    Remove-Item $dir -Recurse -Force
    $zip
}
$onDiag = {
    $logF = Join-Path $logDir 'nextchair.log'
    $tail = if (Test-Path $logF) { @(Get-Content $logF -Tail 400 -Encoding UTF8) } else { @() }
    $last = @(Get-LastProblemLines $tail 3)
    $os = [Environment]::OSVersion.VersionString
    $prev = "[진단 파일에 들어가는 것]`r`n- info.txt: 버전, Windows·화면 정보, EMR 창 구조(창 이름만)`r`n- nextchair.log: 마지막 400줄 (조회 단계와 오류 기록)`r`n- settings.json: 설정 값 (내 이름과 비밀번호는 가림)`r`n`r`n[최근 오류]`r`n" + $(if ($last.Count) { $last -join "`r`n" } else { '(최근 오류 기록 없음)' }) + "`r`n`r`n[로그 마지막 줄들]`r`n" + (@($tail | Select-Object -Last 15) -join "`r`n")
    $lastSafe = @(@(ConvertTo-ReportItems $tail 3) | ForEach-Object { Format-ReportItemLine $_ })   # messenger summary: items only, never the raw log line
    $sum = { param($zipName) Format-ProblemSummary $script:AppVersion $os (Get-Date) $lastSafe $zipName }.GetNewClosure()
    $sendJson = ''; $sendBlock = $null
    if (Test-ReportEndpoint $script:ReportEndpoint) {
        $sendJson = New-ErrorReportJson $script:AppVersion $os (Get-Date) @(ConvertTo-ReportItems $tail 5)
        $ep = $script:ReportEndpoint; $sendBlock = { param($j) Send-ErrorReport $ep $j }.GetNewClosure()
    }
    Show-ProblemReportDialog $form $prev $sum { Save-Diagnostics } { param($z) if ($z -and (Test-Path $z)) { Start-Process explorer.exe "/select,`"$z`"" } else { Start-Process explorer.exe ([Environment]::GetFolderPath('Desktop')) } } $sendJson $sendBlock
}
$btnDiag.Add_Click($onDiag)
# next 5 weekdays after the range on screen, same doctor and conditions
$onNext = {
    if (-not $script:PickedDoctor) { Show-SlotPage 'pick'; Set-Status '볼 의사를 먼저 고르세요.'; return }
    $base = if ($script:Last) { $script:Last.Start } else { $script:SlotStart }
    $script:SlotStart = Step-SlotStart (Get-RangeEnd $base $cfg) 1 $cfg
    $script:SlotWhen = ''; Update-SfWhenButtons   # 'next 5 days' is not a 'when' choice: no button stays marked
    $script:SlotUi.LblRange.Text = Format-SlotReadRange $script:SlotStart $cfg
    Show-SlotPage 'result'; Update-SlotSummary; Invoke-EmrRun
}
$btnNext.Add_Click($onNext)
# Update check (F9): at start in the background (silent when nothing is new or the net is down), and by hand from [설정 ▾]. The window is shown once per start.
function Invoke-UpdateOffered($rel) {
    if ((Show-UpdateDialog $rel $script:AppVersion) -ne 'now') { Set-Status "새 버전 $($rel.Version)이 있습니다. 나중에 [설정 ▾] → 업데이트 확인으로 받을 수 있습니다."; return }
    Invoke-UpdateNow $rel
}
# [지금 업데이트]: stop the EMR work first (no restore = no update), download + check, start tools\Update-Apply.ps1 from temp\update, close.
function Invoke-UpdateNow($rel) {
    $stopWork = {
        if ($btnCancel.Enabled) { Set-Status '※ 빈 시간 조회가 끝난 뒤에 업데이트하세요.'; return $false }
        if ($script:CaseView -and $script:CaseView.Worker) { Set-Status 'EMR를 원래대로 되돌리는 중...'; if (-not (Stop-CaseAuto)) { Set-Status '※ EMR를 되돌리지 못해 업데이트하지 않았습니다. 잠시 뒤 다시 시도하세요.'; return $false } }
        $true
    }
    if (-not (Invoke-UpdatePrepare $root $stopWork)) { return }
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor; Set-Status "새 버전 $($rel.Version)을 받는 중... (잠시 기다려 주세요)"
    try {
        $ProgressPreference = 'SilentlyContinue'
        $pk = Save-UpdatePackage $rel $root
        $tmp = Join-Path $root 'temp\update'; $ap = Join-Path $tmp 'Update-Apply.ps1'
        Copy-Item (Join-Path $pk.Dir 'tools\Update-Apply.ps1') $ap -Force
        $note = ("$($rel.Notes)" -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -First 1)
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $ap + '"'), '-Root', ('"' + $root + '"'), '-NewDir', ('"' + $pk.Dir + '"'), '-WaitPid', $PID, '-OldVersion', $script:AppVersion, '-NewVersion', $rel.Version)
        if ($pk.ToolsDir) { $argList += @('-ToolsDir', ('"' + $pk.ToolsDir + '"')) }
        $argList += @('-Note', ('"' + (("$note" -replace '"', "'") -replace '\\+$', '') + '"'))
        Write-Log "update: applying $($script:AppVersion) -> $($rel.Version)"
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -WindowStyle Hidden
        $script:CaseCloseDone = $true; $form.Close()
    } catch {
        Write-Log ('update: failed (' + $_.Exception.GetType().Name + ')')
        Set-Status ('※ 업데이트를 받지 못했습니다. 지금 버전은 그대로입니다. (' + $_.Exception.Message + ')')
    } finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}
function Start-UpdateCheck([bool]$Manual) {
    $uc = Import-UpdateConfig $root
    if (-not $Manual -and -not $uc.Check) { return }
    if (-not $uc.Repo) { if ($Manual) { Set-Status '업데이트 저장소가 설정되지 않았습니다. (config\update.json)' }; return }
    $script:UpdateManual = $Manual   # read by the callback below (no closure: the app's functions must stay visible to it)
    if ($Manual) { Set-Status '새 버전을 확인하는 중...' }
    Start-UpdateLookup $root $uc.Repo ({ param($rel)
        if (-not $rel) { Write-Log 'update: no answer'; if ($script:UpdateManual) { Set-Status '새 버전을 확인하지 못했습니다. (인터넷 연결을 확인하세요)' }; return }
        if ((Compare-AppVersion $rel.Version $script:AppVersion) -gt 0) { Write-Log "update: newer $($rel.Version)"; Invoke-UpdateOffered $rel }
        elseif ($script:UpdateManual) { Set-Status "최신 버전입니다. (지금 $script:AppVersion)" }
    })
}
$onUpdateCheck = { Start-UpdateCheck $true }
# [설정 ▾] menu: the same actions as the hidden buttons, enabled the same way (usable on all three screens)
$mnuSet = New-Object System.Windows.Forms.ContextMenuStrip; $mnuSet.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)
$mnuMap = @()
foreach ($e in @(@($btnFile, $onFile), @($btnCopy, $onCopy), @($btnNext, $onNext), $null, @($btnLogin, $onLogin), @($btnDoc, $onDoc), @($btnTreat, $onTreat), @($btnDiag, $onDiag), $null, @([pscustomobject]@{ Text = '업데이트 확인'; Enabled = $true }, $onUpdateCheck))) {
    if ($null -eq $e) { [void]$mnuSet.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)); continue }
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem($e[0].Text); $mi.Add_Click($e[1]); [void]$mnuSet.Items.Add($mi); $mnuMap += , @($mi, $e[0])
}
$mnuSet.Add_Opening({ foreach ($pr in $mnuMap) { $pr[0].Enabled = $pr[1].Enabled } })
$btnSet.Add_Click({ $mnuSet.Show($btnSet, 0, $btnSet.Height) })
# Case tally tab (its own worker runspace; log lines come back through the UI's Write-Log)
try {
    New-CaseTallyView $pageCase $cfg $root
    $script:CaseView.Log = { param($t) Write-Log $t }
} catch {   # a damaged case file must not stop the free-slot lookup from opening
    $script:CaseView = $null; Write-Log "case-view-fail $($_.Exception.GetType().Name)"
    $lblCaseErr = New-Object System.Windows.Forms.Label; $lblCaseErr.AutoSize = $true; $lblCaseErr.Location = New-Object System.Drawing.Point(16, 16)
    $lblCaseErr.Text = '케이스 집계 화면을 열지 못했습니다. data 폴더의 케이스 파일을 확인하세요. (빈 시간 조회는 그대로 쓸 수 있습니다)'
    $pageCase.Controls.Add($lblCaseErr)
}
$form.Add_Shown({ if ($script:CaseView -and $cfg.CaseTally.autoStart -and $cfg.DoctorName) { if (Assert-KoreanOcr -Quiet) { [void](Start-CaseAuto) } else { Set-Status '※ 한국어 OCR이 없어 자동 읽기를 시작하지 않았습니다. [빈 시간 조회]를 누르면 설치 안내가 나옵니다.' } } })   # it was on when the program was last closed
$form.Add_Shown({
    $done = Get-UpdateJustApplied $root $script:AppVersion; if ($done) { Set-Status "업데이트했습니다: $done" }   # once, after an update
    $form.BeginInvoke([Action]{ Start-UpdateCheck $false }) | Out-Null
})
$script:CaseClosing = $false; $script:CaseCloseDone = $false
$form.Add_FormClosing({ param($s, $e)
    if ($btnCancel.Enabled) { $e.Cancel = $true; Set-Status '조회 중에는 닫을 수 없습니다. 먼저 [중단]을 누르세요.'; return }
    if ($script:CaseCloseDone) { return }   # second Close after the EMR was put back
    if ($script:CaseClosing) { $e.Cancel = $true; return }   # closing already under way: one Stop-CaseAuto only
    if ($script:CaseView -and $script:CaseView.Worker) {   # reading is on: put the EMR back first, then close (autoStart stays as it is)
        $e.Cancel = $true; $script:CaseClosing = $true; $tabs.SelectedTab = $pageCase; $tabs.Enabled = $false
        $script:CaseView.Status.Text = '상태: 닫는 중: EMR 원래대로 되돌리는 중'
        [void]$form.BeginInvoke([Action]{ [void](Stop-CaseAuto); $script:CaseCloseDone = $true; $form.Close() })
    }
})
$form.Add_FormClosed({ if ($script:CaseView) { $script:CaseView.Timer.Stop() } })
$form.Add_FormClosed({ $script:Last = $null; Clear-Timetable; Clear-Temp })
[void]$form.ShowDialog()


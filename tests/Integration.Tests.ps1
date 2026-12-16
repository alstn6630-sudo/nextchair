# Integration: tree parsing, file -> slots -> text, and headless UI construction (form is never shown).
$root = Split-Path $PSScriptRoot -Parent
$ErrorActionPreference = 'Stop'
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\ExcelParser.ps1')
. (Join-Path $root 'io\EmrAutomation.ps1'); . (Join-Path $root 'ui\Format.ps1')
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
# tree parser (sample copied from a real driver reading, names only)
$md = @'
- Window "x"
    - [0] Button "조 회" [id=btnSearch actions=[invoke]]
    - [1] Button "엑 셀" [id=btnExcel actions=[invoke]]
    - [2] Edit [id=txtA actions=[set_value]]
'@
$els = @(ConvertFrom-CuaTree $md)
T 'tree count' $els.Count 3
T 'find search' (Find-CuaElement $els '조회' 'Button').Index 0
T 'find excel' (Find-CuaElement $els '엑셀' 'Button').Id 'btnExcel'
# file -> text
$cfg = Import-SlotConfig $root; $map = Import-ColumnMap $root
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('slotint_' + [guid]::NewGuid().ToString('N') + '.csv')
[IO.File]::WriteAllText($tmp, "예약일,예약시간,성명`n2027-01-04,09:00~12:30,DUMMY`n2027-01-04,13:30~15:30,DUMMY`n2027-01-05,10:00~11:00,DUMMY", (New-Object Text.UTF8Encoding($true)))
try {
    $res = Read-ScheduleFile $tmp $map
    $slots = @(Find-Slots ([datetime]'2027-01-04') 7 ([timespan]::FromMinutes(60)) $res.Blocks $cfg)
    $txt = Format-SlotResult $slots 60
    T 'mon line' ([bool]($txt -match '2027-01-04 \(월\)\s+15:30, 16:30')) $true
    T 'tue line' ([bool]($txt -match '2027-01-05 \(화\)\s+09:00, 11:00, 13:30')) $true
    T 'weekend' ([bool]($txt -match '2027-01-09 \(토\)\s+- 주말')) $true
} finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
# screens 1 and 2 on their own (ui\SlotFlow.ps1 on a bare tab page)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
. (Join-Path $root 'core\SlotPlan.ps1'); . (Join-Path $root 'ui\SlotFlow.ps1')
function Get-OwnVisible($c) { [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance').Invoke($c, @(2)) }
$tp = New-Object System.Windows.Forms.TabPage; $tp.Size = New-Object System.Drawing.Size(1100, 650)
$ui = New-SlotFlowPages $tp $cfg $root
Show-SlotPage 'pick'; T 'flow-pick-visible' @((Get-OwnVisible $ui.Pick), (Get-OwnVisible $ui.Cond), (Get-OwnVisible $ui.Result)) @($true, $false, $false)
Show-SlotPage 'cond'; T 'flow-cond-visible' @((Get-OwnVisible $ui.Pick), (Get-OwnVisible $ui.Cond)) @($false, $true)
T 'flow-when-btns' (($ui.WhenBtns | ForEach-Object { $_.Text }) -join ',') '1주,2주,3주,1개월,2개월,3개월,6개월'
T 'flow-default-when' @($script:SlotWhen, $script:SlotStart.ToString('yyyy-MM-dd')) @('1개월', (Get-SlotTargetStart (Get-Date).Date '1개월' $cfg).ToString('yyyy-MM-dd'))
T 'flow-range-label' $ui.LblRange.Text (Format-SlotReadRange $script:SlotStart $cfg)
$ui.CmbTreat.SelectedItem = 'Prep & Impression'; T 'flow-treat-min' $ui.NumMin.Value 90
$ui.NumMin.Value = 45; $ui.CmbTreat.SelectedItem = '직접 입력'; T 'flow-custom-keeps' $ui.NumMin.Value 45
$ui.CmbTreat.SelectedItem = 'Prep & Impression'; $ui.NumMin.Value = 100; Show-SlotPage 'cond'
T 'flow-reload-keeps' @($ui.CmbTreat.SelectedItem, $ui.NumMin.Value) @('Prep & Impression', 100)   # coming back to screen 2 keeps the edited minutes
$s0 = $script:SlotStart; Step-SlotDay 1; T 'flow-step' $script:SlotStart (Step-SlotStart $s0 1 $cfg); Step-SlotDay -1
T 'flow-step-label' $ui.LblRange.Text (Format-SlotReadRange $script:SlotStart $cfg)
Set-SlotWhen '1개월'; Step-SlotDay 1; T 'when-cleared-after-step' @($ui.WhenBtns | ForEach-Object { $_.BackColor.G -eq $ui.Green.G -and $_.BackColor.R -eq $ui.Green.R }) @($false, $false, $false, $false, $false, $false, $false)   # Task 8: a manual step leaves no 'when' button marked
Set-SlotWhen '3개월'; T 'flow-when-3m' @($script:SlotStart.ToString('yyyy-MM-dd'), $ui.WhenBtns[5].BackColor.G, $ui.WhenBtns[3].BackColor.G) @((Get-SlotTargetStart (Get-Date).Date '3개월' $cfg).ToString('yyyy-MM-dd'), 128, 255); Set-SlotWhen '1개월'
T 'flow-half' (($ui.CmbHalf.Items) -join ',') '종일,오전만,오후만'
T 'flow-treat-last' $ui.CmbTreat.Items[$ui.CmbTreat.Items.Count - 1] '직접 입력'
T 'flow-owner-no-me' @((@($ui.DoctorList.Items) -contains $cfg.DoctorName), @(@($ui.DoctorList.Items) | Where-Object { "$_" -match '\(나\)' }).Count) @($true, 0)   # user 2026-12-08: no '(나)'
$tp.Dispose()
# headless UI construction
$src = Get-Content (Join-Path $root 'ui\App.ps1') -Raw -Encoding UTF8
$src = $src.Replace('[void]$form.ShowDialog()', '')
$src = $src.Replace('$root = Split-Path $PSScriptRoot -Parent', "`$root = '$root'")
Invoke-Expression $src
T 'ui controls' ($script:SlotUi.Result.Controls.Count -ge 7) $true
T 'ui-tabs' @($tabs.TabPages.Count, $tabs.TabPages[0].Text, $tabs.TabPages[1].Text) @(2, '빈 시간 조회', '케이스 집계')
T 'ui-size-kept' @($form.Width, $form.Height) @(1180, 780)
T 'ui-start-pick' @((Get-OwnVisible $script:SlotUi.Pick), (Get-OwnVisible $script:SlotUi.Result)) @($true, $false)
T 'ui-tabs-kept' @($tabs.TabPages.Count, $tabs.TabPages[1].Text) @(2, '케이스 집계')
T 'ui-no-dtp' ($null -eq (Get-Variable dtp -ErrorAction SilentlyContinue)) $true
T 'ui-set-on-top' @(($btnSet.Parent -eq $pageSlot), ($pageSlot.Controls.GetChildIndex($btnSet) -lt $pageSlot.Controls.GetChildIndex($script:SlotUi.Pick))) @($true, $true)
$runSrc0 = [regex]::Match((Get-Content (Join-Path $root 'ui\App.ps1') -Raw -Encoding UTF8), 'function Start-EmrRun[\s\S]*?\n\}').Value
T 'run-uses-picked' ([bool]($runSrc0 -match 'New-SlotRunCfg \$cfg \$script:PickedDoctor')) $true
T 'run-locks-back' @(([regex]::Matches($runSrc0, '\$btnBackCond\.Enabled = \$false').Count -ge 1), ([regex]::Matches($runSrc0, '\$btnBackPick\.Enabled = \$true').Count -ge 1)) @($true, $true)
T 'ui-case-toggle' ($null -ne $script:CaseView.Toggle) $true
T 'ui size' @($form.Width, $form.Height, $form.MinimumSize.Width, $form.MinimumSize.Height) @(1180, 780, 1000, 680)
T 'ui no calendar' ($null -eq (Get-Command Update-Calendar -ErrorAction SilentlyContinue)) $true
T 'ui host anchor' ($tt.Host.Anchor.ToString()) 'Top, Bottom, Left, Right'
T 'ui-settings-menu' ((@($mnuSet.Items | Where-Object { $_ -isnot [System.Windows.Forms.ToolStripSeparator] } | ForEach-Object { $_.Text })) -join ',') '엑셀 파일 조회,결과 복사,다음 5일 보기,EMR 로그인 정보,내 이름(PC 주인) 설정,진료 목록 열기,진단 정보 저장,업데이트 확인'
function Get-OwnVisible($c) { [System.Windows.Forms.Control].GetMethod('GetState', [Reflection.BindingFlags]'NonPublic,Instance').Invoke($c, @(2)) }
$btnBackCond.Enabled = $false; $sw1 = @((Get-OwnVisible $btnCancel), (Get-OwnVisible $btnBackCond), (Get-OwnVisible $btnBackPick)); $btnBackCond.Enabled = $true; $sw2 = @((Get-OwnVisible $btnCancel), (Get-OwnVisible $btnBackCond), (Get-OwnVisible $btnBackPick))
T 'ui-back-cancel-swap' @($sw1 + $sw2) @($true, $false, $false, $false, $true, $true)
T 'ui-progress-line' ($pb -is [TtProgressLine]) $true
T 'ui-full-width' @(($tt.Host.Width -ge $script:SlotUi.Result.ClientSize.Width - 30 - $script:AvUi.Panel.Width - 8), ($tt.Detail.Top -ge $tt.Host.Bottom), ($tt.Detail.Width -ge $script:SlotUi.Result.ClientSize.Width - 30), ($tt.Detail.Bottom -le $script:SlotUi.Result.ClientSize.Height), ($status.Top -ge $script:SlotUi.Result.Bottom)) @($true, $true, $true, $true, $true)
Set-Status "a`r`nb"; T 'ui-status-oneline' $status.Text 'a  b'
$script:SlotStart = [datetime]'2027-01-04'
$bz = @((New-Busy ([datetime]'2027-01-04 09:00') ([datetime]'2027-01-04 09:30') 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan '긴치료계획' -Memo '메모'), (New-Busy ([datetime]'2027-01-05 13:30') ([datetime]'2027-01-05 18:00') 'session' -Label '오후 신환'))
Show-Blocks $bz 0 0 $false $null $null $true 0 @{ '2027-01-05' = '오후 신환 제외' } 0
T 'ui appt drawn' @($script:TtItems | Where-Object Kind -eq 'appt').Count 1
if ($script:TtS -eq 1) { T 'ui-fits-day' ([math]::Ceiling($script:TtLayout.CanvasH) -le $tt.Host.Height) $true }
T 'ui copy text has appt' @([bool]($out.Text -match '예약: 09:00 ZZ테스트\(99887766\) 긴치료계획'), [bool]($out.Text -notmatch '메모')) @($true, $true)   # D5-ㄷ (2026-12-16): the copy text now carries name and number; the old 'copy text clean' check was reversed
$script:PickedDoctor = '가상B'; $script:SlotUi.NumMin.Value = 60
Show-Blocks $bz 0 0 $false $null $null $true 0 @{} 0 -RangeStart ([datetime]'2027-01-04')
T 'ui-copy-doctor' ([bool]($out.Text -match '^의사: 가상B')) $true
T 'ui-summary' ([bool]($lblSummary.Text -match '^가상B 선생님 · ')) $true
T 'ui-last-doctor' $script:Last.Doctor '가상B'
T 'ui-no-reread-same' (Test-SlotNeedsRead $script:Last '가상B' ([datetime]'2027-01-04') (Get-Date) $cfg) $false
T 'ui-reread-other' (Test-SlotNeedsRead $script:Last '가상C' ([datetime]'2027-01-04') (Get-Date) $cfg) $true
T 'ui week' @($lblWeek.Text, $btnWkPrev.Enabled, $btnWkNext.Enabled) @('2027년 1월 4일 ~ 8일', $false, $false)
# 가능한 시간 목록 (Task 4): right of the timetable, same gaps as the timetable, click both ways
$av = $script:AvUi
T 'avail-ui-layout' @(($av.Panel.Left -ge $tt.Host.Right), ($av.Panel.Right -le $script:SlotUi.Result.ClientSize.Width), ($av.Panel.Width -ge 170 -and $av.Panel.Width -le 215)) @($true, $true, $true)
$freeIt = @($script:TtItems | Where-Object { $_.Kind -eq 'free' })
T 'avail-ui-count' @($av.List.Items.Count, @($script:AvItems).Count) @(@($script:AvItems).Count, @($script:AvItems).Count)
T 'avail-ui-nonempty' ($av.List.Items.Count -gt 0 -and -not (Get-OwnVisible $av.Empty)) $true
T 'avail-ui-first-text' ([string]$av.List.Items[0]) (Format-AvailItem $script:AvItems[0])
$av.List.SelectedIndex = 0
$selIt = @($script:TtItems | Where-Object { $_.Key -eq $script:TtSelKey })[0]
T 'avail-ui-list-selects-block' @($selIt.Kind, ($selIt.Ref.Free.Start -eq $script:AvItems[0].Start)) @('free', $true)
T 'avail-ui-detail-starts' $tt.Body.Text (Format-AvailStarts $script:AvItems[0] 60)
if ($av.List.Items.Count -ge 2) {
    $fake = [pscustomobject]@{ Kind = 'free'; Ref = [pscustomobject]@{ Free = [pscustomobject]@{ Start = $script:AvItems[1].Start } } }
    & $script:OnTimetableFreeSelected $fake
    T 'avail-ui-block-selects-row' $av.List.SelectedIndex 1
}
Clear-AvailList; T 'avail-ui-clear' @($av.List.Items.Count, (Get-OwnVisible $av.Empty), $av.Empty.Text) @(0, $true, '이 기간에 가능한 시간이 없습니다')
Update-ResultView
$cmbHalf.SelectedIndex = 1; T 'ui half shade' (@($script:TtItems | Where-Object Kind -eq 'shade').Count -gt 0) $true; $cmbHalf.SelectedIndex = 0
$leak = Get-ChildItem $root -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notmatch '\\tests\\' -and $_.FullName -ine (Join-Path $root 'io\CaseStore.ps1') } | Select-String -Pattern 'Add-Content|Set-Content|Out-File|WriteAll|Clipboard|Write-Log|Enqueue' | Where-Object { $_.Line -cmatch '\$\w+\.(Name|PtNo|Plan|Memo)\b' }
T 'no patient fields in writes' @($leak).Count 0
# io\CaseStore.ps1 is the one file allowed to write patient fields (user decision 2026-12-07): pin where it writes
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'io\CaseStore.ps1'), [ref]$null, [ref]$null)
$ownerOf = { param($n) $p = $n.Parent; while ($p -and $p -isnot [Management.Automation.Language.FunctionDefinitionAst]) { $p = $p.Parent }; if ($p) { $p.Name } else { '(top)' } }
$writers = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -or $n -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true) | Where-Object { $_.Extent.Text -match 'WriteAll|AppendAll|Add-Content|Set-Content|Out-File|::Replace|FileStream|\.Write\(' })
$owners = @($writers | ForEach-Object { & $ownerOf $_ } | Sort-Object -Unique)
T 'casestore-writers' (@($owners | Where-Object { $_ -notin 'Add-CaseDay', 'Add-CaseDayStatus', 'Compress-CaseStore', 'Write-CaseLines', 'Open-CaseAppendStream', 'Read-CaseLines' })).Count 0
T 'casestore-clean' ([bool]((Get-Content (Join-Path $root 'io\CaseStore.ps1') -Raw -Encoding UTF8) -match 'Write-Log|Clipboard')) $false   # Memo is stored like the other patient fields (D5-ㄴ, 2026-12-16); still no log or clipboard
$paths = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Join-Path' }, $true) | ForEach-Object { & $ownerOf $_ } | Sort-Object -Unique)
T 'casestore-path-only' ($paths -join ',') 'Get-CaseStorePath'
T 'closed clears last' ([bool]((Get-Content (Join-Path $root 'ui\App.ps1') -Raw -Encoding UTF8) -match 'Add_FormClosed\(\{[^}]*\$script:Last = \$null')) $true
$script:SlotStart = [datetime]'2027-02-01'
Show-Blocks $bz 0 0 $false $null $null $true 0 @{} 0 -RangeStart ([datetime]'2027-01-04')
T 'run range not from picker' $script:Last.Start ([datetime]'2027-01-04')
$appSrc = Get-Content (Join-Path $root 'ui\App.ps1') -Raw -Encoding UTF8
T 'ui-run-takes-lock' ([bool]($appSrc -match 'Enter-EmrLock') -and [bool]($appSrc -match 'Exit-EmrLock')) $true
$runSrc = [regex]::Match($appSrc, 'function Start-EmrRun[\s\S]*?\n\}').Value
T 'ui-inputs-off-before-lock-wait' (($runSrc.IndexOf('$btnBackCond.Enabled = $false') -ge 0) -and ($runSrc.IndexOf('$btnBackCond.Enabled = $false') -lt $runSrc.IndexOf('Enter-EmrLock'))) $true
T 'ui-lock-wait-inside-try' (($runSrc.IndexOf('try {') -ge 0) -and ($runSrc.IndexOf('try {') -lt $runSrc.IndexOf('Enter-EmrLock'))) $true
T 'ui-run-disables-case-buttons' ([bool]($runSrc -match 'Set-CaseButtonsEnabled \$false') -and [bool]($runSrc -match 'Set-CaseButtonsEnabled \$true')) $true
T 'ui-close-blocks-second-close' ([bool]($appSrc -match '\$script:CaseCloseDone')) $true
T 'ui-run-yields' ([bool]($appSrc -match '\.Yield = \$true')) $true
T 'ui-doc-change-stops-worker' ([bool]($appSrc -match 'Show-DoctorNameDialog[\s\S]{0,600}Stop-CaseAuto')) $true
T 'ui-close-stops-worker' ([bool]($appSrc -match 'Add_FormClosing[\s\S]{0,800}Stop-CaseAuto')) $true
$diag = [regex]::Match($appSrc, 'function Save-Diagnostics[\s\S]*?\$btnDiag\.Add_Click').Value
T 'diag-no-data' @(($diag.Length -gt 0), ([bool]($diag -match "data\\|cases\.tsv|case_days"))) @($true, $false)
T 'diag-says-no-case-data' ([bool]($appSrc -match '케이스 데이터\(data 폴더\) 없음')) $true
T 'inputs locked while reading' ([bool]($appSrc -match '\$btnBackPick\.Enabled = \$false') -and [bool]($appSrc -match '\$btnDoc\.Enabled = \$false') -and [bool]($appSrc -match '\$btnLogin\.Enabled = \$false')) $true
T 'safe form name' @((ConvertTo-SafeFormName '[PtChartForm] ZZ테스트 99887766'), (ConvertTo-SafeFormName '일일 의사별 예약 리스트'), (ConvertTo-SafeFormName 'ZZ테스트 차트')) @('[PtChartForm]', '일일 의사별 예약 리스트', '(other)')
$ioSrc = (Get-Content (Join-Path $root 'io\FastEmr.ps1') -Raw -Encoding UTF8) + (Get-Content (Join-Path $root 'io\Flow.ps1') -Raw -Encoding UTF8)
T 'no popup text in errors' ([bool]($ioSrc -match 'New-EmrError [^\r\n]*\$(txt|msg)\b')) $false
. (Join-Path $root 'io\Credential.ps1')
$tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('slotcred_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force (Join-Path $tmpRoot 'config') | Out-Null
try {
    $before = Test-EmrLoginRefused $tmpRoot; Set-EmrLoginRefused $tmpRoot; $mid = Test-EmrLoginRefused $tmpRoot
    Save-EmrCredential $tmpRoot (ConvertTo-SecureString 'x' -AsPlainText -Force); $after = Test-EmrLoginRefused $tmpRoot
    T 'login refused remembered until resaved' @($before, $mid, $after) @($false, $true, $false)
} finally { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
# first-run setup (name, dept, password once). Temp root with copies of the settings; 'x' is a test password only.
. (Join-Path $root 'ui\FirstRun.ps1')
$fr = Join-Path ([IO.Path]::GetTempPath()) ('slotfirst_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force (Join-Path $fr 'config') | Out-Null
try {
    Copy-Item (Join-Path $root 'config\settings.json'), (Join-Path $root 'config\holidays.json') (Join-Path $fr 'config')
    function New-FrCfg($name, $done) { [pscustomobject]@{ DoctorName = $name; SetupDone = $done; Emr = [pscustomobject]@{ loginDept = '보철과' } } }
    T 'fr-need-noname'   (Test-FirstRunNeeded (New-FrCfg '' $true) $fr) $true
    T 'fr-need-notdone'  (Test-FirstRunNeeded (New-FrCfg '시험의사' $false) $fr) $true
    T 'fr-done'          (Test-FirstRunNeeded (New-FrCfg '시험의사' $true) $fr) $false
    Save-EmrCredential $fr (ConvertTo-SecureString 'x' -AsPlainText -Force)
    T 'fr-legacy-done'   (Test-FirstRunNeeded (New-FrCfg '시험의사' $false) $fr) $false   # existing PC: name + saved password = done
    Remove-EmrCredential $fr
    $c1 = Import-SlotConfig $fr
    T 'fr-cfg-setupdone' ($c1.SetupDone -is [bool]) $true
    T 'fr-prefill' (New-FirstRunForm $fr $c1 @('가상의사  [REAL] 가상 치과병원 - [외래예약리스트]', '가상의사  [REAL] 가상 치과병원 - [EMR Main]')).TxtName.Text '가상의사'
    T 'fr-prefill-two' (New-FirstRunForm $fr $c1 @('가상의사  [REAL] 가상 치과병원 - [외래예약리스트]', '가상C  [REAL] 가상 치과병원 - [EMR Main]')).TxtName.Text ''
    T 'fr-prefill-none' (New-FirstRunForm $fr $c1 @()).TxtName.Text ''
    $u = New-FirstRunForm $fr $c1 @()
    T 'fr-form' @($u.TxtPw.UseSystemPasswordChar, $u.TxtDept.Text, $u.Form.Text) @($true, '보철과', '넥스트체어 처음 설정')
    $u.TxtName.Text = '  '; T 'fr-empty-name' (Invoke-FirstRunSave $u $fr $c1).Problem '내 이름을 입력하세요.'
    $u.TxtName.Text = ' 시험의사 '; $u.TxtPw.Text = ''
    $r1 = Invoke-FirstRunSave $u $fr $c1
    $sj = Get-Content "$fr\config\settings.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    T 'fr-skip-pw' @($r1.Ok, $r1.PasswordSaved, (Test-Path "$fr\config\credential.dat"), $sj.emr.doctorName, $sj.emr.loginDept, $sj.setupDone, $sj.workdaysToShow, $c1.DoctorName) @($true, $false, $false, '시험의사', '보철과', $true, 5, '시험의사')
    T 'fr-keeps-casetally' @($sj.caseTally.startDate, $sj.emr.processName, @($sj.work).Count) @((Get-Content (Join-Path $root 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).caseTally.startDate, 'FKHIS.Main', 2)
    $b = [IO.File]::ReadAllBytes("$fr\config\settings.json"); T 'fr-bom' @($b[0], $b[1], $b[2]) @(239, 187, 191)
    $u2 = New-FirstRunForm $fr $c1 @(); $u2.TxtName.Text = '시험의사'; $u2.TxtPw.Text = 'x'
    $r2 = Invoke-FirstRunSave $u2 $fr $c1
    T 'fr-save-pw' @($r2.PasswordSaved, ($null -ne (Get-EmrCredential $fr)), $u2.TxtPw.Text) @($true, $true, '')
    T 'fr-pw-not-in-settings' ([bool]((Get-Content "$fr\config\settings.json" -Raw -Encoding UTF8) -match '"x"')) $false
    T 'fr-reload' @((Import-SlotConfig $fr).SetupDone, (Import-SlotConfig $fr).DoctorName) @($true, '시험의사')
} finally { Remove-Item $fr -Recurse -Force -ErrorAction SilentlyContinue }
$frSrc = Get-Content (Join-Path $root 'ui\FirstRun.ps1') -Raw -Encoding UTF8
T 'fr-no-leak' ([bool]($frSrc -match 'Clipboard|Write-Log|Write-Host|Add-Content|Set-Content|Out-File|WriteAll|ConvertFrom-SecureString')) $false
T 'fr-pw-only-to-dpapi' @($frSrc -split "`n" | Where-Object { $_ -match 'TxtPw\.Text' -and $_ -match 'Save-OwnerSetup|ConvertTo-Json|Set-Status|MessageBox|\$Cfg\.' }).Count 0
T 'fr-uses-save-cred' ([bool]($frSrc -match 'Save-EmrCredential \$Root \$')) $true
$appSrc2 = Get-Content (Join-Path $root 'ui\App.ps1') -Raw -Encoding UTF8
T 'fr-wired' @(([bool]($appSrc2 -match 'Test-FirstRunNeeded \$cfg \$root')), ([bool]($appSrc2 -match 'Show-FirstRunDialog \$root \$cfg')), ([bool]([regex]::Match($appSrc2, 'function Start-EmrRun[\s\S]*?\n\}').Value -match 'Show-DoctorNameDialog'))) @($true, $true, $false)
T 'fr-mismatch-warns' ([bool]([regex]::Match($appSrc2, 'function Start-EmrRun[\s\S]*?\n\}').Value -match 'Get-EmrUserMismatch \$cfg\.DoctorName \(Get-EmrWindowTitles \$cfg\)')) $true
$pk = Get-Content (Join-Path $root 'tools\Package.ps1') -Raw -Encoding UTF8
T 'pkg-user-files-excluded' ([bool]($pk -match "'settings\.json', 'doctors\.json', 'columns\.json', 'update\.json'")) $true   # Task 12: the zips carry only *.default.json; the program copies them on first start
T 'pkg-default-setup-not-done' ((Get-Content (Join-Path $root 'config\settings.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json).setupDone) $false   # each new PC gets the first-run setup
$form.Dispose()
if ($script:fail -eq 0) { Write-Host "ALL $($script:n) INTEGRATION CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

# Case tally tab tests (-STA): controls are built on a TabPage that is never shown. Fake patients only; no EMR.
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
foreach ($f in 'core\Core.ps1', 'core\SlotPlan.ps1', 'io\Config.ps1', 'ui\ResidentDialog.ps1', 'io\EmrAutomation.ps1', 'core\CaseCore.ps1', 'io\CaseStore.ps1', 'io\EmrLock.ps1', 'io\CaseWorker.ps1', 'io\OcrCheck.ps1', 'ui\CaseTallyView.ps1') { . (Join-Path $root $f) }
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }

$tmpRoot = Join-Path $env:TEMP ('caseview_' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path (Join-Path $tmpRoot 'config') -Force)
Copy-Item (Join-Path $root 'config\settings.json') (Join-Path $tmpRoot 'config\settings.json')
Copy-Item (Join-Path $root 'config\holidays.json') (Join-Path $tmpRoot 'config\holidays.json')
# the real resident list, chosen resident and owner year are the user's: the tests start from none of them
$tsj = Get-Content (Join-Path $tmpRoot 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($k in 'residents', 'selected', 'ownerYear') { [void]$tsj.caseTally.PSObject.Properties.Remove($k) }
$tsj.caseTally.startDate = '2025-03-01'
[IO.File]::WriteAllText((Join-Path $tmpRoot 'config\settings.json'), ($tsj | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $true))
$cfg = Import-SlotConfig $tmpRoot; $cfg.DoctorName = 'ZZ의사'
function New-FakeBlock([datetime]$Day, [string]$Plan, [string]$PtNo, [string]$Name) { New-Busy ($Day.AddHours(9)) ($Day.AddHours(9.5)) 'appt' -Name $Name -PtNo $PtNo -Plan $Plan -Memo 'ZZ비밀메모' }
$at = Get-Date
[void](Add-CaseDay $tmpRoot 'ZZ의사' ([datetime]'2025-03-04') @(New-FakeBlock ([datetime]'2025-03-04') 'cr set' '99887766' 'ZZ테스트') $false $at)
[void](Add-CaseDay $tmpRoot 'ZZ의사' ([datetime]'2025-03-05') @(New-FakeBlock ([datetime]'2025-03-05') 'cr set' '99887755' 'ZZ둘째') $false $at)
[void](Add-CaseDay $tmpRoot 'ZZ의사' ([datetime]'2025-03-06') @((New-FakeBlock ([datetime]'2025-03-06') 'cr set' '99887766' 'ZZ테스트'), (New-FakeBlock ([datetime]'2025-03-06') 'post' '99887755' 'ZZ둘째')) $false $at)
[void](Add-CaseDay $tmpRoot 'ZZ의사' (Get-Date).Date @(New-FakeBlock (Get-Date).Date 'cr prep' '99887766' 'ZZ테스트') $true $at)
Add-CaseDayStatus $tmpRoot 'ZZ의사' @([datetime]'2025-03-07') 'failed'; Add-CaseDayStatus $tmpRoot 'ZZ의사' @([datetime]'2025-03-07') 'failed'

$page = New-Object Windows.Forms.TabPage; $page.Size = New-Object System.Drawing.Size(1150, 700)
New-CaseTallyView $page $cfg $tmpRoot
T 'view-groups' $script:CaseView.Tree.Nodes.Count 3
T 'view-group-text' $script:CaseView.Tree.Nodes[0].Text '[단일프렙] cr set    3건 · 환자 2명'
T 'view-line' $script:CaseView.Tree.Nodes[0].Nodes[0].Text 'cr set  2025-03-04  99887766  ZZ테스트  메모: ZZ비밀메모'   # Task 6: the row shows its memo
T 'view-prov' ([bool]($script:CaseView.Tree.Nodes | ForEach-Object { $_.Nodes } | Where-Object { $_.Text -like '* (임시)' })) $true
$script:CaseView.Search.Text = 'POST'
T 'view-search-debounced' @($script:CaseView.Tree.Nodes.Count, $script:CaseView.SearchTimer.Enabled) @(3, $true)   # not rebuilt per key; the pause timer runs
$sw = [Diagnostics.Stopwatch]::StartNew(); while ($script:CaseView.SearchTimer.Enabled -and $sw.ElapsedMilliseconds -lt 3000) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
T 'view-search' @($script:CaseView.Tree.Nodes.Count, $script:CaseView.SearchTimer.Enabled) @(1, $false)
# memo (Task 6): [찾기] also looks in the memo; rows show it
$script:CaseView.Search.Text = 'ZZ비밀'; $sw.Restart(); while ($script:CaseView.SearchTimer.Enabled -and $sw.ElapsedMilliseconds -lt 3000) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
T 'view-search-memo' $script:CaseView.Tree.Nodes.Count 3
T 'view-row-shows-memo' ([bool]($script:CaseView.Tree.Nodes[0].Nodes[0].Text -match '메모: ZZ비밀메모')) $true
$script:CaseView.Search.Text = ''; $sw.Restart(); while ($script:CaseView.SearchTimer.Enabled -and $sw.ElapsedMilliseconds -lt 3000) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
T 'view-search-cleared' $script:CaseView.Tree.Nodes.Count 3
T 'view-cat-summary' @(($script:CaseView.CatSummary.Text -match '^단일프렙 \d+건·\d+명 \| 브릿지 '), ($script:CaseView.CatSummary.Text -like '*포스트 1건·1명*'), ($script:CaseView.CatSummary.Text -like '*미분류 *')) @($true, $true, $true)
$script:CaseView.Tree.Nodes[0].Expand()
$script:CaseView.CatFilter.SelectedItem = '포스트'; T 'view-cat-filter' @($script:CaseView.Tree.Nodes.Count, ($script:CaseView.Tree.Nodes[0].Text -like '`[포스트`] *')) @(1, $true)
$script:CaseView.CatFilter.SelectedIndex = 0; T 'view-cat-all' @($script:CaseView.Tree.Nodes.Count, $script:CaseView.Tree.Nodes[0].IsExpanded) @(3, $true)
$script:CaseView.Tree.Nodes[0].Collapse()
T 'view-progress' ($script:CaseView.Progress.Text -like '수련 시작일 2025-03-01   읽은 날 3 / *일 (2025-03-06까지)') $true
T 'view-estimate' ($script:CaseView.Estimate.Text -match '^남은 \d+일 · 예상 약 \d+시간 \d+분 \(프로그램을 켜 두면 계속 읽음\)$') $true
T 'view-failed' @($script:CaseView.Failed.Text, $script:CaseView.RetryDay.Enabled) @('읽지 못한 날 1일: 2025-03-07', $true)
T 'view-totals' $script:CaseView.Totals.Text '총 5건 · 치료계획 3가지 · 판독 불가 0건'
$script:CaseView.Tree.Nodes[0].Expand()
$script:CaseView.Sync.Events.Enqueue(@{ Type = 'status'; Text = '2025-12-31 읽는 중' }); Invoke-CaseViewTick; T 'view-status' $script:CaseView.Status.Text '상태: 2025-12-31 읽는 중'
$script:CaseView.Sync.Events.Enqueue(@{ Type = 'day'; Date = [datetime]'2025-03-04'; Rows = @(); Provisional = $false; Unread = 0 }); Invoke-CaseViewTick
T 'view-day-replaces' $script:CaseView.Tree.Nodes[0].Text '[단일프렙] cr set    2건 · 환자 2명'
T 'view-expanded-kept' $script:CaseView.Tree.Nodes[0].IsExpanded $true
$script:logged = @(); $script:CaseView.Log = { param($t) $script:logged += $t }
$script:CaseView.Sync.Events.Enqueue(@{ Type = 'log'; Text = 'case day 03-04 rows=0 unread=0 t=1s' }); Invoke-CaseViewTick; T 'view-log-forwarded' $script:logged.Count 1
$script:CaseView.Sync.Events.Enqueue(@{ Type = 'ended'; Reason = 'store' }); Invoke-CaseViewTick
T 'view-ended' @($script:CaseView.Toggle.Text, ($script:CaseView.Status.Text -like '*저장하지 못해*'), ($null -eq $script:CaseView.Worker)) @('자동 읽기 켜기', $true, $true)
# 'ended' seen while the worker's runspace is still finishing, or while Stop-CaseAuto is pumping: kept for later (M2 #4)
$fakeW = [pscustomobject]@{ Handle = [pscustomobject]@{ IsCompleted = $false }; PowerShell = $null; Runspace = $null }
$script:CaseView.Worker = $fakeW; $script:CaseView.Toggle.Text = '자동 읽기 끄기'
$script:CaseView.Sync.Events.Enqueue(@{ Type = 'ended'; Reason = 'crash' }); Invoke-CaseViewTick
T 'view-ended-waits-for-runspace' @(($script:CaseView.Worker -eq $fakeW), $script:CaseView.Toggle.Text) @($true, '자동 읽기 끄기')
$fakeW.Handle.IsCompleted = $true; $script:CaseView.Busy = $true; Invoke-CaseViewTick
T 'view-ended-waits-while-busy' ($script:CaseView.Worker -eq $fakeW) $true
$script:CaseView.Busy = $false; Invoke-CaseViewTick
T 'view-ended-later' @(($null -eq $script:CaseView.Worker), $script:CaseView.Toggle.Text, ($script:CaseView.Status.Text -like '*오류*')) @($true, '자동 읽기 켜기', $true)
Invoke-CaseRangeReset ([datetime]'2025-03-04') ([datetime]'2025-03-05'); T 'view-reset' (Import-CaseStore $tmpRoot 'ZZ의사').Days['2025-03-04'].Status 'reset'
T 'view-reset-rows-stay' $script:CaseView.Tree.Nodes[0].Text '[단일프렙] cr set    3건 · 환자 2명'
T 'view-reset-asks-reload' $script:CaseView.Sync.Reload $true
$script:CaseView.Worker = [pscustomobject]@{ Handle = [pscustomobject]@{ IsCompleted = $false } }; $script:EmrLockHeld['Local\nextchair-emr'] = 1
T 'view-stop-refused-while-ui-holds-lock' @((Stop-CaseAuto), ($null -ne $script:CaseView.Worker)) @($false, $true)
$script:EmrLockHeld['Local\nextchair-emr'] = $null; $script:CaseView.Worker = $null
Invoke-CaseRetryFailed; T 'view-retry-failed' @((Import-CaseStore $tmpRoot 'ZZ의사').Days['2025-03-07'].Status, $script:CaseView.RetryDay.Enabled) @('reset', $false)
T 'view-no-clipboard' ([bool]((Get-Content (Join-Path $root 'ui\CaseTallyView.ps1') -Raw -Encoding UTF8) -match 'Clipboard')) $false
T 'view-toggle-text' $script:CaseView.Toggle.Text '자동 읽기 켜기'
Save-CaseAutoStart $tmpRoot $true; $a1 = (Get-Content (Join-Path $tmpRoot 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).caseTally.autoStart
Save-CaseAutoStart $tmpRoot $false; $a2 = (Get-Content (Join-Path $tmpRoot 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).caseTally.autoStart
$bom = [IO.File]::ReadAllBytes((Join-Path $tmpRoot 'config\settings.json'))[0..2] -join ','
T 'view-autostart-save' @($a1, $a2, $bom) @($true, $false, '239,187,191')
$cfgNoDoc = $cfg.PSObject.Copy(); $cfgNoDoc.DoctorName = ''; $script:CaseView.Cfg = $cfgNoDoc
T 'view-start-needs-doctor' @((Start-CaseAuto), $script:CaseView.Status.Text, ($null -eq $script:CaseView.Worker)) @($false, '상태: 의사 이름을 먼저 설정하세요', $true)
$script:CaseView.Cfg = $cfg
T 'view-stop-when-off' (Stop-CaseAuto) $true
# residents: each one's start date comes from the year (user 2026-12-08: 1년차 2026-03-02, 2년차 2025-03-01, 3년차 2024-03-01)
$cv = $script:CaseView
T 'res-year-starts' @(1..3 | ForEach-Object { (Get-CaseYearStart $cfg $_).ToString('yyyy-MM-dd') }) @('2026-03-02', '2025-03-01', '2024-03-01')
T 'res-owner-first' @(Get-CaseResidents $cfg | ForEach-Object { "$($_.Name)/$($_.Year)/$($_.Owner)" }) @('ZZ의사/2/True')
T 'res-combo' @($cv.Resident.Items.Count, $cv.Resident.SelectedIndex, [string]$cv.Resident.Items[0]) @(1, 0, 'ZZ의사 · 2년차 · 2025-03-01부터')
[void](Add-CaseDay $tmpRoot 'ZZ일년' ([datetime]'2025-03-04') @(New-FakeBlock ([datetime]'2025-03-04') 'post' '99887755' 'ZZ둘째') $false $at)   # before 1년차 started: not shown
[void](Add-CaseDay $tmpRoot 'ZZ일년' ([datetime]'2026-03-03') @(New-FakeBlock ([datetime]'2026-03-03') 'cr prep' '99887766' 'ZZ테스트') $false $at)
T 'res-add' (Set-CaseResident 'ZZ일년' 1) $true
$saved = (Get-Content (Join-Path $tmpRoot 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).caseTally
T 'res-add-saved' @((@((Import-ResidentList $tmpRoot).Doctors | ForEach-Object { "$($_.Name)/$($_.Year)" }) -join ';'), $cv.Resident.Items.Count) @('ZZ일년/1', 2)
T 'res-select' (Select-CaseResident 'ZZ일년') $true
T 'res-selected' @($cv.Doctor, ($cv.Progress.Text -like '수련 시작일 2026-03-02 *'), $cv.Tree.Nodes.Count, $cv.Sync.Doctor, $cv.Sync.StartDate) @('ZZ일년', $true, 1, 'ZZ일년', '2026-03-02')
T 'res-selected-saved' (Get-Content (Join-Path $tmpRoot 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).caseTally.selected 'ZZ일년'
T 'res-year-change' @((Set-CaseResident 'ZZ일년' 3), ($cv.Progress.Text -like '수련 시작일 2024-03-01 *'), $cv.Tree.Nodes.Count) @($true, $true, 2)
T 'res-owner-not-removed' (Remove-CaseResident 'ZZ의사') $false
T 'res-remove' @((Remove-CaseResident 'ZZ일년'), $cv.Resident.Items.Count, $cv.Doctor) @($true, 1, 'ZZ의사')
T 'res-owner-year' @((Set-CaseResident 'ZZ의사' 1), (Get-Content (Join-Path $tmpRoot 'config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).caseTally.ownerYear, ($cv.Progress.Text -like '수련 시작일 2026-03-02 *')) @($true, 1, $true)
[void](Set-CaseResident 'ZZ의사' 2); [void](Set-CaseResident 'ZZ일년' 1); [void](Set-CaseResident 'ZZ삼년' 3)
T 'res-year-order' (@(Get-CaseResidents $cfg | ForEach-Object { $_.Name }) -join ',') 'ZZ삼년,ZZ의사,ZZ일년'
T 'res-combo-order' (@($cv.Resident.Items | ForEach-Object { [string]$_ }) -join ';') 'ZZ삼년 · 3년차 · 2024-03-01부터;ZZ의사 · 2년차 · 2025-03-01부터;ZZ일년 · 1년차 · 2026-03-02부터'
$cv.Worker = [pscustomobject]@{ Handle = [pscustomobject]@{ IsCompleted = $false } }; $script:EmrLockHeld['Local\nextchair-emr'] = 1
T 'res-select-refused-while-busy' @((Select-CaseResident 'ZZ삼년'), $cv.Doctor, [string]$cv.Resident.SelectedItem) @($false, 'ZZ의사', 'ZZ의사 · 2년차 · 2025-03-01부터')
$script:EmrLockHeld['Local\nextchair-emr'] = $null; $cv.Worker = $null
Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) CASE VIEW CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

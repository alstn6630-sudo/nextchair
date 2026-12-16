# Main-screen pure logic tests (dates, labels, lists). Synthetic config; no EMR access.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'core\SlotPlan.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }

# --- Task 1: dates and labels ---
$c = [pscustomobject]@{ Weekdays = @(1,2,3,4,5); Workdays = 5; Holidays = @('2027-02-08','2027-02-09','2027-03-01'); HolidayAdd = @(); HolidayRemove = @() }
T 'when-labels' (Get-SlotWhenLabels) @('1주','2주','3주','1개월','2개월','3개월','6개월')
$t = [datetime]'2026-12-08'   # Tue
T 'when-1w'  (Get-SlotTargetStart $t '1주' $c).ToString('yyyy-MM-dd') '2026-12-15'
T 'when-3w'  (Get-SlotTargetStart $t '3주' $c).ToString('yyyy-MM-dd') '2026-12-29'
T 'when-1m'  (Get-SlotTargetStart $t '1개월' $c).ToString('yyyy-MM-dd') '2027-01-08'
T 'when-2m-holiday' (Get-SlotTargetStart $t '2개월' $c).ToString('yyyy-MM-dd') '2027-02-10'
T 'when-3m'  (Get-SlotTargetStart $t '3개월' $c).ToString('yyyy-MM-dd') '2027-03-08'
T 'when-6m'  (Get-SlotTargetStart $t '6개월' $c).ToString('yyyy-MM-dd') '2027-06-08'
T 'when-weekend' (Get-SlotTargetStart ([datetime]'2026-12-12') '1주' $c).ToString('yyyy-MM-dd') '2026-12-21'
T 'when-monthend' (Get-SlotTargetStart ([datetime]'2027-01-31') '1개월' $c).ToString('yyyy-MM-dd') '2027-03-02'
T 'when-bad-label' (Get-SlotTargetStart $t 'x' $c).ToString('yyyy-MM-dd') '2027-01-08'   # unknown label = 1개월
T 'workday' @((Test-SlotWorkday ([datetime]'2027-03-05') $c), (Test-SlotWorkday ([datetime]'2027-03-06') $c), (Test-SlotWorkday ([datetime]'2027-03-01') $c)) @($true, $false, $false)
T 'step-back-weekend' (Step-SlotStart ([datetime]'2027-03-08') -1 $c).ToString('yyyy-MM-dd') '2027-03-05'
T 'step-fwd-weekend'  (Step-SlotStart ([datetime]'2027-03-12') 1 $c).ToString('yyyy-MM-dd') '2027-03-15'
T 'step-back-holiday' (Step-SlotStart ([datetime]'2027-02-10') -1 $c).ToString('yyyy-MM-dd') '2027-02-05'
T 'step-zero' (Step-SlotStart ([datetime]'2027-03-08') 0 $c).ToString('yyyy-MM-dd') '2027-03-08'
T 'range-text'       (Format-SlotReadRange ([datetime]'2027-03-08') $c) '2027-03-08(월) ~ 03-12(금)'
T 'range-text-month' (Format-SlotReadRange ([datetime]'2027-01-28') $c) '2027-01-28(목) ~ 02-03(수)'
T 'range-text-year'  (Format-SlotReadRange ([datetime]'2026-12-29') $c) '2026-12-29(화) ~ 2027-01-04(월)'
T 'summary' (Format-SlotSummary '가상B' 'Prep & Impression' 90 ([datetime]'2027-03-08') $c) '가상B 선생님 · Prep & Impression 90분 · 2027-03-08(월) ~ 03-12(금)'
T 'summary-custom' (Format-SlotSummary '가상B' '' 45 ([datetime]'2027-03-08') $c) '가상B 선생님 · 45분 · 2027-03-08(월) ~ 03-12(금)'
# Task 8 (F6): an Excel lookup names the file, not a doctor; a narrow label gets the short range, then a shortened doctor name
$x = Format-SlotSummary '가상B' 'Prep' 90 ([datetime]'2027-03-08') $c -Source '가상.xlsx'
T 'excel-summary-no-doctor' @($x.StartsWith('엑셀 파일: 가상.xlsx'), $x.Contains('가상B'), $x.Contains('선생님')) @($true, $false, $false)
T 'summary-short-range' (Format-SlotSummary '가상B' 'Prep' 90 ([datetime]'2027-03-08') $c -MaxChars 40) '가상B 선생님 · Prep 90분 · 03/08(월)~03/12(금)'
T 'summary-wide-unchanged' (Format-SlotSummary '가상B' 'Prep' 90 ([datetime]'2027-03-08') $c -MaxChars 80) '가상B 선생님 · Prep 90분 · 2027-03-08(월) ~ 03-12(금)'
$y = Format-SlotSummary '가상가상가상가상가상' 'Prep' 90 ([datetime]'2027-03-08') $c -MaxChars 44
T 'summary-short-ellipsis' @(($y.Length -le 44), $y.Contains('…'), $y.EndsWith('03/08(월)~03/12(금)')) @($true, $true, $true)
T 'range-short' (Format-SlotReadRangeShort ([datetime]'2027-03-08') $c) '03/08(월)~03/12(금)'

# --- Task 2: treatment / doctor lists ---
$real = Import-TreatmentList $root
T 'tr-shipped' @($real.Items.Count, $real.Items[0].Minutes, $real.Items[2].Name, $real.Items[16].Name, $real.Problem) @(17, 30, 'Prep & Impression', 'Splint Delivery·조정', '')
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('slotplan-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force (Join-Path $tmp 'config') | Out-Null
try {
    T 'tr-missing' @((Import-TreatmentList $tmp).Items.Count, (Import-TreatmentList $tmp).Problem) @(0, '진료 목록 파일(config\treatments.json)이 없습니다.')
    Set-Content "$tmp\config\treatments.json" '{ "treatments": [ ' -Encoding UTF8
    T 'tr-broken' @((Import-TreatmentList $tmp).Items.Count, (Import-TreatmentList $tmp).Problem) @(0, '진료 목록 파일을 읽지 못했습니다. 메모장에서 괄호와 쉼표를 확인하세요.')
    [IO.File]::WriteAllText("$tmp\config\treatments.json", '{"treatments":[{"name":"가","minutes":40},{"name":"","minutes":30},{"name":"나","minutes":"abc"},{"name":"다","minutes":0},{"name":"가","minutes":60},{"name":"직접 입력","minutes":30}]}', (New-Object Text.UTF8Encoding $false))   # no BOM, as Notepad saves
    $p = Import-TreatmentList $tmp
    T 'tr-filter' @(($p.Items | ForEach-Object { "$($_.Name)=$($_.Minutes)" }), $p.Problem) @('가=40', '진료 목록에서 5개 항목을 건너뛰었습니다(이름이나 시간이 잘못됐거나 겹침).')
    [IO.File]::WriteAllText("$tmp\config\treatments.json", '{"treatments":[{"name":"하나","minutes":45}]}', (New-Object Text.UTF8Encoding $true))
    T 'tr-single' @((Import-TreatmentList $tmp).Items.Count, (Import-TreatmentList $tmp).Items[0].Minutes) @(1, 45)   # one item must not unroll
    [IO.File]::WriteAllText("$tmp\config\treatments.json", '{"treatments":[{"name":"임시치아","minutes":30}]}', [Text.Encoding]::GetEncoding(949))   # Notepad 'ANSI'
    T 'tr-ansi' (Import-TreatmentList $tmp).Items[0].Name '임시치아'
    [IO.File]::WriteAllText("$tmp\config\treatments.json", '{"treatments":[]}', (New-Object Text.UTF8Encoding $true))
    T 'tr-empty' @((Import-TreatmentList $tmp).Items.Count, (Import-TreatmentList $tmp).Problem) @(0, '')
    $ch = Get-TreatmentChoices $real.Items
    T 'tr-choices' @($ch.Count, $ch[-1].Name) @(18, '직접 입력')
    T 'tr-choices-empty' @((Get-TreatmentChoices @()).Count, (Get-TreatmentChoices @())[0].Name) @(1, '직접 입력')
    T 'tr-min-pick'   (Get-TreatmentMinutes $ch 'Prep & Impression' 30) 90
    T 'tr-min-custom' (Get-TreatmentMinutes $ch '직접 입력' 45) 45
    T 'tr-min-unknown' (Get-TreatmentMinutes $ch '없는 진료' 50) 50
} finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
# resident list tests (order, add/remove, migration, one source for both tabs) are in tests\Residents.Tests.ps1

# --- Task 3: picked doctor goes to the EMR flow as ScheduleDoctor; DoctorName (PC owner, login) unchanged ---
$base = [pscustomobject]@{ DoctorName = '가상의사'; Workdays = 5 }
$rc = New-SlotRunCfg $base '가상B'
T 'run-cfg' @($rc.DoctorName, $rc.ScheduleDoctor, (Get-ScheduleDoctor $rc), (Get-ScheduleDoctor $base), [bool]($base.PSObject.Properties['ScheduleDoctor'])) @('가상의사', '가상B', '가상B', '가상의사', $false)
T 'run-cfg-blank' (Get-ScheduleDoctor (New-SlotRunCfg $base '')) '가상의사'
$fe = Get-Content (Join-Path $root 'io\FastEmr.ps1') -Raw -Encoding UTF8
T 'fast-no-doctorname' ([regex]::Matches($fe, '\$(Cfg|c)\.DoctorName').Count) 0
$fl = Get-Content (Join-Path $root 'io\Flow.ps1') -Raw -Encoding UTF8
T 'flow-login-owner' ([bool]($fl -match 'Select-EmrLoginUser \$lw \$h \$Cfg\.DoctorName')) $true
T 'flow-cache-key' ([bool]($fl -match '\$cacheKey = \{ param\(\$d\) \(Get-ScheduleDoctor \$Cfg\)')) $true

# --- Task 4: reread decision (R9) ---
$now = [datetime]'2026-12-08 10:00'
$L = [pscustomobject]@{ Doctor = '가상B'; Start = [datetime]'2027-03-08'; End = [datetime]'2027-03-12'; At = [datetime]'2026-12-08 09:55'; Done = @{ '2027-03-08'=$true; '2027-03-09'=$true; '2027-03-10'=$true; '2027-03-11'=$true; '2027-03-12'=$true } }
T 'reread-null'    (Test-SlotNeedsRead $null '가상B' ([datetime]'2027-03-08') $now $c) $true
T 'reread-same'    (Test-SlotNeedsRead $L '가상B' ([datetime]'2027-03-08') $now $c) $false
T 'reread-doctor'  (Test-SlotNeedsRead $L '가상C' ([datetime]'2027-03-08') $now $c) $true
T 'reread-start'   (Test-SlotNeedsRead $L '가상B' ([datetime]'2027-03-09') $now $c) $true
T 'reread-old'     (Test-SlotNeedsRead $L '가상B' ([datetime]'2027-03-08') ([datetime]'2026-12-08 10:06') $c) $true
$L.Done.Remove('2027-03-12'); T 'reread-partial' (Test-SlotNeedsRead $L '가상B' ([datetime]'2027-03-08') $now $c) $true
$Lh = [pscustomobject]@{ Doctor = '가상B'; Start = [datetime]'2027-02-26'; End = [datetime]'2027-03-04'; At = [datetime]'2026-12-08 09:55'; Done = @{ '2027-02-26'=$true; '2027-03-02'=$true; '2027-03-03'=$true; '2027-03-04'=$true } }
T 'reread-holiday-ok' (Test-SlotNeedsRead $Lh '가상B' ([datetime]'2027-02-26') $now $c) $false   # 03-01 holiday need not be read

# --- Task 7: EMR signed-in user from the main window title (2026-12-08 real title) ---
$live = '가상의사  [REAL] 가상 치과병원 - [외래예약리스트]'
T 'emr-user-live'  (Get-EmrSignedInUser $live) '가상의사'
T 'emr-user-other' (Get-EmrSignedInUser '가상C [REAL] 가상 치과병원 - [EMR Main]') '가상C'
T 'emr-user-none'  @((Get-EmrSignedInUser ''), (Get-EmrSignedInUser 'FKHIS'), (Get-EmrSignedInUser '로그인')) @('', '', '')
T 'emr-mismatch-none' (Get-EmrUserMismatch '가상의사' @($live, $live)) ''
T 'emr-mismatch-noemr' (Get-EmrUserMismatch '가상의사' @()) ''
T 'emr-mismatch' (Get-EmrUserMismatch '가상의사' @('가상C  [REAL] 가상 치과병원 - [EMR Main]')) "EMR이 '가상C' 계정으로 로그인돼 있습니다. 내 이름(가상의사)과 다릅니다. 그대로 조회하면 이 계정으로 보이는 일정을 읽습니다."
T 'emr-mismatch-noowner' (Get-EmrUserMismatch '' @($live)) ''
T 'emr-mismatch-login-window' (Get-EmrUserMismatch '가상의사' @('로그인', $live)) ''

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) SLOTPLAN CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

# Problem report: pure helpers (last problem lines from the log, summary text for copy) and wiring in the app.
$root = Split-Path $PSScriptRoot -Parent
$ErrorActionPreference = 'Stop'
. (Join-Path $root 'ui\ProblemReport.ps1')
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
$log = @(
    '2026-12-17T09:00:01 step open t=1s',
    '2026-12-17T09:00:09 run-ok',
    '2026-12-17T09:05:00 emr-fail stage=screen msg=x',
    '2026-12-17T09:06:00 step open t=2s',
    '2026-12-17T09:07:00 file-error ParseException',
    '2026-12-17T09:08:00 case-view-fail InvalidOperationException',
    '2026-12-17T09:09:00 run-ok'
)
$last = @(Get-LastProblemLines $log 2)
T 'last-count' $last.Count 2
T 'last-newest-last' $last[1] '2026-12-17T09:08:00 case-view-fail InvalidOperationException'
T 'last-skips-ok' @($last | Where-Object { $_ -match 'run-ok|step' }).Count 0
T 'last-none' @(Get-LastProblemLines @('2026-12-17T09:00:01 run-ok') 3).Count 0
T 'last-empty-input' @(Get-LastProblemLines @() 3).Count 0
T 'last-null-input' @(Get-LastProblemLines $null 3).Count 0
$s = Format-ProblemSummary '1.0.3' 'Win 10.0' ([datetime]'2026-12-17T09:12:00') $last 'nextchair_진단_20261217_0912.zip'
T 'summary-version' ([bool]($s -match '\[넥스트체어 문제 보고\] 버전 1\.0\.3')) $true
T 'summary-os' ([bool]($s -match 'Win 10\.0')) $true
T 'summary-last-line' ([bool]($s -match 'case-view-fail')) $true
T 'summary-zip' ([bool]($s -match 'nextchair_진단_20261217_0912\.zip')) $true
$s2 = Format-ProblemSummary '1.0.3' 'Win 10.0' ([datetime]'2026-12-17T09:12:00') @() ''
T 'summary-no-problem' ([bool]($s2 -match '최근 오류 기록 없음')) $true
T 'summary-no-zip' ([bool]($s2 -match '진단 파일')) $false
# wiring in the app source
$appSrc = Get-Content (Join-Path $root 'ui\App.ps1') -Raw -Encoding UTF8
T 'app-loads-report' ([bool]($appSrc -match 'ui[\\]ProblemReport\.ps1')) $true
T 'app-menu-text' ([bool]($appSrc -match "btnDiag\.Text = '문제 보고…'")) $true
T 'app-status-hint' ([bool]($appSrc -match '\[설정 ▾\] → 문제 보고')) $true
# error report payload: only whitelisted fields, never the exception message
$pl = @(
    '2026-12-17T09:05:00 emr-fail stage=screen msg=Cannot convert value ''ZZ테스트 99887766'' to type Int32',
    '2026-12-17T09:06:00 file-error ParseException',
    '2026-12-17T09:07:00 case-view-fail InvalidOperationException',
    '2026-12-17T09:08:00 emr-fail msg=no stage here 010-1234-5678',
    '2026-12-17T09:09:00 emr-fail stage=a/b;c msg=x'
)
$items = @(ConvertTo-ReportItems $pl 5)
T 'items-count' $items.Count 5
T 'items-kind-stage' @($items[0].kind, $items[0].stage) @('emr-fail', 'screen')
T 'items-type' @($items[1].kind, $items[1].type) @('file-error', 'ParseException')
T 'items-no-stage' ([string]$items[3].stage) ''
T 'items-bad-stage-dropped' ([string]$items[4].stage) ''
T 'items-time' $items[0].time '2026-12-17T09:05:00'
$json = New-ErrorReportJson '1.0.4' 'Microsoft Windows NT 10.0.26300.0' ([datetime]'2026-12-17T09:12:00') $items
T 'json-no-patient-text' @([bool]($json -match 'ZZ|99887766|1234|msg|Cannot')) @($false)
T 'json-has-version' ([bool]($json -match '"v"\s*:\s*"1\.0\.4"')) $true
T 'json-parses' (($json | ConvertFrom-Json).items.Count) 5
T 'json-os-weird' ((New-ErrorReportJson '1.0.4' "bad`r`nos<script>" ([datetime]'2026-12-17') @()) | ConvertFrom-Json).os 'unknown'
T 'items-max' @(ConvertTo-ReportItems $pl 2).Count 2
T 'items-ignores-ok-lines' @(ConvertTo-ReportItems @('2026-12-17T09:00:01 run-ok', 'x step open t=1s') 5).Count 0
# endpoint and send
T 'endpoint-empty-is-disabled' (Test-ReportEndpoint '') $false
T 'endpoint-http-rejected' (Test-ReportEndpoint 'http://x.workers.dev/r') $false
T 'endpoint-https-ok' (Test-ReportEndpoint 'https://x.y.workers.dev/r') $true
$info = Get-Content (Join-Path $root 'ui\AppInfo.ps1') -Raw -Encoding UTF8
T 'appinfo-has-endpoint-var' ([bool]($info -match '\$script:ReportEndpoint\s*=')) $true
T 'app-wires-send' ([bool]($appSrc -match 'Send-ErrorReport')) $true
# review fixes: stage must be the field right after the kind, never one found inside msg=
$sneak = @('2026-12-17T09:05:00 emr-fail stage= t=3s msg=ZZ stage=99887766 x')
$si = @(ConvertTo-ReportItems $sneak 5)
T 'stage-not-from-msg' @($si.Count, [string]$si[0].stage) @(1, '')
$ok = @(ConvertTo-ReportItems @('2026-12-17T09:05:00 emr-fail stage=screen t=3s msg=stage=1234') 5)
T 'stage-first-field' ([string]$ok[0].stage) 'screen'
T 'item-line-safe' (Format-ReportItemLine $ok[0]) '2026-12-17T09:05:00 emr-fail stage=screen'
T 'item-line-type' (Format-ReportItemLine ([pscustomobject]@{ time = '2026-12-17T09:06:00'; kind = 'file-error'; stage = ''; type = 'ParseException' })) '2026-12-17T09:06:00 file-error ParseException'
T 'send-fail-4xx-text' ([bool]((Get-ReportFailText 400) -match '거부')) $true
T 'send-fail-net-text' ([bool]((Get-ReportFailText 0) -match '인터넷')) $true
$ap = Get-Content (Join-Path $root 'ui\AppInfo.ps1') -Raw -Encoding UTF8
T 'endpoint-is-report-path' ([bool]($ap -match "ReportEndpoint = 'https://[^']+/report'")) $true
T 'app-summary-uses-items' ([bool]($appSrc -match 'Format-ReportItemLine')) $true
if ($script:fail) { Write-Host "ProblemReport: $script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ProblemReport: all $script:n passed" -ForegroundColor Green }

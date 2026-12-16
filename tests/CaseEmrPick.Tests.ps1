# Case tally EMR window picker: pure selection over fake process objects (no real EMR).
$root = Split-Path $PSScriptRoot -Parent
$ErrorActionPreference = 'Stop'
. (Join-Path $root 'io\CaseEmrPick.ps1')
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
function P([int]$Id, [string]$Title, [int64]$H = 100) { [pscustomobject]@{ Id = $Id; MainWindowTitle = $Title; MainWindowHandle = [IntPtr]$H } }

$login = P 2984 '로그인'
$main = P 14480 'FKHIS 홍길동 가상치과병원 - [EMR Main]'
$list = P 14480 'FKHIS 홍길동 가상치과병원 - [외래예약리스트]'
$care = P 16764 'FKHIS 홍길동 가상치과병원 - [환자진료]'
$chart = P 17000 'FKHIS 홍길동 가상치과병원 - [PtChartForm 차트]'
$other = P 18000 'FKHIS 홍길동 가상치과병원 - [EMR Main]'

function Pick($procs, $prefer = 0) { $r = Select-CaseEmrProcess $procs $prefer; @($(if ($r.Proc) { $r.Proc.Id } else { 0 }), "$($r.Reason)") }
T 'pick-observed-setup' (Pick @($login, $main, $care)) @(14480, '')
T 'pick-list-title' (Pick @($login, $list, $care)) @(14480, '')
T 'pick-never-care-alone' (Pick @($login, $care)) @(0, 'window')
T 'pick-never-chart' (Pick @($chart)) @(0, 'window')
T 'pick-never-login' (Pick @($login)) @(0, 'window')
T 'pick-none' (Pick @()) @(0, 'window')
T 'pick-no-handle' (Pick @((P 14480 'x 치과병원 - [EMR Main]' 0))) @(0, 'window')
T 'pick-two-is-ambiguous' (Pick @($main, $other, $care)) @(0, 'ambiguous')
T 'pick-two-keeps-previous' (Pick @($main, $other) 18000) @(18000, '')
T 'pick-previous-gone' (Pick @($main) 18000) @(14480, '')
T 'pick-previous-now-care' (Pick @((P 18000 'x 치과병원 - [환자진료]'), $main) 18000) @(14480, '')
T 'pick-only-tab-name-checked' (Pick @((P 19000 '진료지원팀 [REAL] 가상 치과병원 - [외래예약리스트]'), $care)) @(19000, '')
T 'pick-tab-with-suffix-care' (Pick @((P 19001 '[REAL] 가상 치과병원 - [환자진료] '))) @(0, 'window')

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) CASE EMR PICK CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

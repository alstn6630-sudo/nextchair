# Tab label matching (F7): the OCR reads a tab name as separate words or as one word; both must be found. No EMR, no OCR.
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig
. (Join-Path $root 'io\TabSwitch.ps1')
$ErrorActionPreference = 'Stop'
function W([string]$t, [int]$x, [int]$y) { [pscustomobject]@{ Text = $t; X = $x; Y = $y; W = 40; H = 12 } }
$split = @((W '주간' 10 60), (W '예약' 60 60), (W '리스트' 110 60), (W '환자조회' 10 20))
$joined = @((W '주간예약리스트' 10 60), (W '환자조회' 10 20))
T 'tab-split-words' @(Find-TabLabelHits $split @('주간', '예약', '리스트')).Count 1
T 'tab-joined-word-from-spaced-label' @(Find-TabLabelHits $joined @('주간', '예약', '리스트')).Count 0
T 'tab-joined-fallback' @(Find-TabLabelHits $joined @('주간예약리스트')).Count 1
T 'tab-label-fallback-names' (Get-TabLabelVariants '주간 예약 리스트') @('주간 예약 리스트', '주간예약리스트')
T 'tab-label-single-word' @(Get-TabLabelVariants '일일').Count 1
T 'tab-different-row-not-matched' @(Find-TabLabelHits @((W '주간' 10 60), (W '예약' 60 90), (W '리스트' 110 60)) @('주간', '예약', '리스트')).Count 0
Complete-Tests

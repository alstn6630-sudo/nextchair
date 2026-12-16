# Case memo tests: Memo column in cases.tsv (7 and 8 columns), classification with memo. Fake patients only; no EMR.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\EmrAutomation.ps1'); . (Join-Path $root 'core\CaseCore.ps1'); . (Join-Path $root 'io\CaseStore.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
function New-Root { $r = Join-Path ([IO.Path]::GetTempPath()) ('nctest_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force $r | Out-Null; $r }
function B([datetime]$Day, $Plan, $PtNo, $Name, $Memo) { New-Busy ($Day.AddHours(9)) ($Day.AddHours(9.5)) 'appt' -Name $Name -PtNo $PtNo -Plan $Plan -Memo $Memo }
$at = [datetime]'2027-02-01 10:00:00'; $d1 = [datetime]'2027-01-04'; $d2 = [datetime]'2027-01-05'
$tmps = @()
try {
    # store-write-8col
    $r = New-Root; $tmps += $r
    [void](Add-CaseDay $r 'ZZ의사' $d1 @((B $d1 'cr set' '99000001' 'ZZ환자' '메모A')) $false $at)
    $f = (Get-CaseStorePath $r).Cases
    $lines = @(Get-Content $f -Encoding UTF8)
    T 'store-write-8col-header' $lines[0].TrimStart([char]0xFEFF) "Doctor`tDate`tTime`tPtNo`tName`tPlan`tReadAt`tMemo"
    T 'store-write-8col-line' @(($lines[1] -split "`t").Count, ($lines[1] -split "`t")[7]) @(8, '메모A')
    $rows = (Import-CaseStore $r 'ZZ의사').Rows
    T 'store-read-8col' @($rows.Count, $rows[0].Memo, $rows[0].Plan) @(1, '메모A', 'cr set')
    # store-memo-clean: tabs and line breaks become spaces
    $r = New-Root; $tmps += $r
    [void](Add-CaseDay $r 'ZZ의사' $d1 @((B $d1 'cr set' '99000001' 'ZZ환자' "a`tb`r`nc")) $false $at)
    T 'store-memo-clean' @((Import-CaseStore $r 'ZZ의사').Rows[0].Memo) @('a b  c')
    [void](Add-CaseDay $r 'ZZ의사' $d2 @((B $d2 'post' '99000002' 'ZZ둘째' $null)) $false $at)
T 'store-memo-null' @((Import-CaseStore $r 'ZZ의사').Rows.Count, (Import-CaseStore $r 'ZZ의사').Rows[1].Memo) @(2, '')
    # store-read-7col: an old file (7 columns, old header) is still read, Memo ''
    $r = New-Root; $tmps += $r
    $p = Get-CaseStorePath $r
    $old = "Doctor`tDate`tTime`tPtNo`tName`tPlan`tReadAt`r`nZZ의사`t2027-01-04`t09:00`t99000001`tZZ환자`tcr set`t2027-02-01T10:00:00`r`n"
    [IO.File]::WriteAllText($p.Cases, $old, (New-Object Text.UTF8Encoding $true))
    [IO.File]::WriteAllText($p.Days, "Doctor`tDate`tStatus`tRows`tReadAt`r`nZZ의사`t2027-01-04`tdone`t1`t2027-02-01T10:00:00`r`n", (New-Object Text.UTF8Encoding $true))
    $st = Import-CaseStore $r 'ZZ의사'
    T 'store-read-7col' @($st.Rows.Count, $st.Rows[0].Memo, $st.Rows[0].Plan, $st.BadLines) @(1, '', 'cr set', 0)
    # store-read-mixed: a new day appended under the old header
    [void](Add-CaseDay $r 'ZZ의사' $d2 @((B $d2 'post' '99000002' 'ZZ둘째' '메모B')) $false $at)
    $st = Import-CaseStore $r 'ZZ의사'
    T 'store-read-mixed' @($st.Rows.Count, (@($st.Rows | ForEach-Object { $_.Memo }) -join '|'), $st.BadLines) @(2, '|메모B', 0)
    # store-compress-header: Compress rewrites with the 8-column header and pads old lines
    Compress-CaseStore $r
    $lines = @(Get-Content $p.Cases -Encoding UTF8)
    T 'store-compress-header' $lines[0].TrimStart([char]0xFEFF) "Doctor`tDate`tTime`tPtNo`tName`tPlan`tReadAt`tMemo"
    T 'store-compress-columns' @($lines | Select-Object -Skip 1 | ForEach-Object { ($_ -split "`t").Count }) @(8, 8)
    $st = Import-CaseStore $r 'ZZ의사'
    T 'store-compress-keeps' @($st.Rows.Count, (@($st.Rows | ForEach-Object { $_.Memo }) -join '|')) @(2, '|메모B')
} finally { foreach ($x in $tmps) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue } }
# cat-memo: the plan alone is not enough, the memo decides; rules unchanged
T 'cat-plan-alone' (Get-CaseCategory 'prep') '미분류'
T 'cat-memo' (Get-CaseCategory 'prep' '#36 PFM') '단일프렙'
T 'cat-memo-surgery' (Get-CaseCategory 'cr prep #36' 'implant surgery') '미분류'
function Row($plan, $memo, $no) { [pscustomobject]@{ Doctor = 'ZZ의사'; Date = [datetime]'2027-01-04'; Time = '09:00'; PtNo = $no; Name = 'ZZ'; Plan = $plan; Memo = $memo; ReadAt = $at; Provisional = $false } }
# group-memo: rows of one plan group get their own category from the memo; the summary counts rows
$g = @(Group-CaseRows @((Row 'prep' '#36 PFM' '99000001'), (Row 'prep' '' '99000002'), (Row 'cr set' '' '99000003')))
$sum = @{}; foreach ($s in (Get-CaseCategorySummary $g)) { $sum[$s.Category] = $s.Count }
T 'group-memo-summary' @($sum['단일프렙'], $sum['미분류']) @(2, 1)
T 'group-memo-rowcat' @(@($g | Where-Object { $_.Key -eq 'prep' } | ForEach-Object { $_.Rows | ForEach-Object { $_.RowCategory } }) | Sort-Object) @('단일프렙', '미분류')
T 'group-memo-unread-memo' (@(Group-CaseRows @((Row 'cr set' '(판독 불가)' '99000001')))[0].Rows[0].RowCategory) '단일프렙'
# old rows without a Memo property still group (7-column history)
$oldRow = [pscustomobject]@{ Doctor = 'ZZ의사'; Date = [datetime]'2027-01-04'; Time = '09:00'; PtNo = '99000009'; Name = 'ZZ'; Plan = 'cr set'; ReadAt = $at; Provisional = $false }
T 'group-no-memo-prop' (@(Group-CaseRows @($oldRow))[0].Category) '단일프렙'
# line text carries the memo only when there is one
T 'line-no-memo' (Format-CaseLine (Row 'cr set' '' '99000001')) 'cr set  2027-01-04  99000001  ZZ'
T 'line-memo' (Format-CaseLine (Row 'cr set' '#36' '99000001')) 'cr set  2027-01-04  99000001  ZZ  메모: #36'
# ---- Task 7: memo backfill day picking (pure) + the memo-filled stamp ----
function R2($doc, $d, $plan, $memo) { [pscustomobject]@{ Doctor = $doc; Date = [datetime]$d; Time = '09:00'; PtNo = '99000001'; Name = 'ZZ'; Plan = $plan; Memo = $memo; ReadAt = $at; Provisional = $false } }
function DS($map) { $h = @{}; foreach ($k in $map.Keys) { $h[$k] = [pscustomobject]@{ Status = $map[$k]; Fails = 0; MemoFilled = $false } }; $h }
$rowsB = @((R2 'ZZ의사' '2027-01-06' 'prep' ''), (R2 'ZZ의사' '2027-01-04' 'prep' ''), (R2 'ZZ다른' '2027-01-05' 'prep' ''), (R2 'ZZ의사' '2027-01-07' 'cr set' ''), (R2 'ZZ의사' '2027-01-08' 'prep' '#36 PFM'))
$dsB = DS @{ '2027-01-04' = 'done'; '2027-01-05' = 'done'; '2027-01-06' = 'done'; '2027-01-07' = 'done'; '2027-01-08' = 'done' }
T 'backfill-owner-only' @(Get-MemoBackfillDays $rowsB $dsB 'ZZ의사' | ForEach-Object { $_.ToString('MM-dd') }) @('01-04', '01-06')   # oldest first; other resident's day, classified day, day with a memo are out
T 'backfill-other-owner' @(Get-MemoBackfillDays $rowsB $dsB 'ZZ다른' | ForEach-Object { $_.ToString('MM-dd') }) @('01-05')
T 'backfill-no-owner' @(Get-MemoBackfillDays $rowsB $dsB '').Count 0
$dsB['2027-01-04'].MemoFilled = $true
T 'backfill-once' @(Get-MemoBackfillDays $rowsB $dsB 'ZZ의사' | ForEach-Object { $_.ToString('MM-dd') }) @('01-06')
T 'backfill-skips-provisional' @(Get-MemoBackfillDays @((R2 'ZZ의사' '2027-01-06' 'prep' '')) (DS @{ '2027-01-06' = 'provisional' }) 'ZZ의사').Count 0
T 'backfill-day-with-one-memo' @(Get-MemoBackfillDays @((R2 'ZZ의사' '2027-01-06' 'prep' ''), (R2 'ZZ의사' '2027-01-06' 'prep' 'x')) (DS @{ '2027-01-06' = 'done' }) 'ZZ의사').Count 0
# store: the memo-filled stamp keeps the day's status, sets MemoFilled, and a later real read clears it
$r = New-Root; $tmps += $r
[void](Add-CaseDay $r 'ZZ의사' $d1 @((B $d1 'prep' '99000001' 'ZZ환자' '')) $false $at)
Add-CaseDayStatus $r 'ZZ의사' @($d1) 'memo-filled'
$st = Import-CaseStore $r 'ZZ의사'; $e = $st.Days['2027-01-04']
T 'filled-stamp' @($e.Status, $e.MemoFilled, $st.Rows.Count, $st.BadLines) @('done', $true, 1, 0)
[void](Add-CaseDay $r 'ZZ의사' $d1 @((B $d1 'prep' '99000001' 'ZZ환자' '#36')) $false $at.AddMinutes(5))
$st = Import-CaseStore $r 'ZZ의사'; T 'filled-cleared-by-read' @($st.Days['2027-01-04'].MemoFilled, $st.Rows[0].Memo) @($false, '#36')
Add-CaseDayStatus $r 'ZZ의사' @($d1) 'memo-filled'; Compress-CaseStore $r
$st = Import-CaseStore $r 'ZZ의사'; T 'filled-survives-compress' @($st.Days['2027-01-04'].MemoFilled, $st.Days['2027-01-04'].Status) @($true, 'done')
foreach ($x in $tmps) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue }
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n CASE MEMO CHECKS PASSED" -ForegroundColor Green }
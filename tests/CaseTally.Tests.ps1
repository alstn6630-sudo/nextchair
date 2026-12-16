# Case tally pure logic + store tests (fake patients only; no EMR access).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'core\CaseCore.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }

# ---- Task 2: pure functions + config ----
$cfg = Import-SlotConfig $root
function New-CaseRow($d, $no, $nm, $plan, $prov = $false) { [pscustomobject]@{ Doctor = 'ZZ의사'; Date = [datetime]$d; Time = '09:00'; PtNo = $no; Name = $nm; Plan = $plan; ReadAt = [datetime]'2026-12-07'; Provisional = $prov } }
T 'cfg-case' @($cfg.CaseTally.startDate, $cfg.CaseTally.autoStart, $cfg.CaseTally.pauseSeconds, $cfg.CaseTally.todayRefreshMinutes) @('2025-03-01', $false, 3, 60)
T 'key-norm' @((ConvertTo-CaseKey ' Cr  Prep '), (ConvertTo-CaseKey 'cr prep'), (ConvertTo-CaseKey '(판독 불가)'), (ConvertTo-CaseKey ''), (ConvertTo-CaseKey $null)) @('cr prep', 'cr prep', '(판독 불가)', '(치료계획 없음)', '(치료계획 없음)')
$rows = @((New-CaseRow '2025-03-04' '99887766' 'ZZ테스트' 'cr set'), (New-CaseRow '2025-03-05' '99887755' 'ZZ둘째' 'Cr set'), (New-CaseRow '2025-03-06' '99887766' 'ZZ테스트' 'cr set'), (New-CaseRow '2025-03-06' '(판독 불가)' 'ZZ둘째' 'post'), (New-CaseRow '2025-03-07' '99887766' 'ZZ테스트' '(판독 불가)'), (New-CaseRow '2025-03-07' '99887755' 'ZZ둘째' ''))
$g = @(Group-CaseRows $rows)
T 'group-order' ($g | ForEach-Object Key) @('cr set', 'post', '(판독 불가)', '(치료계획 없음)')
T 'group-cr' @($g[0].Label, $g[0].Count, $g[0].Patients) @('cr set', 3, 2)
T 'group-rows-dated' ($g[0].Rows | ForEach-Object { $_.Date.ToString('MM-dd') }) @('03-04', '03-05', '03-06')
T 'group-patient-by-name' $g[1].Patients 1
T 'group-empty' @(Group-CaseRows @()).Count 0
T 'line' (Format-CaseLine $rows[0]) 'cr set  2025-03-04  99887766  ZZ테스트'
T 'line-prov' (Format-CaseLine (New-CaseRow '2026-12-07' '99887766' 'ZZ테스트' 'cr prep' $true)) 'cr prep  2026-12-07  99887766  ZZ테스트 (임시)'
$days = @{ '2026-11-30' = [pscustomobject]@{ Status = 'done'; Fails = 0 }; '2026-12-01' = [pscustomobject]@{ Status = 'failed'; Fails = 2 }; '2026-12-02' = [pscustomobject]@{ Status = 'failed'; Fails = 1 }; '2026-12-03' = [pscustomobject]@{ Status = 'provisional'; Fails = 0 }; '2026-12-04' = [pscustomobject]@{ Status = 'reset'; Fails = 0 } }
T 'pending' (@(Get-CasePendingDays $days ([datetime]'2026-11-28') ([datetime]'2026-12-08') $cfg) | ForEach-Object { $_.ToString('MM-dd') }) @('12-02', '12-03', '12-04', '12-07')
T 'pending-holiday' (@(Get-CasePendingDays @{} ([datetime]'2026-12-24') ([datetime]'2026-12-28') $cfg) | ForEach-Object { $_.ToString('MM-dd') }) @('12-24')
T 'pending-empty-status' @(Get-CasePendingDays @{ '2026-12-07' = [pscustomobject]@{ Status = 'empty'; Fails = 0 } } ([datetime]'2026-12-07') ([datetime]'2026-12-08') $cfg).Count 0
T 'next-wait' (Get-CaseNextAction @() ([datetime]'2026-12-07 10:00') ([datetime]'2026-12-07 10:05') $null 60 $true).Kind 'wait'
T 'next-read-oldest' (Get-CaseNextAction @([datetime]'2026-12-02', [datetime]'2026-12-03') ([datetime]'2026-12-07 10:00') $null $null 60 $true).Date ([datetime]'2026-12-02')
T 'next-today-due' (Get-CaseNextAction @() ([datetime]'2026-12-07 10:00') $null ([datetime]'2026-12-07 08:59') 60 $true).Date ([datetime]'2026-12-07')
T 'next-today-yesterday-read' (Get-CaseNextAction @() ([datetime]'2026-12-07 10:00') $null ([datetime]'2026-12-06 23:50') 60 $true).Kind 'read'
$idle = Get-CaseNextAction @() ([datetime]'2026-12-07 10:00') $null ([datetime]'2026-12-07 09:30') 60 $true
T 'next-today-fresh' @($idle.Kind, $idle.Until) @('idle', ([datetime]'2026-12-07 10:30'))
$we = Get-CaseNextAction @() ([datetime]'2026-12-05 10:00') $null $null 60 $false
T 'next-today-weekend' @($we.Kind, $we.Until) @('idle', ([datetime]'2026-12-06'))
T 'backoff' @(1..6 | ForEach-Object { Get-CaseBackoff $_ }) @(1, 2, 5, 10, 10, 10)
T 'errkind' @('ocr', 'date', 'window', 'popup', 'locked', 'network', 'store', 'whatever' | ForEach-Object { Get-CaseErrorKind $_ }) @('failed', 'failed', 'wait', 'wait', 'wait', 'wait', 'stop', 'wait')
T 'estimate' (Get-CaseEstimate 450).TotalMinutes 157.5
# phase 2 categories (design 2026-12-08 §6); plan text only, no patient data
$catCases = @(
    @('#36 PFM crown prep', '', '단일프렙'), @('#14-16 br prep', '', '브릿지'), @('3unit bridge set', '', '브릿지'), @('PFM 3-unit prep', '', '브릿지'),
    @('#24~26 zir cr imp', '', '브릿지'), @('2unit splint cr', '', '단일프렙'), @('#16, #26 cr prep', '', '단일프렙'), @('fixture level imp #36', '', '임플란트보철'),
    @('#46 abut connection', '', '임플란트보철'), @('#36 lmplant cr set', '', '임플란트보철'), @('#36 imp cr set', '', '임플란트보철'), @('#35-37 implant bridge', '', '임플란트보철'),
    @('upper CD final imp', '', 'CD'), @('upper CD lower RPD bite', '', 'CD'), @('RPD framework try-in', '', 'RPD'), @('lower frame try-in', '', 'RPD'),
    @('#11 post & core, cr prep', '', '포스트'), @('#45 p0st core', '', '포스트'), @('#21 PnC', '', '포스트'), @('post op check', '', '미분류'),
    @('#26 cr0wn set', '', '단일프렙'), @('#l6 셋 팅', '', '단일프렙'), @('imp. 2nd', '', '미분류'), @('임시치아', '', '미분류'),
    @('#37 onlay prep', '', '미분류'), @('#36 CR filling', '', '미분류'), @('상악 총의치 인상', '', 'CD'), @('하악 국소의치 시적', '', 'RPD'),
    @('임플란트 지대주 연결 #46', '', '임플란트보철'), @('#14 16 브릿지', '', '브릿지'), @('#36 지르코니아 크라운 형성', '', '단일프렙'),
    @('(판독 불가)', '', '미분류'), @('', '', '미분류'), @('#36 prep', 'implant', '임플란트보철'), @('#17-47 cr', '', '단일프렙'), @('#11-21 br', '', '브릿지'),
    # user answers 2026-12-08 (design §10): IOD = implant prosthesis; implant surgery (식립, 2nd surgery, healing...) left out -> 미분류
    @('lower IOD final imp', '', '임플란트보철'), @('mand. I.O.D delivery', '', '임플란트보철'), @('implant overdenture bite', '', '임플란트보철'),
    @('#36 implant 식립', '', '미분류'), @('#46 임플란트 2차 수술', '', '미분류'), @('#46 fixture placement', '', '미분류'), @('#36 implant surgery', '', '미분류'),
    @('#36 healing abutment connection', '', '미분류'), @('#36 힐링 연결', '', '미분류'), @('#46 uncovery', '', '미분류'), @('#36 implant ope', '', '미분류'),
    @('#36 fixture installation', '', '미분류'), @('#36 implant post-op check', '', '미분류'), @('#36 imp cr set', '', '임플란트보철'))
foreach ($c in $catCases) { T "category '$($c[0])'" (Get-CaseCategory $c[0] $c[1]) $c[2] }
T 'class-text' @((ConvertTo-CaseClassText '#l6 Set'), (ConvertTo-CaseClassText 'p0st'), (ConvertTo-CaseClassText '1st 3unit')) @('#16 set', 'post', '1st 3unit')
$cg = @(Group-CaseRows @(
    [pscustomobject]@{ Date = [datetime]'2025-03-04'; Time = '09:00'; PtNo = '11111111'; Name = 'A'; Plan = 'cr set' },
    [pscustomobject]@{ Date = [datetime]'2025-03-05'; Time = '09:00'; PtNo = '11111111'; Name = 'A'; Plan = '#36 cr prep' },
    [pscustomobject]@{ Date = [datetime]'2025-03-05'; Time = '10:00'; PtNo = '22222222'; Name = 'B'; Plan = 'post' },
    [pscustomobject]@{ Date = [datetime]'2025-03-05'; Time = '11:00'; PtNo = '33333333'; Name = 'C'; Plan = '(판독 불가)' }))
T 'group-category' @($cg | ForEach-Object { "$($_.Key)=$($_.Category)" }) @('#36 cr prep=단일프렙', 'cr set=단일프렙', 'post=포스트', '(판독 불가)=미분류')
$sm = @(Get-CaseCategorySummary $cg)
T 'cat-summary' @($sm | ForEach-Object { "$($_.Category):$($_.Count)/$($_.Patients)" }) @('단일프렙:2/1', '브릿지:0/0', '임플란트보철:0/0', '포스트:1/1', 'CD:0/0', 'RPD:0/0', '미분류:1/1')
T 'label-case-sensitive' (@(Group-CaseRows @((New-CaseRow '2025-03-04' '99887766' 'ZZ테스트' 'Cr set'), (New-CaseRow '2025-03-05' '99887766' 'ZZ테스트' 'cr set'), (New-CaseRow '2025-03-06' '99887766' 'ZZ테스트' 'cr set')))[0].Label) 'cr set'
$lateIdle = Get-CaseNextAction @() ([datetime]'2026-12-07 23:40') $null ([datetime]'2026-12-07 23:30') 60 $true
T 'idle-until-midnight' $lateIdle.Until ([datetime]'2026-12-08')

# ---- Task 3: store (temp folder, fake patients) ----
. (Join-Path $root 'io\EmrAutomation.ps1'); . (Join-Path $root 'io\CaseStore.ps1')
$tmp = Join-Path $env:TEMP ('casetest_' + [guid]::NewGuid().ToString('N'))
try {
    $bz = @((New-Busy ([datetime]'2025-03-04 09:00') ([datetime]'2025-03-04 09:30') 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan "cr`tset" -Memo 'ZZ비밀메모'), (New-Busy ([datetime]'2025-03-04 10:00') ([datetime]'2025-03-04 10:30') 'appt' -Name 'ZZ둘째' -PtNo '99887755' -Plan 'post' -Memo ''))
    $w = @(Add-CaseDay $tmp 'ZZ의사' ([datetime]'2025-03-04') $bz $false ([datetime]'2026-12-07 09:00:00'))
    T 'store-written' @($w.Count, $w[0].Name, $w[0].Provisional) @(2, 'ZZ테스트', $false)
    $st = Import-CaseStore $tmp 'ZZ의사'
    T 'store-roundtrip' @($st.Rows.Count, $st.Rows[0].Plan, $st.Rows[0].Time, $st.Days['2025-03-04'].Status) @(2, 'cr set', '09:00', 'done')
    $p = Get-CaseStorePath $tmp
    T 'store-path' @($p.Dir, $p.Cases, $p.Days) @((Join-Path $tmp 'data'), (Join-Path $tmp 'data\cases.tsv'), (Join-Path $tmp 'data\case_days.tsv'))
    T 'store-has-memo' ([bool](Select-String -Path $p.Cases -Pattern 'ZZ비밀메모' -Encoding UTF8)) $true   # D5-ㄴ (2026-12-16): the memo is stored in cases.tsv; the old check (memo never written) was reversed
    T 'store-bom-once' @(([IO.File]::ReadAllBytes($p.Cases)[0..2] -join ','), ([regex]::Matches([IO.File]::ReadAllText($p.Cases), [string][char]0xFEFF).Count)) @('239,187,191', 0)
    [void](Add-CaseDay $tmp 'ZZ의사' ([datetime]'2025-03-10') @() $false ([datetime]'2026-12-07 09:05:00'))
    T 'store-empty-day' (Import-CaseStore $tmp 'ZZ의사').Days['2025-03-10'].Status 'empty'
    Add-Content -Path $p.Cases -Value "ZZ의사`t2025-03-05`t09:00`t99887766`tZZ테스트`tcr prep`t2026-12-07T09:10:00" -Encoding UTF8   # unstamped line
    T 'store-unstamped-ignored' (Import-CaseStore $tmp 'ZZ의사').Rows.Count 2
    [void](Add-CaseDay $tmp 'ZZ의사' ([datetime]'2025-03-04') @($bz[0]) $false ([datetime]'2026-12-07 11:00:00'))
    T 'store-reread-replaces' (Import-CaseStore $tmp 'ZZ의사').Rows.Count 1
    Add-CaseDayStatus $tmp 'ZZ의사' @([datetime]'2025-03-04') 'reset'; $s2 = Import-CaseStore $tmp 'ZZ의사'
    T 'store-reset' @($s2.Days['2025-03-04'].Status, $s2.Rows.Count) @('reset', 1)
    Add-CaseDayStatus $tmp 'ZZ의사' @([datetime]'2025-03-06') 'failed'; Add-CaseDayStatus $tmp 'ZZ의사' @([datetime]'2025-03-06') 'failed'
    T 'store-fails' (Import-CaseStore $tmp 'ZZ의사').Days['2025-03-06'].Fails 2
    [void](Add-CaseDay $tmp 'ZZ의사' ([datetime]'2025-03-06') @($bz[1]) $false ([datetime]'2026-12-07 11:30:00'))
    T 'store-fails-cleared' @((Import-CaseStore $tmp 'ZZ의사').Days['2025-03-06'].Status, (Import-CaseStore $tmp 'ZZ의사').Days['2025-03-06'].Fails) @('done', 0)
    [void](Add-CaseDay $tmp 'ZZ의사' ([datetime]'2026-12-07') @($bz[1]) $true ([datetime]'2026-12-07 12:00:00'))
    T 'store-prov' @((Import-CaseStore $tmp 'ZZ의사').Days['2026-12-07'].Status, @((Import-CaseStore $tmp 'ZZ의사').Rows | Where-Object { $_.Provisional }).Count) @('provisional', 1)
    T 'store-doctor-split' (Import-CaseStore $tmp 'ZZ다른의사').Rows.Count 0
    Add-Content -Path $p.Days -Value "깨진줄" -Encoding UTF8; T 'store-badline' (Import-CaseStore $tmp 'ZZ의사').BadLines 1
    T 'store-garbage' ((Import-CaseStore $tmp 'ZZ의사').Garbage -gt 0) $true
    $before = (Import-CaseStore $tmp 'ZZ의사').Rows | ForEach-Object { Format-CaseLine $_ }; Compress-CaseStore $tmp
    T 'store-compress-same' ((Import-CaseStore $tmp 'ZZ의사').Rows | ForEach-Object { Format-CaseLine $_ }) $before
    T 'store-compress-days-same' @((Import-CaseStore $tmp 'ZZ의사').Days['2025-03-04'].Status, (Import-CaseStore $tmp 'ZZ의사').Garbage) @('reset', 0)
    $fs = New-Object IO.FileStream($p.Days, 'Append', 'Write', 'ReadWrite'); try { Add-CaseDayStatus $tmp 'ZZ의사' @([datetime]'2025-03-07') 'reset' } finally { $fs.Dispose() }
    T 'store-concurrent-append' (Import-CaseStore $tmp 'ZZ의사').Days['2025-03-07'].Status 'reset'
    T 'store-none' @((Import-CaseStore (Join-Path $tmp 'nothing') 'ZZ의사').Rows.Count) @(0)
    # M1 #2: two of our writers open at the same time must both land
    $fsA = Open-CaseAppendStream $p.Days
    try { Add-CaseDayStatus $tmp 'ZZ의사' @([datetime]'2025-03-11') 'reset'; $bA = [Text.Encoding]::UTF8.GetBytes("ZZ의사`t2025-03-12`treset`t0`t2026-12-07T13:00:00`r`n"); $fsA.Write($bA, 0, $bA.Length) } finally { $fsA.Dispose() }
    $sA = Import-CaseStore $tmp 'ZZ의사'
    T 'store-two-writers' @($sA.Days['2025-03-11'].Status, $sA.Days['2025-03-12'].Status) @('reset', 'reset')
    # M1 #6/#7: other doctors are not garbage; a stray space in the doctor name still matches
    [void](Add-CaseDay $tmp 'ZZ다른의사' ([datetime]'2025-03-04') @($bz[1]) $false ([datetime]'2026-12-07 13:10:00'))
    Compress-CaseStore $tmp
    T 'store-garbage-per-doctor' (Import-CaseStore $tmp 'ZZ의사').Garbage 0
    T 'store-doctor-trim' ((Import-CaseStore $tmp 'ZZ의사 ').Rows.Count -gt 0) $true
    # M1 #8: stamps do not depend on the PC's culture
    $oldCul = [Threading.Thread]::CurrentThread.CurrentCulture
    try { [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('fi-FI')
          [void](Add-CaseDay $tmp 'ZZ의사' ([datetime]'2025-03-13') @($bz[0]) $false ([datetime]'2026-12-07 13:20:00'))
          $cul = (Import-CaseStore $tmp 'ZZ의사').Days['2025-03-13'].Status } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $oldCul }
    T 'store-culture-invariant' $cul 'done'
    $src = Get-Content (Join-Path $root 'io\CaseStore.ps1') -Raw -Encoding UTF8
    T 'store-src-clean' ([bool]($src -match 'Write-Log|Clipboard')) $false
} finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) CASE TALLY CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

# CaseCore.ps1 - pure decisions for the case tally (no EMR, no files, no UI).
# Row shape: { Doctor; Date [datetime]; Time 'HH:mm'; PtNo; Name; Plan; Memo; ReadAt [datetime]; Provisional [bool] }   (rows from 7-column files have no Memo)
# Day state: 'yyyy-MM-dd' -> { Status; Fails; ReadAt }

$script:CaseUnread = '(판독 불가)'
$script:CaseNoPlan = '(치료계획 없음)'

# Grouping key: unread / empty stay special; otherwise trimmed, single spaces, lower case. The raw text is kept elsewhere.
function ConvertTo-CaseKey($Plan) {
    $p = "$Plan"
    if ($p -eq $script:CaseUnread) { return $script:CaseUnread }
    $t = ($p -replace '\s+', ' ').Trim()
    if (-not $t) { return $script:CaseNoPlan }
    $t.ToLowerInvariant()
}

function Get-CasePatientKey($Row) {
    if ("$($Row.PtNo)" -match '^\d{6,10}$') { return "no:$($Row.PtNo)" }
    "name:$($Row.Name)"
}

# Groups rows by plan key: { Key; Label; Count; Patients; Rows }. Most rows first; unread, then no-plan last.
function Group-CaseRows($Rows) {
    $map = @{}; $order = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        if ($null -eq $r) { continue }
        $k = ConvertTo-CaseKey $r.Plan
        $memo = if ($r.PSObject.Properties['Memo']) { "$($r.Memo)" } else { '' }; if ($memo -eq $script:CaseUnread) { $memo = '' }
        # per row: the plan plus the memo decide the category (the memo can lift a plan that is 미분류 on its own); groups stay by plan
        $r | Add-Member -NotePropertyName RowCategory -NotePropertyValue $(if ($k -eq $script:CaseUnread -or $k -eq $script:CaseNoPlan) { Get-CaseCategory '' $memo } else { Get-CaseCategory $k $memo }) -Force
        if (-not $map.ContainsKey($k)) { $map[$k] = New-Object System.Collections.ArrayList; [void]$order.Add($k) }
        [void]$map[$k].Add($r)
    }
    $groups = foreach ($k in $order) {
        $list = $map[$k].ToArray()
        $labels = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal); $first = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal); $i = 0
        foreach ($r in $list) { $raw = ("$($r.Plan)" -replace '\s+', ' ').Trim(); if (-not $raw) { $raw = $script:CaseNoPlan }; $labels[$raw] = 1 + [int]$labels[$raw]; if (-not $first.ContainsKey($raw)) { $first[$raw] = $i }; $i++ }
        $label = @($labels.Keys | Sort-Object @{ Expression = { $labels[$_] }; Descending = $true }, @{ Expression = { $first[$_] } }) | Select-Object -First 1
        $pts = @{}; foreach ($r in $list) { $pts[(Get-CasePatientKey $r)] = $true }
        $rank = if ($k -eq $script:CaseUnread) { 1 } elseif ($k -eq $script:CaseNoPlan) { 2 } else { 0 }
        $cat = if ($rank -gt 0) { '미분류' } else { Get-CaseCategory $k }   # one plan group = one category
        [pscustomobject]@{ Key = $k; Label = $label; Count = $list.Count; Patients = $pts.Count; Rank = $rank; Category = $cat
                           Rows = @($list | Sort-Object @{ Expression = { $_.Date } }, @{ Expression = { $_.Time } }) }
    }
    @($groups | Sort-Object @{ Expression = { $_.Rank } }, @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { $_.Key } })
}

function Format-CaseLine($Row) {
    $s = '{0}  {1}  {2}  {3}' -f $Row.Plan, ([datetime]$Row.Date).ToString('yyyy-MM-dd'), $Row.PtNo, $Row.Name
    if ($Row.PSObject.Properties['Memo'] -and "$($Row.Memo)" -ne '') { $s += "  메모: $($Row.Memo)" }
    if ($Row.Provisional) { $s += ' (임시)' }
    $s
}

function Test-CaseWorkday([datetime]$Day, $Cfg) {
    $dow = [int]$Day.DayOfWeek
    (($Cfg.Weekdays -contains $dow) -or ($dow -eq 0 -and $Cfg.Weekdays -contains 7)) -and -not (Test-Holiday $Day $Cfg)
}

# Training-year start dates from the academic year (starts 1 March): year k began (AY-k+1)-03-01.
function Get-CaseYearDefaults([datetime]$Today) {
    $ay = if ($Today.Month -ge 3) { $Today.Year } else { $Today.Year - 1 }
    @{ '1' = [datetime]::new($ay, 3, 1); '2' = [datetime]::new($ay - 1, 3, 1); '3' = [datetime]::new($ay - 2, 3, 1) }
}

# One-time notice per academic year (settings caseTally.yearCheckedFor); '' when none is due.
function Get-YearCheckNotice($Cfg, [datetime]$Today) {
    if ($Today.Month -lt 3) { return '' }
    $done = ''; if ($Cfg -and $Cfg.CaseTally -and $Cfg.CaseTally.PSObject.Properties['yearCheckedFor']) { $done = [string]$Cfg.CaseTally.yearCheckedFor }
    if ($done -eq [string]$Today.Year) { return '' }
    '새 학년도입니다. 전공의 연차를 확인하세요.'
}

# Days still to read, oldest first: $Start .. $Today-1, working days only, never read / failed once / provisional / reset.
function Get-CasePendingDays($Days, [datetime]$Start, [datetime]$Today, $Cfg) {
    $out = New-Object System.Collections.Generic.List[datetime]
    for ($d = $Start.Date; $d -lt $Today.Date; $d = $d.AddDays(1)) {
        if (-not (Test-CaseWorkday $d $Cfg)) { continue }
        $st = if ($Days) { $Days[$d.ToString('yyyy-MM-dd')] } else { $null }
        if (-not $st) { $out.Add($d); continue }
        switch ($st.Status) {
            'failed'      {
                $f = [int]$st.Fails
                if ($f -lt 2) { $out.Add($d) }
                elseif ($f -lt 5 -and $st.ReadAt -and ($Today - [datetime]$st.ReadAt).TotalDays -ge 7) { $out.Add($d) }   # tried again a week after the last failure, at most 5 times
            }
            'provisional' { $out.Add($d) }
            'reset'       { $out.Add($d) }
            default       {}
        }
    }
    $out.ToArray()   # callers wrap in @()
}

# Days whose memo can still be filled in: the owner's rows only, the day has an unclassified row, every Memo of the day is empty,
# the day is final ('done') and not yet marked memo-filled. Oldest first. $DayStatus: 'yyyy-MM-dd' -> { Status; MemoFilled }.
function Get-MemoBackfillDays($Rows, $DayStatus, [string]$Owner) {
    if (-not $Owner) { return }
    $byDay = @{}
    foreach ($r in @($Rows)) {
        if ($null -eq $r -or "$($r.Doctor)" -ne $Owner) { continue }
        $k = ([datetime]$r.Date).ToString('yyyy-MM-dd')
        if (-not $byDay.ContainsKey($k)) { $byDay[$k] = @{ Unclassified = $false; HasMemo = $false } }
        $memo = if ($r.PSObject.Properties['Memo']) { "$($r.Memo)".Trim() } else { '' }
        if ($memo) { $byDay[$k].HasMemo = $true }
        if ((Get-CaseCategory "$($r.Plan)" $memo) -eq '미분류') { $byDay[$k].Unclassified = $true }
    }
    $out = foreach ($k in ($byDay.Keys | Sort-Object)) {
        $e = $byDay[$k]; $st = if ($DayStatus) { $DayStatus[$k] } else { $null }
        if ($e.Unclassified -and -not $e.HasMemo -and $st -and $st.Status -eq 'done' -and -not $st.MemoFilled) { [datetime]::ParseExact($k, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) }
    }
    $out   # callers wrap in @()
}

# What the worker does next: wait (backing off) > read the oldest pending day > re-read today when due > idle.
function Get-CaseNextAction($Pending, [datetime]$Now, $WaitUntil, $LastTodayRead, [int]$RefreshMinutes, [bool]$TodayIsWorkday) {
    if ($WaitUntil -and ([datetime]$WaitUntil) -gt $Now) { return [pscustomobject]@{ Kind = 'wait'; Date = $null; Until = [datetime]$WaitUntil; Reason = 'backoff' } }
    $p = @($Pending | Where-Object { $null -ne $_ })
    if ($p.Count) { return [pscustomobject]@{ Kind = 'read'; Date = ([datetime]$p[0]).Date; Until = $null; Reason = 'pending' } }
    $last = if ($LastTodayRead -and ([datetime]$LastTodayRead).Date -eq $Now.Date) { [datetime]$LastTodayRead } else { $null }
    if ($TodayIsWorkday) {
        if (-not $last -or ($Now - $last).TotalMinutes -ge $RefreshMinutes) { return [pscustomobject]@{ Kind = 'read'; Date = $Now.Date; Until = $null; Reason = 'today' } }
        $until = $last.AddMinutes($RefreshMinutes); $mid = $Now.Date.AddDays(1); if ($until -gt $mid) { $until = $mid }   # wake at midnight to finalise today
        return [pscustomobject]@{ Kind = 'idle'; Date = $null; Until = $until; Reason = 'today-fresh' }
    }
    [pscustomobject]@{ Kind = 'idle'; Date = $null; Until = $Now.Date.AddDays(1); Reason = 'not-workday' }
}

function Get-CaseBackoff([int]$Count) {
    $steps = 1, 2, 5, 10
    if ($Count -le 0) { return $steps[0] }
    $steps[[math]::Min($Count, $steps.Count) - 1]
}

# Error stage -> what the worker does: 'failed' (count against that day), 'wait' (EMR not ready; back off), 'stop'.
function Get-CaseErrorKind($Stage) {
    switch ("$Stage") {
        'ocr' { 'failed' } 'date' { 'failed' }
        'store' { 'stop' }
        default { 'wait' }
    }
}

function Get-CaseEstimate([int]$PendingDays, [double]$AvgDaySeconds = 18, [int]$PauseSeconds = 3) {
    [timespan]::FromSeconds([math]::Max(0.0, $PendingDays * ($AvgDaySeconds + $PauseSeconds)))
}

# ---- Phase 2: category of a plan text (design docs\2026-12-08-케이스분류-설계.md). Pure; plan text only, never logged. ----
$script:CaseCategories = @('단일프렙', '브릿지', '임플란트보철', '포스트', 'CD', 'RPD', '미분류')   # screen order

# 4. a working copy of the text: lower case, half-width symbols, OCR fixes in tooth numbers and inside English words
function ConvertTo-CaseClassText([string]$Text) {
    $t = "$Text".ToLowerInvariant()
    $t = $t.Replace([string][char]0xFF03, '#').Replace([string][char]0xFF06, '&').Replace([string][char]0xFF0F, '/')
    $t = $t -replace '[－–—~∼〜～]', '-'
    $t = ($t -replace '\s+', ' ').Trim()
    $fixNo = { param($s) ($s -replace '[li|]', '1') -replace 'o', '0' }
    # N2: the two characters after '#' (one space allowed), and the second number of a range
    $t = [regex]::Replace($t, '#( ?)([0-9lio|]{2})(?:( ?- ?#? ?)([0-9lio|]{2}))?', {
        param($m) $s = '#' + $m.Groups[1].Value + (& $fixNo $m.Groups[2].Value)
        if ($m.Groups[3].Success) { $s += $m.Groups[3].Value + (& $fixNo $m.Groups[4].Value) }
        $s })
    # N3: digits inside English words
    $t = [regex]::Replace($t, '(?<=[a-z])[01]', { param($m) if ($m.Value -eq '0') { 'o' } else { 'l' } })
    $t = [regex]::Replace($t, '(?<![a-z0-9])1(?=[a-z]{3})', 'l')
    $t
}

$script:CaseRx = @{}
function New-CaseRx([string]$Words) { New-Object regex ('(?<![a-z])(?:' + $Words + ')(?![a-z])') }
$script:CaseRx.Implant = New-CaseRx 'implant|[il]mplant|impl|fixture|fixure|fixt|abut[a-z]*|scan\s?body|scrp|ucla|ti-?base|iod|i\.o\.d'   # IOD: user 2026-12-08
# implant surgery (식립, 2nd surgery, healing, post-op): not counted as implant prosthesis -> 미분류 (user 2026-12-08)
$script:CaseRx.Surgery = New-CaseRx 'surgery|surg|ope|placement|installation|install|uncover[a-z]*|healing\s?abut[a-z]*|healing|post\s?-?\s?op'
$script:CaseRx.SurgeryK = [regex]'식립|2차수술|이차수술|수술|힐링'
$script:CaseRx.ImplantK = [regex]'임플란트|임프란트|임플|픽스쳐|픽스처|지대주|어버트먼트|어벗|스캔바디'
$script:CaseRx.Cd = New-CaseRx 'cd|c\.d|c/d|fcd|complete\s?denture|full\s?denture|f/f'
$script:CaseRx.CdK = [regex]'총의치|전부의치|완전의치|완전틀니|총틀니'
$script:CaseRx.Rpd = New-CaseRx 'rpd|r\.p\.d|partial\s?denture|removable\s?partial|clasp|rpi'
$script:CaseRx.RpdK = [regex]'국소의치|부분의치|부분틀니|국소틀니|클라스프|클래스프'
$script:CaseRx.Post = New-CaseRx 'post(?!\s*-?\s*op)|pnc|p\s?[&n/+]\s?c'
$script:CaseRx.PostK = [regex]'포스트'
$script:CaseRx.ImpWeak = [regex]'(?<![a-z])imp\.?\s?(?:cr|crn|crown|br|brg|bridge|prosth[a-z]*|보철)(?![a-z])'
$script:CaseRx.Br = New-CaseRx 'br|brg|brdg|bridge|brid[gq]e?|fpd|fdp|pontic'
$script:CaseRx.BrK = [regex]'브릿지|브리지|가공치|폰틱'
$script:CaseRx.Unit = [regex]'(?<!\d)(?:[3-9]|1[0-4])\s?-?\s?(?:units?|유닛)(?![a-z])'
$script:CaseRx.Range = [regex]'#\s?([1-4][1-8])\s?-\s?#?\s?([1-4][1-8])(?!\d)'
$script:CaseRx.Crown = New-CaseRx 'cr(?!\s?(?:fill|충전))|crn|crown|pfm|pfg|pfz|fgc|gc|zir|zirc|zirconia|zr|emax|e\.max|e-max|monolithic'
$script:CaseRx.CrownK = [regex]'크라운|지르코니아|금관|씌우'
$script:CaseRx.Inlay = New-CaseRx 'inlay|onlay|in/on|laminate|lami|veneer'
$script:CaseRx.InlayK = [regex]'인레이|온레이|라미네이트|라미'
$script:CaseRx.Frame = New-CaseRx 'framework|frame\s?work|frame|f/w'
$script:CaseRx.FrameK = [regex]'프레임|프래임'
$script:CaseRx.Step = New-CaseRx 'prep|prp|set|setting|seting|cem|cementation|re-?cem|imp|impression|try-?in|tc|temp|tek|provisional|coping|bite'
$script:CaseRx.StepK = [regex]'프렙|형성|셋팅|세팅|셋|접착|합착|인상|시적|임시치아|임시|보철'
$script:CaseRx.Tooth = [regex]'#\s?[1-4][1-8](?!\d)'

function Test-CaseBridgeRange([string]$T) {
    foreach ($m in $script:CaseRx.Range.Matches($T)) {
        $a = $m.Groups[1].Value; $b = $m.Groups[2].Value
        if ($a -eq $b) { continue }
        $up = { param($n) $n[0] -in '1', '2' }
        if ((& $up $a) -eq (& $up $b)) { return $true }
    }
    $false
}

# 5. the first rule that matches decides; one category per appointment row
# Plan first (Q8): the plan alone decides; the memo is only read to raise a row the plan left unclassified.
function Get-CaseCategory([string]$Plan, [string]$Memo = '') {
    $c = Get-CaseCategoryText "$Plan"
    if ($c -eq '미분류' -and "$Plan" -match '^[\s#0-9,/-]*[cC][rR][\s#0-9,/-]*$') { return (Get-CaseCategoryText "$Memo") }   # "CR" alone is no crown: only the memo itself may raise it (Q8)
    if ($c -eq '미분류' -and "$Memo".Trim()) { return (Get-CaseCategoryText ("$Plan $Memo")) }
    $c
}

function Get-CaseCategoryText([string]$Text) {
    $raw = "$Text".Trim()
    if (-not $raw -or $raw -eq $script:CaseUnread -or $raw -eq $script:CaseNoPlan) { return '미분류' }
    $t = ConvertTo-CaseClassText $raw; $k = $t -replace '\s', ''
    $R = $script:CaseRx
    if ($R.Surgery.IsMatch($t) -or $R.SurgeryK.IsMatch($k)) { return '미분류' }
    if ($R.Implant.IsMatch($t) -or $R.ImplantK.IsMatch($k)) { return '임플란트보철' }
    if ($R.Cd.IsMatch($t) -or $R.CdK.IsMatch($k)) { return 'CD' }
    if ($R.Rpd.IsMatch($t) -or $R.RpdK.IsMatch($k)) { return 'RPD' }
    if ($R.Post.IsMatch($t) -or $R.PostK.IsMatch($k)) { return '포스트' }
    if ($R.ImpWeak.IsMatch($t)) { return '임플란트보철' }
    if ($R.Br.IsMatch($t) -or $R.BrK.IsMatch($k) -or $R.Unit.IsMatch($t) -or (Test-CaseBridgeRange $t)) { return '브릿지' }
    if ($t -match '^[\s#0-9,/-]*cr[\s#0-9,/-]*$') { return '미분류' }   # "CR" alone is composite resin, not a crown (Q8)
    if ($R.Crown.IsMatch($t) -or $R.CrownK.IsMatch($k)) { return '단일프렙' }
    if ($R.Inlay.IsMatch($t) -or $R.InlayK.IsMatch($k)) { return '미분류' }
    if ($R.Frame.IsMatch($t) -or $R.FrameK.IsMatch($k)) { return 'RPD' }
    if (($R.Step.IsMatch($t) -or $R.StepK.IsMatch($k)) -and $R.Tooth.IsMatch($t)) { return '단일프렙' }
    '미분류'
}

# 7 lines in screen order (0 included): { Category; Count; Patients } over the rows of the groups of Group-CaseRows.
# A row counts under its own category (plan + memo); rows without one (older callers) use their group's category.
function Get-CaseCategorySummary($Groups) {
    $cnt = @{}; $pts = @{}
    foreach ($c in $script:CaseCategories) { $cnt[$c] = 0; $pts[$c] = @{} }
    foreach ($g in @($Groups | Where-Object { $_ })) {
        foreach ($r in @($g.Rows)) {
            $c = if ($r.PSObject.Properties['RowCategory']) { [string]$r.RowCategory } else { [string]$g.Category }
            if (-not $cnt.ContainsKey($c)) { continue }
            $cnt[$c]++; $pts[$c][(Get-CasePatientKey $r)] = $true
        }
    }
    foreach ($c in $script:CaseCategories) { [pscustomobject]@{ Category = $c; Count = $cnt[$c]; Patients = $pts[$c].Count } }
}
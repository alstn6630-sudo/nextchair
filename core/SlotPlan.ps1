# SlotPlan.ps1 - pure helpers for the main screen (doctor pick -> conditions -> timetable). No I/O.
# Needs Test-Holiday (core\Core.ps1) and Get-RangeEnd (io\Config.ps1).

function Get-SlotWhenLabels { @('1주', '2주', '3주', '1개월', '2개월', '3개월', '6개월') }

function Test-SlotWorkday([datetime]$Day, $Cfg) {
    $dow = [int]$Day.DayOfWeek
    $inWeek = ($Cfg.Weekdays -contains $dow) -or ($dow -eq 0 -and $Cfg.Weekdays -contains 7)
    [bool]($inWeek -and -not (Test-Holiday $Day.Date $Cfg))
}

# 'N주' -> +7N days, 'N개월' -> +N months (.NET clamps month end), unknown -> 1개월. Then forward to a workday.
function Get-SlotTargetStart([datetime]$Today, [string]$When, $Cfg) {
    $base = $Today.Date
    $m = [regex]::Match([string]$When, '^\s*(\d+)\s*(주|개월)\s*$')
    $target = if (-not $m.Success) { $base.AddMonths(1) }
              elseif ($m.Groups[2].Value -eq '주') { $base.AddDays(7 * [int]$m.Groups[1].Value) }
              else { $base.AddMonths([int]$m.Groups[1].Value) }
    $guard = 0
    while (-not (Test-SlotWorkday $target $Cfg) -and $guard -lt 400) { $target = $target.AddDays(1); $guard++ }
    $target
}

# Moves |Delta| workdays in the sign direction (weekends/holidays skipped). Delta 0 returns the date as is.
function Step-SlotStart([datetime]$Start, [int]$Delta, $Cfg) {
    $d = $Start.Date
    if ($Delta -eq 0) { return $d }
    $dir = if ($Delta -gt 0) { 1 } else { -1 }
    $left = [math]::Abs($Delta); $guard = 0
    while ($left -gt 0 -and $guard -lt 4000) {
        $d = $d.AddDays($dir); $guard++
        if (Test-SlotWorkday $d $Cfg) { $left-- }
    }
    $d
}

function Get-SlotDayName([datetime]$Day) {
    ([Globalization.CultureInfo]::GetCultureInfo('ko-KR')).DateTimeFormat.GetAbbreviatedDayName($Day.DayOfWeek)
}

# '2027-03-08(월) ~ 03-12(금)'; end keeps the year only when it differs.
function Format-SlotReadRange([datetime]$Start, $Cfg) {
    $s0 = $Start.Date
    $e0 = Get-RangeEnd $s0 $Cfg
    $ef = if ($e0.Year -eq $s0.Year) { 'MM-dd' } else { 'yyyy-MM-dd' }
    '{0}({1}) ~ {2}({3})' -f $s0.ToString('yyyy-MM-dd'), (Get-SlotDayName $s0), $e0.ToString($ef), (Get-SlotDayName $e0)
}

# '03/08(월)~03/12(금)': the short form for a narrow summary line.
function Format-SlotReadRangeShort([datetime]$Start, $Cfg) {
    $s0 = $Start.Date; $e0 = Get-RangeEnd $s0 $Cfg
    '{0}({1})~{2}({3})' -f $s0.ToString('MM\/dd'), (Get-SlotDayName $s0), $e0.ToString('MM\/dd'), (Get-SlotDayName $e0)
}

# $Source: the Excel file name(s) of a file lookup (then no doctor is named). $MaxChars > 0: when the full line is longer, the short date range is used,
# and if it is still too long the doctor name is cut with '…'.
function Format-SlotSummary([string]$Doctor, [string]$Treatment, [int]$Minutes, [datetime]$Start, $Cfg, [string]$Source = '', [int]$MaxChars = 0) {
    $who = if ($Source) { "엑셀 파일: $Source" } else { "$Doctor 선생님" }
    $mid = if ([string]::IsNullOrWhiteSpace($Treatment)) { "${Minutes}분" } else { "$($Treatment.Trim()) ${Minutes}분" }
    $full = (@($who, $mid, (Format-SlotReadRange $Start $Cfg)) -join ' · ')
    if ($MaxChars -le 0 -or $full.Length -le $MaxChars) { return $full }
    $tail = ' · ' + $mid + ' · ' + (Format-SlotReadRangeShort $Start $Cfg)
    $short = $who + $tail
    if ($short.Length -le $MaxChars) { return $short }
    if ($Source) { $suffix = ''; $name = $Source; $pre = '엑셀 파일: ' } else { $suffix = ' 선생님'; $name = $Doctor; $pre = '' }
    $room = $MaxChars - ($pre + $suffix + $tail).Length
    if ($room -lt 2) { $room = 2 }
    if ($name.Length -gt $room) { $name = $name.Substring(0, $room - 1) + '…' }
    $pre + $name + $suffix + $tail
}

# ---- Treatment / doctor choices (R2, R3) ----

# File items plus a fixed '직접 입력' at the end (never stored in the file).
function Get-TreatmentChoices($Items) {
    $out = @(@($Items) | Where-Object { $null -ne $_ })
    $out += [pscustomobject]@{ Name = '직접 입력'; Minutes = $null }
    , $out
}

# Minutes for the chosen treatment; '직접 입력' or an unknown name keeps the current value.
function Get-TreatmentMinutes($Choices, [string]$Name, [int]$Current) {
    foreach ($c in @($Choices)) {
        if ($c -and $c.Name -eq $Name -and $null -ne $c.Minutes) { return [int]$c.Minutes }
    }
    $Current
}

# Screen 1 list: the shared resident list (io\Config.ps1 Get-ResidentRows), same order as the case tab. Pinned = the PC owner (cannot be removed).
# An owner without a name yet is not listed. Returns the array itself (no @(): it would nest).
function Get-DoctorChoices($Cfg) {
    $out = @(@(Get-ResidentRows $Cfg) | Where-Object { $_.Name -ne '' } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Label = $_.Name; Pinned = [bool]$_.Owner } })
    , $out
}
# ---- Reread decision (R9) ----
# $Last is App.ps1's $script:Last: Start, End, At (null = from a file), Done (hashtable while reading; null = all read), Doctor.
# True when the EMR must be read again; false when the result in memory can simply be redrawn.
function Test-SlotNeedsRead($Last, [string]$Doctor, [datetime]$Start, [datetime]$Now, $Cfg) {
    if ($null -eq $Last) { return $true }
    if (-not $Last.PSObject.Properties['Doctor'] -or [string]$Last.Doctor -ne $Doctor) { return $true }
    if ($null -eq $Last.Start -or ([datetime]$Last.Start).Date -ne $Start.Date) { return $true }
    if ($null -eq $Last.At -or ($Now - [datetime]$Last.At).TotalMinutes -ge 10) { return $true }
    if ($null -ne $Last.Done) {
        for ($d = ([datetime]$Last.Start).Date; $d -le ([datetime]$Last.End).Date; $d = $d.AddDays(1)) {
            if ((Test-SlotWorkday $d $Cfg) -and -not $Last.Done.ContainsKey($d.ToString('yyyy-MM-dd'))) { return $true }
        }
    }
    $false
}

# ---- EMR signed-in user (R15) ----
# The EMR main window title starts with the signed-in user: '가상의사  [REAL] 가상 치과병원 - [외래예약리스트]' -> '가상의사'.
function Get-EmrSignedInUser([string]$Title) {
    $m = [regex]::Match([string]$Title, '^(\S+)\s+\[')
    if ($m.Success) { $m.Groups[1].Value } else { '' }
}

# Warning text when the EMR is signed in as someone other than the PC owner; '' otherwise (no owner, no EMR, same user).
function Get-EmrUserMismatch([string]$Owner, [string[]]$Titles) {
    $o = ([string]$Owner) -replace '\s', ''
    if ($o -eq '') { return '' }
    foreach ($t in @($Titles)) {
        $who = Get-EmrSignedInUser $t
        if ($who -ne '' -and $who -ne $o) { return "EMR이 '$who' 계정으로 로그인돼 있습니다. 내 이름($o)과 다릅니다. 그대로 조회하면 이 계정으로 보이는 일정을 읽습니다." }
    }
    ''
}

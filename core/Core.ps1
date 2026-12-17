# Core.ps1 - pure logic (no I/O). Intervals are [pscustomobject]@{Start;End} half-open [Start,End).

function New-Interval([datetime]$Start, [datetime]$End) {
    [pscustomobject]@{ Start = $Start; End = $End }
}

# Text fields are optional, untyped (a [string] would turn $null into ''), memory only, and never used in free-time calculation.
function New-Busy([datetime]$Start, [datetime]$End, [string]$Kind = 'busy', $Name = $null, $PtNo = $null, $Plan = $null, $Memo = $null, $Label = $null, $Clinic = $null) {
    [pscustomobject]@{ Start = $Start; End = $End; Kind = $Kind; Name = $Name; PtNo = $PtNo; Plan = $Plan; Memo = $Memo; Label = $Label; Clinic = $Clinic }
}

# The reservation list writes an implant-center booking as "이름 / IM". 'IM' = implant center, 'PR' = prosthodontics (everything else).
$script:ClinicTagPattern = '(?i)\s*[/／]\s*[I1l|]M\s*$'
function Get-ApptClinic($Block) {   # the 진료과 column ("IM" implant center, "PR" prosthodontics) wins; the " / IM" name tag is only a fallback
    if ($Block) {
        $c = ("$($Block.Clinic)" -replace '[^A-Za-z0-9|]', '')
        if ($c -match "^[I1l|]M$") { return "IM" }
        if ($c -match "^PR$") { return "PR" }
        if ("$($Block.Name)" -match $script:ClinicTagPattern) { return "IM" }
    }
    "PR"
}
function Get-ApptDisplayName($Block) { if ($null -eq $Block -or $null -eq $Block.Name) { return $null }; ("$($Block.Name)" -replace $script:ClinicTagPattern, '').Trim() }
# Sorted, overlapping/touching intervals merged. Zero/negative-length intervals dropped.
function Merge-Intervals($Intervals) {
    $list = @($Intervals | Where-Object { $_.End -gt $_.Start } | Sort-Object Start)
    $out = New-Object System.Collections.ArrayList
    foreach ($i in $list) {
        if ($out.Count -gt 0 -and $i.Start -le $out[$out.Count - 1].End) {
            if ($i.End -gt $out[$out.Count - 1].End) { $out[$out.Count - 1] = New-Interval $out[$out.Count - 1].Start $i.End }
        } else { [void]$out.Add((New-Interval $i.Start $i.End)) }
    }
    $out
}

# base minus busy, both lists of intervals. Result: free intervals.
function Subtract-Intervals($Base, $Busy) {
    $busyM = @(Merge-Intervals $Busy)
    $out = New-Object System.Collections.ArrayList
    foreach ($b in @($Base)) {
        $cur = $b.Start
        foreach ($x in $busyM) {
            if ($x.End -le $cur) { continue }
            if ($x.Start -ge $b.End) { break }
            if ($x.Start -gt $cur) { [void]$out.Add((New-Interval $cur $x.Start)) }
            if ($x.End -gt $cur) { $cur = $x.End }
        }
        if ($cur -lt $b.End) { [void]$out.Add((New-Interval $cur $b.End)) }
    }
    $out
}

# Grid rule: first start on the next :00/:30 (grid minutes) at or after free.Start, then step by duration while it fits.
function Get-GridCandidates($Free, [timespan]$Duration, [int]$Grid = 30) {
    $out = New-Object System.Collections.ArrayList
    if ($Duration.TotalMinutes -le 0 -or $Grid -le 0) { return }
    $m = ($Free.Start - $Free.Start.Date).TotalMinutes
    $t = $Free.Start.Date.AddMinutes([math]::Ceiling($m / $Grid) * $Grid)
    while ($t + $Duration -le $Free.End) {
        [void]$out.Add((New-Interval $t ($t + $Duration)))
        $t = $t + $Duration
    }
    $out
}

# Default candidate rule: start at free.Start, step by duration while it fits.
function Get-AnchoredCandidates($Free, [timespan]$Duration) {
    $out = New-Object System.Collections.ArrayList
    if ($Duration.TotalMinutes -le 0) { return }
    $t = $Free.Start
    while ($t + $Duration -le $Free.End) {
        [void]$out.Add((New-Interval $t ($t + $Duration)))
        $t = $t + $Duration
    }
    $out
}

# Config: Work = array of @('HH:mm','HH:mm') blocks, Weekdays = array of [DayOfWeek] ints (1..5)
function Test-Holiday([datetime]$Day, $Cfg) {
    $key = $Day.ToString('yyyy-MM-dd')
    if ($Cfg.HolidayRemove -and ($Cfg.HolidayRemove -contains $key)) { return $false }
    if ($Cfg.HolidayAdd -and ($Cfg.HolidayAdd -contains $key)) { return $true }
    return [bool]($Cfg.Holidays -and ($Cfg.Holidays -contains $key))
}

# Start of the afternoon: the first work block that starts at or after 12:00; 12:00 when there is none (a single all-day block).
function Get-PmStart($Cfg) {
    foreach ($b in @($Cfg.Work)) { $t = [timespan]::Parse([string]$b[0]); if ($t -ge [timespan]::FromHours(12)) { return $t } }
    [timespan]::FromHours(12)
}

# The work block of a half day (0 = morning, 1 = afternoon) as @(start, end); with one block both halves are that block.
function Get-WorkHalf($Cfg, [int]$Half) {
    $w = @($Cfg.Work); $pm = Get-PmStart $Cfg
    $am = @($w | Where-Object { [timespan]::Parse([string]$_[0]) -lt $pm })
    $pmb = @($w | Where-Object { [timespan]::Parse([string]$_[0]) -ge $pm })
    if ($Half -eq 1) { if ($pmb.Count) { return $pmb[0] } else { return $w[-1] } }
    if ($am.Count) { return $am[0] } else { return $w[0] }
}

# Returns @{ Intervals=...; Reason=<null|'weekend'|'holiday'> }
function Get-WorkingIntervals([datetime]$Day, $Cfg) {
    $d = $Day.Date
    if ($Cfg.Weekdays -notcontains [int]$d.DayOfWeek) { return @{ Intervals = @(); Reason = 'weekend' } }
    if (Test-Holiday $d $Cfg) { return @{ Intervals = @(); Reason = 'holiday' } }
    $iv = foreach ($blk in $Cfg.Work) {
        New-Interval ($d + [timespan]::Parse($blk[0])) ($d + [timespan]::Parse($blk[1]))
    }
    @{ Intervals = @($iv); Reason = $null }
}

# Main: returns ordered list of @{ Date; Reason; Candidates } for [StartDay, StartDay+Days).
# Rule: scriptblock { param($free,$dur) ... } - swappable candidate rule.
function Find-Slots([datetime]$StartDay, [int]$Days, [timespan]$Duration, $Busy, $Cfg, [scriptblock]$Rule = $null) {
    if (-not $Rule) {
        $g = if ($Cfg.PSObject.Properties['SlotGrid']) { [int]$Cfg.SlotGrid } else { 0 }
        $Rule = if ($g -gt 0) { { param($f, $d) Get-GridCandidates $f $d $g }.GetNewClosure() } else { { param($f, $d) Get-AnchoredCandidates $f $d } }
    }
    $now = Get-Date
    $res = New-Object System.Collections.ArrayList
    for ($n = 0; $n -lt $Days; $n++) {
        $day = $StartDay.Date.AddDays($n)
        $w = Get-WorkingIntervals $day $Cfg
        $reason = $w.Reason
        $cands = @(); $free = @()
        if ($w.Intervals.Count -gt 0) {
            $dayBusy = @($Busy | Where-Object { $_.End -gt $day -and $_.Start -lt $day.AddDays(1) })
            $free = @(Subtract-Intervals $w.Intervals @($dayBusy | ForEach-Object { New-Interval $_.Start $_.End }))
            foreach ($f in $free) { $cands += @(& $Rule $f $Duration) }
            $cands = @($cands | Where-Object { $_.Start -ge $now })   # never offer times already past
            if ($cands.Count -eq 0) {
                if (@($dayBusy | Where-Object { $_.Kind -eq 'closed' -and $_.Start -le $w.Intervals[0].Start -and $_.End -ge $w.Intervals[-1].End }).Count -gt 0) { $reason = 'closed' }
                else { $reason = 'full' }
            }
        }
        [void]$res.Add([pscustomobject]@{ Date = $day; Reason = $reason; Candidates = @($cands); Free = @($free) })
    }
    $res
}


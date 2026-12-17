# AvailList.ps1 - the "가능한 시간" list: every free gap that fits the visit, built from Find-Slots output. Pure functions, no I/O.

function Get-AvailEmptyText { '이 기간에 가능한 시간이 없습니다' }

# $DayResults: Find-Slots output (Date, Reason, Free, Candidates). $Half: 0 all, 1 morning only, 2 afternoon only (same meaning as the timetable).
# $Pending: yyyy-MM-dd keys of days still being read (no items for them). -> items { Date; Start; End; Minutes; Starts } sorted by date, then time.
# Starts = the existing Candidates inside the gap (first start at the gap start, step = visit length) that are not already past ($Now).
function Get-AvailItems($DayResults, [int]$Minutes, [datetime]$Now, [int]$Half, $Cfg, $Pending = @{}) {
    $items = New-Object System.Collections.ArrayList
    if ($null -eq $DayResults) { return @() }
    $pm0 = (Get-PmStart $Cfg); $am1 = [timespan](Get-WorkHalf $Cfg 0)[1]
    foreach ($day in @($DayResults)) {
        if ($null -eq $day -or $day.Reason -in 'weekend', 'holiday', 'closed') { continue }
        if ($Pending -and $Pending.ContainsKey($day.Date.ToString('yyyy-MM-dd'))) { continue }
        foreach ($f in @($day.Free | Where-Object { $_ })) {
            if (($Half -eq 1 -and $f.Start.TimeOfDay -ge $pm0) -or ($Half -eq 2 -and $f.End.TimeOfDay -le $am1)) { continue }
            if ($f.End -le $Now) { continue }
            $st = @(@($day.Candidates | Where-Object { $_ -and $_.Start -ge $f.Start -and $_.Start -lt $f.End -and $_.Start -ge $Now }) | ForEach-Object { $_.Start })
            if ($st.Count -eq 0) { continue }
            [void]$items.Add([pscustomobject]@{ Date = $day.Date.Date; Start = $f.Start; End = $f.End; Minutes = [int]($f.End - $f.Start).TotalMinutes; Starts = [datetime[]]$st })
        }
    }
    @($items | Sort-Object @{ Expression = { $_.Date.Ticks } }, @{ Expression = { $_.Start.Ticks } })
}

function Format-AvailLength([int]$Minutes) {
    if ($Minutes -ge 60) { $h = [math]::Floor($Minutes / 60); $m = $Minutes % 60; if ($m -eq 0) { return "${h}시간" } else { return "${h}시간 ${m}분" } }
    "${Minutes}분"
}

# 12/17(목) 09:00~12:30  3시간 30분
function Format-AvailItem($Item) {
    $ko = [System.Globalization.CultureInfo]::GetCultureInfo('ko-KR')
    '{0}({1}) {2}~{3}  {4}' -f $Item.Date.ToString('MM\/dd'), $Item.Date.ToString('ddd', $ko), $Item.Start.ToString('HH:mm'), $Item.End.ToString('HH:mm'), (Format-AvailLength $Item.Minutes)
}

function Format-AvailStarts($Item, [int]$Minutes) {
    "이 안에서 ${Minutes}분 진료 시작 가능: " + ((@($Item.Starts) | ForEach-Object { $_.ToString('HH:mm') }) -join ', ')
}
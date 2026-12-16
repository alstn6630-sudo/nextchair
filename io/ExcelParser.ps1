# ExcelParser.ps1 - export file -> BusyBlock list. Reads ONLY mapped date/time/kind columns (identity columns are excluded).
# Format detected by file signature: PK=xlsx, D0CF=xls (both via Excel COM, macros disabled), '<'=HTML table, else delimited text.
# Safety rule: when the file cannot be understood, return Error (never silently "everything is free").

function Read-SheetRows([string]$Path) {
    $b = New-Object byte[] 8
    $fs = [System.IO.File]::OpenRead($Path); try { [void]$fs.Read($b, 0, 8) } finally { $fs.Dispose() }
    if (($b[0] -eq 0x50 -and $b[1] -eq 0x4B) -or ($b[0] -eq 0xD0 -and $b[1] -eq 0xCF)) { return , @(Read-RowsViaExcel $Path) }
    $raw = [System.IO.File]::ReadAllBytes($Path)
    $text = if ($raw.Length -ge 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB) { [System.Text.Encoding]::UTF8.GetString($raw) } else {
        $u = [System.Text.Encoding]::UTF8.GetString($raw); if ($u.Contains([string][char]0xFFFD)) { [System.Text.Encoding]::GetEncoding(949).GetString($raw) } else { $u } }
    if ($text.TrimStart().StartsWith('<')) { return , @(Read-RowsFromHtml $text) }
    return , @(Read-RowsFromDelimited $text)
}

function Read-RowsViaExcel([string]$Path) {
    $xl = New-Object -ComObject Excel.Application
    $xl.Visible = $false; $xl.DisplayAlerts = $false; $xl.AutomationSecurity = 3   # msoAutomationSecurityForceDisable: no macros
    $wb = $null
    try {
        $wb = $xl.Workbooks.Open($Path, 0, $true)   # read-only, no link update
        $v = $wb.Worksheets.Item(1).UsedRange.Value2
        $rows = New-Object System.Collections.ArrayList
        if ($v -is [array]) {
            for ($r = 1; $r -le $v.GetLength(0); $r++) {
                $row = @(); for ($c = 1; $c -le $v.GetLength(1); $c++) { $row += $v[$r, $c] }
                [void]$rows.Add($row)
            }
        }
        $rows
    } finally {
        if ($wb) { $wb.Close($false); [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wb) }
        $xl.Quit(); [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($xl)
    }
}

function Read-RowsFromHtml([string]$Html) {
    $rows = New-Object System.Collections.ArrayList
    foreach ($tr in [regex]::Matches($Html, '(?is)<tr[^>]*>(.*?)</tr>')) {
        $cells = @(); foreach ($td in [regex]::Matches($tr.Groups[1].Value, '(?is)<t[dh][^>]*>(.*?)</t[dh]>')) {
            $txt = [regex]::Replace($td.Groups[1].Value, '(?s)<[^>]+>', ' ')
            $cells += ([System.Net.WebUtility]::HtmlDecode($txt).Trim() -replace '\s+', ' ')
        }
        if ($cells.Count) { [void]$rows.Add($cells) }
    }
    $rows
}

function Read-RowsFromDelimited([string]$Text) {
    $lines = @($Text -split "`r?`n" | Where-Object { $_.Trim() })
    if (-not $lines) { return }
    $d = if (($lines[0] -split "`t").Count -gt ($lines[0] -split ',').Count) { "`t" } else { ',' }
    $re = [regex]::new([regex]::Escape($d) + '(?=(?:[^"]*"[^"]*")*[^"]*$)')   # split on delimiter outside quotes
    foreach ($l in $lines) { , @($re.Split($l) | ForEach-Object { $_.Trim().Trim('"').Trim() }) }
}

function Convert-CellToDate($v, $Ref = $null) {
    if ($null -eq $v -or "$v" -eq '') { return $null }
    if ($v -is [double]) { if ($v -ge 20000) { return [datetime]::FromOADate($v).Date } else { return $null } }
    if ($v -is [datetime]) { return $v.Date }
    $s = "$v".Trim()
    $m = [regex]::Match($s, '(\d{4})\s*[-./년]\s*(\d{1,2})\s*[-./월]\s*(\d{1,2})')
    if ($m.Success) { try { return [datetime]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value) } catch { return $null } }
    $m = [regex]::Match($s, '^(\d{4})(\d{2})(\d{2})$')
    if ($m.Success) { try { return [datetime]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value) } catch { return $null } }
    $m = [regex]::Match($s, '^(\d{1,2})\s*[/.월-]\s*(\d{1,2})\s*(일)?\s*(\(.\))?$')   # year-less: 01/05(화), 1월 5일
    if ($m.Success -and $Ref) {
        $best = $null
        foreach ($y in ($Ref.Year - 1), $Ref.Year, ($Ref.Year + 1)) {
            try { $c = [datetime]::new($y, [int]$m.Groups[1].Value, [int]$m.Groups[2].Value) } catch { continue }
            if ($null -eq $best -or [math]::Abs(($c - $Ref).TotalDays) -lt [math]::Abs(($best - $Ref).TotalDays)) { $best = $c }
        }
        return $best
    }
    return $null
}

# Returns @(start,end) timespans ($null end if single time) or $null. am/pm carries over to the 2nd time.
function Convert-CellToTimes($v) {
    if ($null -eq $v -or "$v" -eq '') { return $null }
    if ($v -is [double]) { return @([timespan]::FromDays($v - [math]::Floor($v)), $null) }
    if ($v -is [datetime]) { return @($v.TimeOfDay, $null) }
    $ts = @(); $prevAp = ''
    foreach ($m in [regex]::Matches("$v", '(오전|오후|AM|PM|am|pm)?\s*(\d{1,2})\s*:\s*(\d{2})')) {
        $h = [int]$m.Groups[2].Value; $mi = [int]$m.Groups[3].Value; $ap = $m.Groups[1].Value
        $explicit = [bool]$ap
        if (-not $ap) { $ap = $prevAp }
        if ($ap -match '오후|PM|pm' -and $h -lt 12) { $h += 12 }
        if ($ap -match '오전|AM|am' -and $h -eq 12) { $h = 0 }
        $t = [timespan]::new($h, $mi, 0)
        if ($ts.Count -ge 1 -and -not $explicit -and $t -le $ts[0] -and $h -lt 12) { $t = $t + [timespan]::FromHours(12) }   # '2:00~6:00' after pm start
        $ts += $t; if ($ap) { $prevAp = $ap }
    }
    if ($ts.Count -eq 0) { $m = [regex]::Match("$v".Trim(), '^(\d{2})(\d{2})$'); if ($m.Success) { $ts += [timespan]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, 0) } }
    if ($ts.Count -eq 0) { return $null }
    if ($ts.Count -ge 2) { return @($ts[0], $ts[1]) } else { return @($ts[0], $null) }
}

function Get-NormHeader($h) { ("$h" -replace '\s', '') }
function Test-ExcludedHeader($h, $Map) { $n = Get-NormHeader $h; foreach ($x in @($Map.excludeLike)) { if ($n -and $x -and $n -like "*$x*") { return $true } } return $false }

# All matching column indexes for the given names, best match first: exact name, then contains (never an excluded header).
function Find-ColumnIndexes($Header, $Names, $Map) {
    $found = New-Object System.Collections.ArrayList
    foreach ($n in @($Names)) {
        $key = Get-NormHeader $n
        for ($i = 0; $i -lt $Header.Count; $i++) { if ((Get-NormHeader $Header[$i]) -eq $key -and -not $found.Contains($i)) { [void]$found.Add($i) } }
    }
    foreach ($n in @($Names)) {
        $key = Get-NormHeader $n
        for ($i = 0; $i -lt $Header.Count; $i++) {
            $h = Get-NormHeader $Header[$i]
            if ($h -and $h -like "*$key*" -and -not (Test-ExcludedHeader $Header[$i] $Map) -and -not $found.Contains($i)) { [void]$found.Add($i) }
        }
    }
    , @($found)
}
function Find-ColumnIndex($Header, $Names, $Map) { $all = @((Find-ColumnIndexes $Header $Names $Map)[0]); if ($all.Count -eq 0 -or $null -eq $all[0]) { -1 } else { [int]$all[0] } }

# Weekly grid export (measured on the real EMR): header = '진료시간' + one 'yyyy-MM-dd (요일)' column per day;
# rows = appointments stacked under an hour label ('09시'); cell line 1 = 'NN분 (주)<doctor>'. The start MINUTE is not in the file,
# so an hour block that holds any appointment of the doctor is treated as busy for the WHOLE hour (extended when the booked
# length is longer than an hour). Safe side: never offers a time that may collide; may hide a free half hour.
function Test-WeekGrid($Rows) {
    $Rows = @($Rows); if ($Rows.Count -lt 2) { return $false }
    $h = @($Rows[0]); if ("$($h[0])" -notmatch '진료시간') { return $false }
    for ($c = 1; $c -lt $h.Count; $c++) { if (Convert-CellToDate $h[$c]) { return $true } }
    return $false
}
function ConvertFrom-WeekGrid($Rows, $Map) {
    $Rows = @($Rows); $hdr = @($Rows[0]); $doctor = [string]$Map.doctorName
    $blocks = New-Object System.Collections.ArrayList; $hour = -1; $cells = 0; $skipped = 0; $cuts = @{}
    for ($r = 1; $r -lt $Rows.Count; $r++) {
        $row = @($Rows[$r]); $lbl = "$($row[0])".Trim()
        if ($lbl) { $hm = [regex]::Match($lbl, '^(\d{1,2})\s*시'); $hour = if ($hm.Success) { [int]$hm.Groups[1].Value } else { -1 } }
        for ($c = 1; $c -lt $row.Count -and $c -lt $hdr.Count; $c++) {
            $txt = "$($row[$c])"; if (-not $txt.Trim()) { continue }
            $date = Convert-CellToDate $hdr[$c]; if (-not $date -or $hour -lt 0) { $skipped++; continue }
            $m = [regex]::Match(($txt -split "`r?`n")[0], '^\s*(\d+)\s*분\s*\(([^)]*)\)\s*(\S+)')
            if (-not $m.Success) { $skipped++; continue }
            $isMine = ($doctor -and $m.Groups[3].Value -eq $doctor)
            $closed = @($Map.closedKeywords | Where-Object { $_ -and $txt -like "*$_*" }).Count -gt 0
            if (-not $isMine) { continue }   # other doctors' appointments do not block my time
            if (@($Map.cancelKeywords | Where-Object { $_ -and $txt -like "*$_*" }).Count -gt 0) { continue }
            $cells++
            $len = [math]::Max(60, [int]$m.Groups[1].Value)
            $s = $date.AddHours($hour); $e = $s.AddMinutes($len)
            $k = $s.ToString('s'); if (-not $cuts.ContainsKey($k) -or $cuts[$k].End -lt $e) { $cuts[$k] = [pscustomobject]@{ Start = $s; End = $e; Kind = $(if ($closed) { 'closed' } else { 'appt' }) } }
        }
    }
    foreach ($b in ($cuts.Values | Sort-Object Start)) { [void]$blocks.Add((New-Busy $b.Start $b.End $b.Kind)) }
    $dates = @($blocks | ForEach-Object { $_.Start.Date })
    $span = @(1..[math]::Max(1, $hdr.Count - 1) | ForEach-Object { if ($_ -lt $hdr.Count) { Convert-CellToDate $hdr[$_] } } | Where-Object { $_ })
    @{ Blocks = @($blocks); Skipped = $skipped; Estimated = 0; DataRows = $cells; Error = $null; Mode = 'hourblock'
       MinDate = $(if ($span.Count) { ($span | Measure-Object -Minimum).Minimum } else { $null }); MaxDate = $(if ($span.Count) { ($span | Measure-Object -Maximum).Maximum } else { $null }) }
}

# Returns @{ Blocks; Skipped; Estimated; DataRows; MinDate; MaxDate; Error }
function ConvertTo-BusyBlocks($Rows, $Map, $RefDate = $null) {
    $Rows = @($Rows)
    if (Test-WeekGrid $Rows) {
        if (-not $Map.doctorName) { return @{ Blocks = @(); Skipped = 0; Estimated = 0; DataRows = 0; MinDate = $null; MaxDate = $null; Error = '처음 설정에서 내 이름을 입력하세요.' } }
        return (ConvertFrom-WeekGrid $Rows $Map)
    }
    $fail = { param($m) @{ Blocks = @(); Skipped = 0; Estimated = 0; DataRows = 0; MinDate = $null; MaxDate = $null; Error = $m } }
    $hdrIdx = -1
    for ($i = 0; $i -lt [math]::Min(15, $Rows.Count); $i++) {   # header row must have BOTH a date and a time column
        if ((Find-ColumnIndex $Rows[$i] $Map.start $Map) -ge 0 -and (Find-ColumnIndex $Rows[$i] $Map.date $Map) -ge 0) { $hdrIdx = $i; break }
    }
    if ($hdrIdx -lt 0) {
        for ($i = 0; $i -lt [math]::Min(15, $Rows.Count); $i++) { if ((Find-ColumnIndex $Rows[$i] $Map.start $Map) -ge 0) { $hdrIdx = $i; break } }
    }
    if ($hdrIdx -lt 0) { return (& $fail 'date/time columns not found (check config/columns.json)') }
    $h = $Rows[$hdrIdx]
    $cDate = Find-ColumnIndex $h $Map.date $Map; $cStart = Find-ColumnIndex $h $Map.start $Map
    $cEnd = Find-ColumnIndex $h $Map.end $Map
    $cKinds = @((Find-ColumnIndexes $h $Map.kind $Map)[0] | Where-Object { $null -ne $_ -and $_ -ne $cStart -and $_ -ne $cDate })
    $blocks = New-Object System.Collections.ArrayList; $skipped = 0; $est = 0; $data = 0; $lastDate = $null
    for ($r = $hdrIdx + 1; $r -lt $Rows.Count; $r++) {
        $row = @($Rows[$r])
        if (-not (($row -join '').Trim())) { continue }
        $data++
        $cell = { param($c) if ($c -ge 0 -and $c -lt $row.Count) { $row[$c] } else { $null } }
        $rawDate = & $cell $cDate
        $date = Convert-CellToDate $rawDate $RefDate
        if (-not $date -and ($null -eq $rawDate -or "$rawDate".Trim() -eq '')) { $date = Convert-CellToDate (& $cell $cStart) $RefDate; if (-not $date) { $date = $lastDate } }   # carry over ONLY for empty (merged) cells
        if ($date) { $lastDate = $date }
        $kindTxt = ($cKinds | ForEach-Object { "$(& $cell $_)" }) -join ' '
        if (@($Map.cancelKeywords | Where-Object { $_ -and $kindTxt -like "*$_*" }).Count -gt 0) { continue }   # cancelled / no-show rows do not block time
        $isClosed = @($Map.closedKeywords | Where-Object { $_ -and $kindTxt -like "*$_*" }).Count -gt 0
        if (-not $date) { $skipped++; continue }
        $t = Convert-CellToTimes (& $cell $cStart)
        if ($t -and $null -eq $t[1] -and $cEnd -ge 0) { $e = Convert-CellToTimes (& $cell $cEnd); if ($e) { $t = @($t[0], $e[0]) } }
        if (-not $t) { if ($isClosed) { [void]$blocks.Add((New-Busy $date $date.AddDays(1) 'closed')) } else { $skipped++ }; continue }
        $s = $date + $t[0]
        if ($null -ne $t[1]) { $e2 = $date + $t[1] } else { $e2 = $s.AddMinutes([int]$Map.defaultMinutes); $est++ }
        if ($e2 -le $s) { $skipped++; continue }
        [void]$blocks.Add((New-Busy $s $e2 $(if ($isClosed) { 'closed' } else { 'appt' })))
    }
    $dates = @($blocks | ForEach-Object { $_.Start.Date })
    $res = @{ Blocks = @($blocks); Skipped = $skipped; Estimated = $est; DataRows = $data; Error = $null
              MinDate = $(if ($dates.Count) { ($dates | Measure-Object -Minimum).Minimum } else { $null }); MaxDate = $(if ($dates.Count) { ($dates | Measure-Object -Maximum).Maximum } else { $null }) }
    if ($data -gt 0 -and ($blocks.Count -eq 0 -or $skipped -gt 0.3 * $data)) { $res.Error = "too many rows could not be read ($skipped of $data) - check config/columns.json" }
    $res
}

function Import-ColumnMap([string]$Root) {
    Get-Content (Join-Path $Root 'config\columns.json') -Raw -Encoding UTF8 | ConvertFrom-Json
}

# Returns a copy of the column map with the PC owner's name set (week-grid Excel exports are filtered by it).
function Set-ColumnMapOwner($Map, [string]$Name) {
    $c = $Map.PSObject.Copy(); $c | Add-Member -NotePropertyName doctorName -NotePropertyValue ([string]$Name).Trim() -Force; $c
}

function Read-ScheduleFile([string]$Path, $Map, $RefDate = $null) {
    $rows = @(Read-SheetRows $Path)[0]
    ConvertTo-BusyBlocks $rows $Map $RefDate
}

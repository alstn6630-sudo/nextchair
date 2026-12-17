# CaseStore.ps1 - the case tally data files. THE ONLY place that writes patient fields (number, name, plan) to disk.
# The user decided (2026-12-07) to keep patient number and name unencrypted in <Root>\data. Nothing here logs or copies them.
# Files are append-only TSV (UTF-8, BOM + header once). A day counts only after its stamp line in case_days.tsv,
# so a crash between the two appends leaves unstamped case lines that are ignored.
#   cases.tsv:     Doctor Date Time PtNo Name Plan ReadAt Memo   (older files have 7 columns, no Memo; both are read)
#   case_days.tsv: Doctor Date Status Rows ReadAt      Status: done|empty|failed|provisional|reset

$script:CaseCasesHeaderOld = "Doctor`tDate`tTime`tPtNo`tName`tPlan`tReadAt"
$script:CaseCasesHeader = "Doctor`tDate`tTime`tPtNo`tName`tPlan`tReadAt`tMemo"
$script:CaseDaysHeader = "Doctor`tDate`tStatus`tRows`tReadAt"
$script:CaseValidStatus = @('done', 'empty', 'provisional')
# 'memo-filled' is a marker, not a read: it keeps the day's status and only sets MemoFilled (cleared by the next real read)

function Get-CaseStorePath([string]$Root) {
    $dir = Join-Path $Root 'data'
    if (-not (Test-Path $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    [pscustomobject]@{ Dir = $dir; Cases = (Join-Path $dir 'cases.tsv'); Days = (Join-Path $dir 'case_days.tsv') }
}

# At app start: when cases.tsv is over 1 MB and more than 30% of one doctor's case lines no longer count, copy both files to data\backup and compress.
function Invoke-CaseStoreMaintenance([string]$Root) {
    $p = Get-CaseStorePath $Root
    if (-not (Test-Path -LiteralPath $p.Cases) -or (Get-Item -LiteralPath $p.Cases).Length -le 1MB) { return $false }
    $docs = @(Read-CaseLines $p.Days | Where-Object { $_ -ne $script:CaseDaysHeader } | ForEach-Object { ($_ -split "`t")[0] } | Select-Object -Unique)
    $worst = 0.0; foreach ($d in $docs) { $g = (Import-CaseStore $Root $d).Garbage; if ($g -gt $worst) { $worst = $g } }
    if ($worst -le 0.3) { return $false }
    $bk = [IO.Path]::Combine($p.Dir, 'backup'); New-Item -ItemType Directory -Force $bk | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Copy-Item -LiteralPath $p.Cases -Destination ([IO.Path]::Combine($bk, "cases.$stamp.tsv")) -Force
    Copy-Item -LiteralPath $p.Days -Destination ([IO.Path]::Combine($bk, "case_days.$stamp.tsv")) -Force
    Compress-CaseStore $Root
    $true
}

function ConvertTo-CaseField($Value) { ("$Value" -replace "[`t`r`n]", ' ').Trim() }

$script:CaseInv = [Globalization.CultureInfo]::InvariantCulture
$script:CaseStampFmt = 'yyyy-MM-ddTHH:mm:ss'

# Append-only handle: with AppendData rights every write lands at the current end, so two writers never overwrite each other.
function Open-CaseAppendStream([string]$Path) {
    New-Object IO.FileStream($Path, [IO.FileMode]::Append, [Security.AccessControl.FileSystemRights]::AppendData, [IO.FileShare]::ReadWrite, 4096, [IO.FileOptions]::None)
}

# Appends lines in one write; an empty file gets the BOM and the header first. Shared open; 3 retries.
function Write-CaseLines([string]$Path, [string]$Header, [string[]]$Lines) {
    for ($try = 0; $try -lt 4; $try++) {
        if ($try) { Start-Sleep -Milliseconds 200 }
        try {
            $fs = Open-CaseAppendStream $Path
            try {
                $sb = New-Object Text.StringBuilder
                if ($fs.Length -eq 0) { [void]$sb.Append([char]0xFEFF).Append($Header).Append("`r`n") }
                foreach ($l in $Lines) { [void]$sb.Append($l).Append("`r`n") }
                $bytes = (New-Object Text.UTF8Encoding $false).GetBytes($sb.ToString())
                $fs.Write($bytes, 0, $bytes.Length); $fs.Flush()
            } finally { $fs.Dispose() }
            return
        } catch {}
    }
    throw (New-EmrError 'store' 'Could not save the case data file.')
}

function ConvertTo-CaseStamp([datetime]$At) { $At.ToString($script:CaseStampFmt, $script:CaseInv) }
function ConvertFrom-CaseStamp([string]$S) { [datetime]::ParseExact($S, $script:CaseStampFmt, $script:CaseInv) }
function ConvertTo-CaseDateText([datetime]$D) { $D.ToString('yyyy-MM-dd', $script:CaseInv) }
function ConvertFrom-CaseDateText([string]$S) { [datetime]::ParseExact($S, 'yyyy-MM-dd', $script:CaseInv) }

function Read-CaseLines([string]$Path) {
    if (-not (Test-Path $Path)) { return @() }
    for ($try = 0; $try -lt 4; $try++) {
        if ($try) { Start-Sleep -Milliseconds 200 }
        try {
            $fs = New-Object IO.FileStream($Path, 'Open', 'Read', 'ReadWrite')
            try { $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8, $true); $txt = $sr.ReadToEnd() } finally { $fs.Dispose() }
            return @($txt -split "`r?`n" | Where-Object { $_ -ne '' })
        } catch {}
    }
    throw (New-EmrError 'store' 'Could not read the case data file.')
}

function Test-CaseDateText($s) { "$s" -match '^\d{4}-\d{2}-\d{2}$' }
function Test-CaseStampText($s) { "$s" -match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$' }

# Parses case_days.tsv for one doctor: per date the latest status, the failures since the last good/reset stamp,
# and the ReadAt of the latest done/empty/provisional stamp (the case lines that count).
function Get-CaseDayIndex($Lines, [string]$Doctor, [ref]$Bad) {
    $idx = @{}
    foreach ($l in $Lines) {
        if ($l -eq $script:CaseDaysHeader) { continue }
        $c = $l -split "`t"
        if ($c.Count -ne 5 -or -not (Test-CaseDateText $c[1]) -or -not (Test-CaseStampText $c[4]) -or $c[2] -notin 'done', 'empty', 'failed', 'provisional', 'reset', 'memo-filled') { $Bad.Value++; continue }
        if ($c[0] -ne $Doctor) { continue }
        $e = $idx[$c[1]]
        if (-not $e) { $e = [pscustomobject]@{ Status = $null; Fails = 0; ReadAt = $null; ValidAt = $null; ValidStatus = $null; MemoFilled = $false }; $idx[$c[1]] = $e }
        if ($c[2] -eq 'memo-filled') { $e.MemoFilled = $true; continue }
        $e.MemoFilled = $false
        $e.Status = $c[2]; $e.ReadAt = ConvertFrom-CaseStamp $c[4]
        if ($c[2] -eq 'failed') { $e.Fails++ } else { $e.Fails = 0 }
        if ($c[2] -in $script:CaseValidStatus) { $e.ValidAt = $c[4]; $e.ValidStatus = $c[2] }
    }
    $idx
}

# -> { Rows; Days; BadLines; Garbage (share of case lines no longer counted) }
function Import-CaseStore([string]$Root, [string]$Doctor) {
    $p = Get-CaseStorePath $Root
    $bad = 0; $Doctor = ConvertTo-CaseField $Doctor
    $days = Get-CaseDayIndex (Read-CaseLines $p.Days) $Doctor ([ref]$bad)
    $rows = New-Object System.Collections.ArrayList; $total = 0; $kept = 0
    foreach ($l in (Read-CaseLines $p.Cases)) {
        if ($l -eq $script:CaseCasesHeader -or $l -eq $script:CaseCasesHeaderOld) { continue }
        $c = $l -split "`t"
        if (($c.Count -ne 7 -and $c.Count -ne 8) -or -not (Test-CaseDateText $c[1]) -or -not (Test-CaseStampText $c[6])) { $bad++; continue }
        if ($c[0] -ne $Doctor) { continue }
        $total++
        $d = $days[$c[1]]
        if (-not $d -or $d.ValidAt -ne $c[6]) { continue }
        $kept++
        [void]$rows.Add([pscustomobject]@{ Doctor = $c[0]; Date = (ConvertFrom-CaseDateText $c[1]); Time = $c[2]; PtNo = $c[3]; Name = $c[4]; Plan = $c[5]; Memo = $(if ($c.Count -ge 8) { $c[7] } else { '' })
                                           ReadAt = (ConvertFrom-CaseStamp $c[6]); Provisional = ($d.ValidStatus -eq 'provisional') })
    }
    $out = @{}; foreach ($k in $days.Keys) { $e = $days[$k]; $out[$k] = [pscustomobject]@{ Status = $e.Status; Fails = $e.Fails; ReadAt = $e.ReadAt; MemoFilled = $e.MemoFilled } }
    [pscustomobject]@{ Rows = $rows.ToArray(); Days = $out; BadLines = $bad; Garbage = $(if ($total) { [double](($total - $kept) / $total) } else { 0.0 }) }
}

# Saves one day read: case lines first, then the stamp (provisional / done / empty). Returns the rows written.
function Add-CaseDay([string]$Root, [string]$Doctor, [datetime]$Date, $Blocks, [bool]$Provisional, [datetime]$ReadAt) {
    $p = Get-CaseStorePath $Root
    $ds = ConvertTo-CaseDateText $Date; $at = ConvertTo-CaseStamp $ReadAt; $doc = ConvertTo-CaseField $Doctor
    $rows = New-Object System.Collections.ArrayList; $lines = New-Object System.Collections.Generic.List[string]
    foreach ($b in @($Blocks | Where-Object { $null -ne $_ })) {
        $r = [pscustomobject]@{ Doctor = $doc; Date = $Date.Date; Time = ([datetime]$b.Start).ToString('HH:mm', $script:CaseInv); PtNo = (ConvertTo-CaseField $b.PtNo); Name = (ConvertTo-CaseField $b.Name)
                                Plan = (ConvertTo-CaseField $b.Plan); Memo = (ConvertTo-CaseField $b.Memo); ReadAt = (ConvertFrom-CaseStamp $at); Provisional = $Provisional }
        [void]$rows.Add($r)
        $lines.Add(($r.Doctor, $ds, $r.Time, $r.PtNo, $r.Name, $r.Plan, $at, $r.Memo) -join "`t")
    }
    if ($lines.Count) { Write-CaseLines $p.Cases $script:CaseCasesHeader $lines.ToArray() }
    $status = if ($Provisional) { 'provisional' } elseif ($lines.Count) { 'done' } else { 'empty' }
    Write-CaseLines $p.Days $script:CaseDaysHeader @((($doc, $ds, $status, $lines.Count, $at) -join "`t"))
    $rows.ToArray()
}

function Add-CaseDayStatus([string]$Root, [string]$Doctor, [datetime[]]$Dates, [string]$Status) {
    if ($Status -notin 'failed', 'reset', 'memo-filled') { throw (New-EmrError 'store' "Unknown day status: $Status") }
    $p = Get-CaseStorePath $Root; $at = ConvertTo-CaseStamp (Get-Date); $doc = ConvertTo-CaseField $Doctor
    $lines = @($Dates | ForEach-Object { ($doc, (ConvertTo-CaseDateText $_), $Status, 0, $at) -join "`t" })
    if ($lines.Count) { Write-CaseLines $p.Days $script:CaseDaysHeader $lines }
}

# Rewrites both files keeping only what still counts (all doctors): case lines of each day's valid stamp, and per day
# the valid stamp plus every stamp after it. Written to '<file>.tmp' then swapped in.
function Compress-CaseStore([string]$Root) {
    $p = Get-CaseStorePath $Root
    $dayLines = @(Read-CaseLines $p.Days | Where-Object { $_ -ne $script:CaseDaysHeader })
    $byKey = @{}; $keyOrder = New-Object System.Collections.ArrayList
    foreach ($l in $dayLines) {
        $c = $l -split "`t"
        if ($c.Count -ne 5 -or -not (Test-CaseDateText $c[1]) -or -not (Test-CaseStampText $c[4])) { continue }
        $k = "$($c[0])`t$($c[1])"
        if (-not $byKey.ContainsKey($k)) { $byKey[$k] = New-Object System.Collections.ArrayList; [void]$keyOrder.Add($k) }
        [void]$byKey[$k].Add($l)
    }
    $keepDays = New-Object System.Collections.Generic.List[string]; $validAt = @{}
    foreach ($k in $keyOrder) {
        $ls = $byKey[$k].ToArray(); $from = 0
        for ($i = 0; $i -lt $ls.Count; $i++) { $st = ($ls[$i] -split "`t")[2]; if ($st -in $script:CaseValidStatus) { $from = $i; $validAt[$k] = ($ls[$i] -split "`t")[4] } }
        for ($i = $from; $i -lt $ls.Count; $i++) { $keepDays.Add($ls[$i]) }
    }
    $keepCases = New-Object System.Collections.Generic.List[string]
    foreach ($l in (Read-CaseLines $p.Cases)) {
        if ($l -eq $script:CaseCasesHeader -or $l -eq $script:CaseCasesHeaderOld) { continue }
        $c = $l -split "`t"
        if ($c.Count -ne 7 -and $c.Count -ne 8) { continue }
        if ($validAt["$($c[0])`t$($c[1])"] -eq $c[6]) { $keepCases.Add($(if ($c.Count -eq 7) { $l + "`t" } else { $l })) }   # old 7-column lines get an empty Memo
    }
    foreach ($pair in @(@($p.Cases, $script:CaseCasesHeader, $keepCases), @($p.Days, $script:CaseDaysHeader, $keepDays))) {
        $tmpFile = $pair[0] + '.tmp'
        if (Test-Path $tmpFile) { Remove-Item $tmpFile -Force }
        Write-CaseLines $tmpFile $pair[1] $pair[2].ToArray()
        if (Test-Path $pair[0]) { [IO.File]::Replace($tmpFile, $pair[0], [NullString]::Value) } else { Move-Item $tmpFile $pair[0] }
    }
}

# Config.ps1 - loads settings.json + holidays.json into one config object used by core.

# ---- JSON files: tolerant read, atomic write (a power cut or a crash never leaves a half-written file) ----

# Reads a small UTF-8 text file with or without BOM; falls back to the ANSI code page when UTF-8 decoding fails (Notepad 'ANSI').
function Read-SlotTextFile([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    $start = if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { 3 } else { 0 }
    try { (New-Object Text.UTF8Encoding($false, $true)).GetString($b, $start, $b.Length - $start) }
    catch { [Text.Encoding]::Default.GetString($b) }
}

# -> @{ Ok; Data; Problem }. Problem is a short code ('missing' or 'parse'), never file contents.
function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @{ Ok = $false; Data = $null; Problem = 'missing' } }
    try { $d = (Read-SlotTextFile $Path) | ConvertFrom-Json -ErrorAction Stop } catch { return @{ Ok = $false; Data = $null; Problem = 'parse' } }
    if ($null -eq $d) { return @{ Ok = $false; Data = $null; Problem = 'parse' } }
    @{ Ok = $true; Data = $d; Problem = '' }
}

# Writes <Path>.tmp (UTF-8 with BOM) next to the file, then swaps it in; the previous file stays as <Path>.bak.
function Write-JsonFileAtomic([string]$Path, $Obj, [int]$Depth = 8) {
    $json = ConvertTo-Json -InputObject $Obj -Depth $Depth
    $tmp = $Path + '.tmp'
    try { [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $true)) }
    catch { if (Test-Path -LiteralPath $tmp -PathType Leaf) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }; throw }
    if (Test-Path -LiteralPath $Path -PathType Leaf) { [IO.File]::Replace($tmp, $Path, $Path + '.bak') } else { [IO.File]::Move($tmp, $Path) }
}

function New-SettingsBrokenError {
    $e = New-Object System.Exception('settings.json could not be read'); $e.Data['Kind'] = 'settings-broken'; $e.Data['Stage'] = 'config'; $e
}

# Reads settings.json, lets $Change edit the object ({ param($s) ... }), writes it back atomically. Unknown keys are kept.
function Update-SettingsJson([string]$Root, [scriptblock]$Change) {
    $p = Join-Path $Root 'config\settings.json'
    $r = Read-JsonFile $p; if (-not $r.Ok) { throw (New-SettingsBrokenError) }
    & $Change $r.Data
    Write-JsonFileAtomic $p $r.Data
}

# settings.json is unreadable but settings.json.bak is fine: keep the broken file in config\backup and go back to the .bak. $true when restored.
function Restore-SettingsBackup([string]$Root) {
    $p = Join-Path $Root 'config\settings.json'; $bak = $p + '.bak'
    if (-not (Read-JsonFile $bak).Ok) { return $false }
    $bk = Join-Path $Root 'config\backup'; New-Item -ItemType Directory -Force $bk | Out-Null
    if (Test-Path -LiteralPath $p -PathType Leaf) { Copy-Item -LiteralPath $p -Destination (Join-Path $bk ('settings.broken.{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))) -Force }
    Copy-Item -LiteralPath $bak -Destination $p -Force
    $true
}

# Copies an unreadable user file to config\backup first. $true when the copy exists (so the file may be replaced).
function Backup-BrokenJson([string]$Root, [string]$Name) {
    $p = Join-Path $Root "config\$Name.json"
    try {
        $bk = Join-Path $Root 'config\backup'; New-Item -ItemType Directory -Force $bk -ErrorAction Stop | Out-Null
        $bytes = [IO.File]::ReadAllBytes($p)
        foreach ($old in @(Get-ChildItem -LiteralPath $bk -Filter "$Name.broken.*.json" -File -ErrorAction Stop)) {   # the same content is not saved twice
            if ($old.Length -eq $bytes.Length -and [Linq.Enumerable]::SequenceEqual([byte[]]$bytes, [byte[]][IO.File]::ReadAllBytes($old.FullName))) { return $true }
        }
        $dst = Join-Path $bk ('{0}.broken.{1:yyyyMMdd-HHmmss}.json' -f $Name, (Get-Date))
        Copy-Item -LiteralPath $p -Destination $dst -Force -ErrorAction Stop
        Test-Path -LiteralPath $dst
    } catch { $false }
}

# ---- Config object ----

function ConvertTo-WorkBlocks($Raw) {
    $blocks = @(); $re = '^([01]?\d|2[0-3]):[0-5]\d$'
    foreach ($b in @($Raw)) {
        $x = @($b); if ($x.Count -ne 2) { return $null }
        $s = ([string]$x[0]).Trim(); $e = ([string]$x[1]).Trim()
        if ($s -notmatch $re -or $e -notmatch $re) { return $null }
        $ts = [timespan]::Parse($s); $te = [timespan]::Parse($e)
        if ($ts -ge $te) { return $null }
        $blocks += , @($s, $e)
    }
    if (-not $blocks.Count) { return $null }
    $blocks = @($blocks | Sort-Object { [timespan]::Parse($_[0]) })
    for ($i = 1; $i -lt $blocks.Count; $i++) { if ([timespan]::Parse($blocks[$i][0]) -lt [timespan]::Parse($blocks[$i - 1][1])) { return $null } }
    , $blocks
}

function Get-MergedHolidayLists($Root, $H) {
    $add = @($H.add | Where-Object { $_ }); $rem = @($H.remove | Where-Object { $_ })
    $lp = Join-Path $Root 'config\holidays.local.json'
    if (Test-Path -LiteralPath $lp) {
        $l = Read-JsonFile $lp
        if ($l.Ok) {
            if ($l.Data.PSObject.Properties['add']) { $add += @($l.Data.add | Where-Object { $_ }) }
            if ($l.Data.PSObject.Properties['remove']) { $rem += @($l.Data.remove | Where-Object { $_ }) }
        }
    }
    @{ Add = @($add | Select-Object -Unique); Remove = @($rem | Select-Object -Unique) }
}

function Import-SlotConfig([string]$Root) {
    $rs = Read-JsonFile (Join-Path $Root 'config\settings.json'); if (-not $rs.Ok) { throw (New-SettingsBrokenError) }
    $s = $rs.Data
    $rh = Read-JsonFile (Join-Path $Root 'config\holidays.json')
    $h = if ($rh.Ok) { $rh.Data } else { [pscustomobject]@{ holidays = @(); add = @(); remove = @() } }
    $problems = @()
    $work = ConvertTo-WorkBlocks $s.work
    if ($null -eq $work) { $work = @(, @('09:00', '12:30')) + @(, @('13:30', '18:00')); $problems += '근무 시간 설정이 올바르지 않아 기본값(09:00-12:30, 13:30-18:00)으로 봅니다.' }
    $wd = @(@($s.weekdays) | ForEach-Object { $n = 0; if ([int]::TryParse([string]$_, [ref]$n)) { if ($n -eq 7) { 0 } elseif ($n -ge 0 -and $n -le 6) { $n } } } | Select-Object -Unique | Sort-Object)
    if (-not $wd.Count) { $wd = @(1, 2, 3, 4, 5); $problems += '진료 요일 설정이 비어 월~금으로 봅니다.' }
    $hl = Get-MergedHolidayLists $Root $h
    [pscustomobject]@{
        Root          = $Root
        Work          = $work
        Weekdays      = $wd
        Holidays      = @($h.holidays)
        HolidayAdd    = $hl.Add
        HolidayRemove = $hl.Remove
        Workdays      = [int]$s.workdaysToShow
        OffsetDays    = [int]$s.defaultOffsetDays
        SlotGrid      = $(if ($null -ne $s.slotGridMinutes) { [int]$s.slotGridMinutes } else { 30 })
        Durations     = @($s.durationsMinutes | ForEach-Object { [int]$_ })
        DefaultDur    = [int]$s.defaultDurationMinutes
        DoctorName    = [string]$s.emr.doctorName
        SetupDone     = $(if ($s.PSObject.Properties['setupDone']) { [bool]$s.setupDone } else { $false })
        Emr           = $s.emr
        CuaExe        = if ([System.IO.Path]::IsPathRooted($s.cuaDriverExe)) { $s.cuaDriverExe } else { Join-Path $Root $s.cuaDriverExe }
        CuaSession    = [string]$s.cuaSession
        WatchFolder   = [string]$s.watchFolder
        TempFolder    = if ([System.IO.Path]::IsPathRooted($s.tempFolder)) { $s.tempFolder } else { Join-Path $Root $s.tempFolder }
        CaseTally     = $(if ($s.caseTally) { $s.caseTally } else { [pscustomobject]@{ startDate = '2025-03-01'; autoStart = $false; pauseSeconds = 3; todayRefreshMinutes = 60 } })
        Problems      = @($problems)
    }
}

# Last date of the window that starts at $Start and covers $Cfg.Workdays working weekdays (Mon->Fri, Thu->next Wed ...).
# Throws when no such window exists within 400 days (no working weekday at all).
function Get-RangeEnd([datetime]$Start, $Cfg) {
    $d = $Start.Date; $n = 0
    for ($i = 0; $i -lt 400; $i++) {
        if ($Cfg.Weekdays -contains [int]$d.DayOfWeek -or ([int]$d.DayOfWeek -eq 0 -and $Cfg.Weekdays -contains 7)) { $n++; if ($n -ge $Cfg.Workdays) { return $d } }
        $d = $d.AddDays(1)
    }
    throw (New-Object System.Exception('no working days in the range'))
}

# The holiday list ends somewhere: LastDate = its last date; Warning when the farthest lookup ($FarEnd) or 60 days from $Today is not covered.
function Get-HolidayCoverage($Cfg, [datetime]$Today, [datetime]$FarEnd) {
    $dates = @(@($Cfg.Holidays) + @($Cfg.HolidayAdd) | Where-Object { $_ } | ForEach-Object { try { [datetime]::ParseExact(([string]$_).Substring(0, 10), 'yyyy-MM-dd', $null) } catch { } })
    $last = if ($dates.Count) { ($dates | Sort-Object | Select-Object -Last 1) } else { $null }
    if (-not $last) { return @{ LastDate = $null; Warning = '※ 공휴일 목록(config\holidays.json)이 비어 있습니다.' } }
    $w = ''
    if ($last -lt $FarEnd -or ($last - $Today.Date).TotalDays -lt 60) { $w = "※ 공휴일 목록이 $($last.ToString('yyyy-MM-dd'))까지만 있습니다. config\holidays.local.json에 다음 해 공휴일을 추가하세요(업데이트 뒤에도 남습니다)." }
    @{ LastDate = $last; Warning = $w }
}
# ---- Main screen lists (config\treatments.json, config\doctors.json). No patient data in these files. ----

function Test-SlotMinutesValue($v) {
    if ($null -eq $v) { return $false }
    if (-not ($v -is [int] -or $v -is [long] -or $v -is [decimal] -or $v -is [double])) { return $false }
    if ([double]$v -ne [math]::Floor([double]$v)) { return $false }
    ([double]$v -ge 5 -and [double]$v -le 480)
}

function Import-TreatmentList([string]$Root) {
    $path = Join-Path $Root 'config\treatments.json'
    $items = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $path)) { return [pscustomobject]@{ Items = @(); Problem = '진료 목록 파일(config\treatments.json)이 없습니다.' } }
    try { $j = (Read-SlotTextFile $path) | ConvertFrom-Json -ErrorAction Stop }
    catch { return [pscustomobject]@{ Items = @(); Problem = '진료 목록 파일을 읽지 못했습니다. 메모장에서 괄호와 쉼표를 확인하세요.' } }
    if ($null -eq $j -or -not $j.PSObject.Properties['treatments']) { return [pscustomobject]@{ Items = @(); Problem = '진료 목록 파일을 읽지 못했습니다. 메모장에서 괄호와 쉼표를 확인하세요.' } }
    $skipped = 0; $seen = @{}
    foreach ($t in @($j.treatments)) {
        if ($null -eq $t) { continue }
        $nm = if ($t.PSObject.Properties['name']) { ([string]$t.name).Trim() } else { '' }
        $mv = if ($t.PSObject.Properties['minutes']) { $t.minutes } else { $null }
        if ($nm -eq '' -or $nm -eq '직접 입력' -or $seen.ContainsKey($nm.ToLowerInvariant()) -or -not (Test-SlotMinutesValue $mv)) { $skipped++; continue }
        $seen[$nm.ToLowerInvariant()] = $true
        [void]$items.Add([pscustomobject]@{ Name = $nm; Minutes = [int]$mv })
    }
    $prob = if ($skipped -gt 0) { "진료 목록에서 ${skipped}개 항목을 건너뛰었습니다(이름이나 시간이 잘못됐거나 겹침)." } else { '' }
    [pscustomobject]@{ Items = @($items); Problem = $prob }
}

# ---- One resident list for both tabs: config\doctors.json {"version":2,"doctors":[{"name","year"}],"last":""}. The PC owner is never stored here. ----

# -> @{ Doctors = @(@{Name;Year}); Last }. Tolerates the old layout (names only, Year 0) and a broken file (empty list).
function Import-ResidentList([string]$Root) {
    $path = Join-Path $Root 'config\doctors.json'
    $docs = @(); $lastName = ''; $problem = ''
    if (Test-Path -LiteralPath $path) {
        try {
            $j = (Read-SlotTextFile $path) | ConvertFrom-Json -ErrorAction Stop
            if ($null -eq $j) { throw 'empty' }
            if ($j -and $j.PSObject.Properties['doctors']) {
                foreach ($d in @($j.doctors)) {
                    if ($null -eq $d) { continue }
                    if ($d -is [string]) { $nm = $d.Trim(); $yr = 0 }
                    else { $nm = if ($d.PSObject.Properties['name']) { ([string]$d.name).Trim() } else { '' }; $yr = 0; if ($d.PSObject.Properties['year']) { [void][int]::TryParse([string]$d.year, [ref]$yr) } }
                    if ($nm -ne '' -and -not @($docs | Where-Object { $_.Name -eq $nm }).Count) { $docs += [pscustomobject]@{ Name = $nm; Year = [math]::Max(0, [math]::Min(3, $yr)) } }
                }
            }
            if ($j -and $j.PSObject.Properties['last']) { $lastName = ([string]$j.last).Trim() }
        } catch {
            # a broken file is kept in config\backup before anything may overwrite it
            $docs = @(); $lastName = ''
            if (Backup-BrokenJson $Root 'doctors') { $problem = '전공의 목록 파일이 손상되어 백업해 두었습니다(config\backup).' }
            else { $problem = '전공의 목록 파일이 손상되었고 백업하지 못했습니다. 파일은 그대로 두었습니다.' }
        }
    }
    @{ Doctors = @($docs); Last = $lastName; Problem = $problem }
}

function Save-ResidentList([string]$Root, $Doctors, [string]$Last) {
    $items = @(); $seen = @{}
    foreach ($d in @($Doctors)) {
        if ($null -eq $d) { continue }
        $nm = ([string]$d.Name).Trim(); if ($nm -eq '' -or $seen.ContainsKey($nm)) { continue }
        $seen[$nm] = $true; $items += [ordered]@{ name = $nm; year = [int]$d.Year }
    }
    $obj = [ordered]@{ version = 2; doctors = [object[]]$items; last = ([string]$Last).Trim() }
    $dir = Join-Path $Root 'config'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    $dp = Join-Path $dir 'doctors.json'
    # an unreadable file is never overwritten before its backup exists
    if ((Test-Path -LiteralPath $dp -PathType Leaf) -and -not (Read-JsonFile $dp).Ok -and -not (Backup-BrokenJson $Root 'doctors')) { throw (New-Object System.Exception('doctors.json is broken and could not be backed up')) }
    Write-JsonFileAtomic $dp $obj 4
}

function Set-ResidentLast([string]$Root, [string]$Last) { $dl = Import-ResidentList $Root; Save-ResidentList $Root $dl.Doctors $Last }

# Old layout (doctors.json = names only, settings caseTally.residents = years) -> one v2 file. Backs up both first. $true when it changed something.
function ConvertTo-ResidentListV2([string]$Root, [string]$Owner = '') {
    $dp = Join-Path $Root 'config\doctors.json'; $sp = Join-Path $Root 'config\settings.json'
    $oldNames = @(); $lastName = ''; $isV1 = $false; $docsExist = (Test-Path -LiteralPath $dp)
    if ($docsExist) {
        try {
            $j = (Read-SlotTextFile $dp) | ConvertFrom-Json -ErrorAction Stop
            $isV1 = -not ($j.PSObject.Properties['version'] -and [int]$j.version -ge 2)
            if ($j.PSObject.Properties['doctors']) { $oldNames = @($j.doctors) }
            if ($j.PSObject.Properties['last']) { $lastName = ([string]$j.last).Trim() }
        } catch { return $false }
    }
    $s = $null; $res = @()
    if (Test-Path -LiteralPath $sp) {
        try { $s = (Read-SlotTextFile $sp) | ConvertFrom-Json -ErrorAction Stop } catch { $s = $null }
        if ($s -and $s.PSObject.Properties['caseTally'] -and $s.caseTally -and $s.caseTally.PSObject.Properties['residents']) { $res = @($s.caseTally.residents | Where-Object { $_ }) }
        if ($s -and -not $Owner -and $s.PSObject.Properties['emr'] -and $s.emr -and $s.emr.PSObject.Properties['doctorName']) { $Owner = ([string]$s.emr.doctorName).Trim() }
    }
    $hasRes = ($s -and $s.PSObject.Properties['caseTally'] -and $s.caseTally -and $s.caseTally.PSObject.Properties['residents'])
    if (-not $isV1 -and -not $hasRes) { return $false }
    $bk = Join-Path $Root 'config\backup'; New-Item -ItemType Directory -Force $bk | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    if ($docsExist) { Copy-Item -LiteralPath $dp -Destination (Join-Path $bk "doctors.$stamp.json") -Force }
    if ($hasRes) { Copy-Item -LiteralPath $sp -Destination (Join-Path $bk "settings.$stamp.json") -Force }
    $years = @{}; foreach ($r in $res) { $n = ([string]$r.name).Trim(); $y = 0; if ($n -ne '' -and [int]::TryParse([string]$r.year, [ref]$y)) { $years[$n] = [math]::Max(0, [math]::Min(3, $y)) } }
    $out = New-Object System.Collections.ArrayList; $seen = @{}
    $add = { param($n, $y) $n = ([string]$n).Trim(); if ($n -ne '' -and $n -ne $Owner -and -not $seen.ContainsKey($n)) { $seen[$n] = $true; [void]$out.Add([pscustomobject]@{ Name = $n; Year = $y }) } }
    foreach ($d in $oldNames) {
        if ($d -is [string]) { $n = $d; $y = 0; if ($years.ContainsKey($n.Trim())) { $y = $years[$n.Trim()] } }
        else { $n = [string]$d.name; $y = 0; if ($d.PSObject.Properties['year']) { [void][int]::TryParse([string]$d.year, [ref]$y) }; if ($y -eq 0 -and $years.ContainsKey($n.Trim())) { $y = $years[$n.Trim()] } }
        & $add $n $y
    }
    foreach ($r in $res) { $n = ([string]$r.name).Trim(); & $add $n $(if ($years.ContainsKey($n)) { $years[$n] } else { 0 }) }
    Save-ResidentList $Root @($out) $lastName
    if ($hasRes) {
        $s.caseTally.PSObject.Properties.Remove('residents')
        Write-JsonFileAtomic $sp $s
    }
    $true
}

# The one ordering: training year 3 -> 2 -> 1 -> unknown(0); same year keeps the saved order; the PC owner first within their own year. No '(나)'.
# The owner row is always present (Name may be '' before the first-run setup).
function Get-ResidentOrder($Doctors, [string]$Owner, [int]$OwnerYear) {
    $own = ([string]$Owner).Trim(); $rows = @(); $i = 1
    $rows += [pscustomobject]@{ Name = $own; Year = [math]::Max(0, [math]::Min(3, $OwnerYear)); Owner = $true; K = 0 }
    foreach ($d in @($Doctors)) {
        if ($null -eq $d) { continue }
        $nm = ([string]$d.Name).Trim(); if ($nm -eq '' -or $nm -eq $own) { continue }
        $rows += [pscustomobject]@{ Name = $nm; Year = [int]$d.Year; Owner = $false; K = $i++ }
    }
    @($rows | Sort-Object @{ Expression = { -[int]$_.Year } }, @{ Expression = { $_.K } } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Year = $_.Year; Owner = $_.Owner } })
}

function Get-ResidentOwnerYear($Cfg) {
    $y = 0
    if ($Cfg -and $Cfg.PSObject.Properties['CaseTally'] -and $Cfg.CaseTally -and $Cfg.CaseTally.PSObject.Properties['ownerYear'] -and [int]::TryParse([string]$Cfg.CaseTally.ownerYear, [ref]$y) -and $y -ge 1 -and $y -le 3) { return $y }
    if (Get-Command Get-CaseOwnerYear -ErrorAction SilentlyContinue) { try { return [int](Get-CaseOwnerYear $Cfg) } catch { } }
    0
}

# Ordered rows (Name, Year, Owner) for whichever tab asks: read from the same file every time.
function Get-ResidentRows($Cfg) {
    $dl = Import-ResidentList ([string]$Cfg.Root)
    Get-ResidentOrder $dl.Doctors ([string]$Cfg.DoctorName) (Get-ResidentOwnerYear $Cfg)
}

function Add-Resident($Doctors, [string]$Name, [int]$Year, [string]$Owner) {
    $list = @(@($Doctors) | Where-Object { $_ }); $x = ([string]$Name).Trim()
    if ($x -eq '') { return @{ Doctors = $list; Problem = '이름을 입력하세요.' } }
    if ($x -eq ([string]$Owner).Trim()) { return @{ Doctors = $list; Problem = '내 이름은 이미 목록에 있습니다.' } }
    if (@($list | Where-Object { $_.Name -eq $x }).Count) { return @{ Doctors = $list; Problem = '이미 목록에 있는 이름입니다.' } }
    @{ Doctors = @($list + [pscustomobject]@{ Name = $x; Year = [math]::Max(0, [math]::Min(3, $Year)) }); Problem = '' }
}

function Remove-Resident($Doctors, [string]$Name, [string]$Owner) {
    $list = @(@($Doctors) | Where-Object { $_ }); $x = ([string]$Name).Trim()
    if ($x -eq '' -or $x -eq ([string]$Owner).Trim()) { return @{ Doctors = $list; Problem = '내 이름은 지울 수 없습니다.' } }
    @{ Doctors = @($list | Where-Object { $_.Name -ne $x }); Problem = '' }
}

function Set-ResidentYear($Doctors, [string]$Name, [int]$Year) {
    @(@($Doctors) | Where-Object { $_ } | ForEach-Object { if ($_.Name -eq $Name) { [pscustomobject]@{ Name = $_.Name; Year = [math]::Max(0, [math]::Min(3, $Year)) } } else { $_ } })
}
# The doctor whose timetable is read (picked on the main screen). DoctorName stays the PC owner (EMR login, case tally).
function Get-ScheduleDoctor($Cfg) {
    if ($Cfg -and $Cfg.PSObject.Properties['ScheduleDoctor'] -and -not [string]::IsNullOrWhiteSpace([string]$Cfg.ScheduleDoctor)) { return ([string]$Cfg.ScheduleDoctor).Trim() }
    [string]$Cfg.DoctorName
}

# Shallow copy of the config with ScheduleDoctor set; the original is not changed.
function New-SlotRunCfg($Cfg, [string]$Doctor) {
    $c = $Cfg.PSObject.Copy()
    $c | Add-Member -NotePropertyName ScheduleDoctor -NotePropertyValue ([string]$Doctor).Trim() -Force
    $c
}

# First-run setup: writes only emr.doctorName, emr.loginDept and setupDone = true; every other key is kept. No password here.
function Save-OwnerSetup([string]$Root, [string]$Name, [string]$Dept) {
    Update-SettingsJson $Root {
        param($j)
        if (-not $j.PSObject.Properties['emr'] -or $null -eq $j.emr) { $j | Add-Member -NotePropertyName emr -NotePropertyValue ([pscustomobject]@{}) -Force }
        $j.emr | Add-Member -NotePropertyName doctorName -NotePropertyValue ([string]$Name).Trim() -Force
        $j.emr | Add-Member -NotePropertyName loginDept -NotePropertyValue ([string]$Dept).Trim() -Force
        $j | Add-Member -NotePropertyName setupDone -NotePropertyValue $true -Force
    }.GetNewClosure()
}

# Creates any missing user config file from its *.default.json. (columns.json was for the removed Excel lookup; an old one is left alone and never read.)
function Initialize-UserConfig([string]$Root) {
    $cfgDir = Join-Path $Root 'config'
    foreach ($n in 'settings', 'doctors', 'update') {
        $dst = Join-Path $cfgDir "$n.json"; $src = Join-Path $cfgDir "$n.default.json"
        if (-not (Test-Path -LiteralPath $dst) -and (Test-Path -LiteralPath $src)) { Copy-Item -LiteralPath $src -Destination $dst }
    }
}
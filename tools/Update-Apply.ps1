# Update-Apply.ps1 - swaps the program files for a new version (F9). It is copied to temp\update\ and started by the program, which then closes.
#   powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File Update-Apply.ps1 -Root <folder> -NewDir <folder> [-ToolsDir <folder>] -WaitPid <pid> -OldVersion <v> [-NewVersion <v>] [-Note <text>]
# Never touched: config\settings.json (only new keys are added), credential.dat, login_refused.flag, doctors.json, treatments.json, columns.json, holidays.local.json, update.json (an empty repo is filled), data\, logs\.
# Backup: backup\<old version>_<time>\ (marked complete by a '.complete' file). On any failure, or when the new program does not report 'started' in logs\update.log within StartCheckSeconds, the old files are put back; logs\update.log gets a fixed code and the exception type, never a message or patient data.
param([string]$Root = '', [string]$NewDir = '', [string]$ToolsDir = '', [int]$WaitPid = 0, [string]$OldVersion = '', [string]$NewVersion = '', [string]$Note = '', [switch]$NoRestart, [int]$StartCheckSeconds = 180)

$script:UpdBackupItems = @('core', 'io', 'ui', 'tools', 'NextChair.cmd', 'run.cmd', 'README.md', 'Restore-Previous.cmd', 'config\holidays.json', 'config\holidays.local.json', 'config\treatments.json', 'config\settings.json', 'config\update.json')
$script:UpdCodeDirs = @('core', 'io', 'ui')
$script:UpdCodeFiles = @('NextChair.cmd', 'run.cmd', 'Restore-Previous.cmd', 'README.md', 'config\holidays.json')   # config\holidays.local.json is the user's: never replaced

function Write-UpdateLogLine([string]$Root, [string]$Kind, [string]$Old, [string]$New, [string]$Text) {
    try {
        $dir = Join-Path $Root 'logs'; if (-not (Test-Path $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        $t = (("$Text" -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -First 1) + '') -replace "`t", ' '
        Add-Content -Path (Join-Path $dir 'update.log') -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Kind, $Old, $New, $t -join "`t") -Encoding UTF8
    } catch {}
}

# Copies every file of $Src into $Dst (overwrite). Files that did not exist in $Dst are added to $Added. $SkipTop: first-level names to leave out.
function Copy-UpdateTree([string]$Src, [string]$Dst, [System.Collections.ArrayList]$Added, [string[]]$SkipTop = @()) {
    if (-not (Test-Path $Src)) { return }
    $base = (Resolve-Path $Src).Path.TrimEnd('\')
    foreach ($f in Get-ChildItem $Src -Recurse -File -Force) {
        $rel = $f.FullName.Substring($base.Length + 1)
        if ($SkipTop -contains ($rel -split '\\')[0]) { continue }
        $to = Join-Path $Dst $rel; $dir = Split-Path $to -Parent
        if (-not (Test-Path $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        if (-not (Test-Path $to)) { [void]$Added.Add($to) }
        Copy-Item -LiteralPath $f.FullName -Destination $to -Force -ErrorAction Stop
    }
}

# Adds the keys of $Default that $User lacks (recursively); returns $true when something was added.
function Merge-UpdateKeys($User, $Default) {
    $changed = $false
    foreach ($p in $Default.PSObject.Properties) {
        $u = $User.PSObject.Properties[$p.Name]
        if (-not $u) { $User | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value; $changed = $true }
        elseif ($u.Value -is [pscustomobject] -and $p.Value -is [pscustomobject]) { if (Merge-UpdateKeys $u.Value $p.Value) { $changed = $true } }
    }
    $changed
}

# The cua-driver daemon outlives the program and locks tools\cua-driver\*.exe: stop the ones that run from this install (the program starts it again when needed). Returns how many were stopped.
function Stop-UpdateCuaDaemon([string]$Root) {
    $n = 0; $dir = (Join-Path $Root 'tools\cua-driver').TrimEnd('\') + '\'
    foreach ($p in @(Get-Process -Name 'cua-driver*' -ErrorAction SilentlyContinue)) {
        $path = ''; try { $path = "$($p.Path)" } catch {}
        if ($path -and $path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase)) { try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; [void]$p.WaitForExit(5000); $n++ } catch {} }
    }
    $n
}

# Writes JSON next to the file first and swaps it in (a crash never leaves half a file); the old one stays as .bak.
function Write-UpdateJson([string]$Path, $Obj, [int]$Depth = 10) {
    $tmp = $Path + '.tmp'
    [IO.File]::WriteAllText($tmp, ($Obj | ConvertTo-Json -Depth $Depth), (New-Object Text.UTF8Encoding $true))
    if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($tmp, $Path, $Path + '.bak') } else { [IO.File]::Move($tmp, $Path) }
}
function Read-UpdateJson([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path); $s = if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { 3 } else { 0 }
    try { $txt = (New-Object Text.UTF8Encoding($false, $true)).GetString($b, $s, $b.Length - $s) } catch { $txt = [Text.Encoding]::Default.GetString($b) }   # Notepad 'ANSI' files
    $txt | ConvertFrom-Json
}

# The newest backup that has the .complete marker, or $null.
function Get-LatestCompleteBackup([string]$Root) {
    $d = Join-Path $Root 'backup'; if (-not (Test-Path -LiteralPath $d)) { return $null }
    @(Get-ChildItem -LiteralPath $d -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName '.complete') } |
        Sort-Object { if ($_.Name -match '_(\d{8}-\d{6})$') { $Matches[1] } else { '' } }, Name -Descending) | Select-Object -First 1
}

# Puts the files of a backup folder back; files the backup does not have are removed from the code folders (core, io, ui, tools without cua-driver). $true when nothing was left over.
function Invoke-UpdateRestoreBackup([string]$Root, [string]$BackupDir, $Added = @(), [switch]$KeepUserFiles) {
    $left = 0
    foreach ($a in @($Added)) { try { Remove-Item -LiteralPath $a -Force -ErrorAction Stop } catch { $left++ } }
    if (-not (Test-Path -LiteralPath $BackupDir)) { return $false }
    $bb = (Resolve-Path -LiteralPath $BackupDir).Path.TrimEnd('\')
    $have = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $BackupDir -Recurse -File -Force)) {
        $rel = $f.FullName.Substring($bb.Length + 1); if ($rel -eq '.complete') { continue }
        if ($KeepUserFiles -and $rel -like 'config\*' -and (Test-Path -LiteralPath (Join-Path $Root $rel))) { continue }   # settings the user changed since then stay
        $have[$rel.ToLowerInvariant()] = $true
        try { $to = Join-Path $Root $rel; $d = Split-Path $to -Parent; if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }; Copy-Item -LiteralPath $f.FullName -Destination $to -Force -ErrorAction Stop } catch { $left++ }
    }
    foreach ($dn in 'core', 'io', 'ui', 'tools') {
        $od = Join-Path $Root $dn; if (-not (Test-Path -LiteralPath $od)) { continue }
        $ob = (Resolve-Path -LiteralPath $od).Path.TrimEnd('\') ; $rb = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\')
        foreach ($f in @(Get-ChildItem -LiteralPath $od -Recurse -File -Force)) {
            $rel = $f.FullName.Substring($rb.Length + 1)
            if ($rel -like 'tools\cua-driver\*') { continue }
            if (-not $have.ContainsKey($rel.ToLowerInvariant())) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
        }
    }
    ($left -eq 0)
}

function Test-UpdateStartedLine([string]$Root, [string]$Version, [datetime]$Since) {
    $p = Join-Path $Root 'logs\update.log'; if (-not (Test-Path -LiteralPath $p)) { return $false }
    $from = $Since.AddSeconds(-1).ToString('yyyy-MM-dd HH:mm:ss')
    foreach ($l in @(Get-Content $p -Encoding UTF8)) { $c = $l -split "`t"; if ($c.Count -ge 4 -and $c[1] -eq 'started' -and $c[3] -eq $Version -and $c[0] -ge $from) { return $true } }
    $false
}

function Invoke-UpdateApply([string]$Root, [string]$NewDir, [string]$ToolsDir = '', [int]$WaitPid = 0, [string]$OldVersion = '', [string]$NewVersion = '', [string]$Note = '', [switch]$NoRestart,
                            [int]$StartCheckSeconds = 180, [scriptblock]$Starter = $null, [int]$PollMilliseconds = 1000) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = Join-Path (Join-Path $Root 'backup') (($OldVersion -replace '[\\/:*?"<>|]', '_') + '_' + $stamp)
    $flag = Join-Path $Root 'temp\update\applying.json'
    $added = New-Object System.Collections.ArrayList
    $ok = $false; $code = 'apply'; $etype = ''
    try {
        if ($WaitPid -gt 0) { try { $p = Get-Process -Id $WaitPid -ErrorAction Stop; [void]$p.WaitForExit(30000) } catch {} }
        # 1. backup of what will change; '.complete' only when it is all there
        $code = 'backup'
        [void](New-Item -ItemType Directory -Path $backup -Force)
        foreach ($it in $script:UpdBackupItems) {
            $src = Join-Path $Root $it; if (-not (Test-Path $src)) { continue }
            $dst = Join-Path $backup $it
            if ((Get-Item $src).PSIsContainer) { $skip = if ($it -eq 'tools' -and -not $ToolsDir) { @('cua-driver') } else { @() }; Copy-UpdateTree $src $dst (New-Object System.Collections.ArrayList) $skip }
            else { $d = Split-Path $dst -Parent; if (-not (Test-Path $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }; Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop }
        }
        [IO.File]::WriteAllText((Join-Path $backup '.complete'), $stamp)
        # 2. 'replacement in progress' flag (a power cut now is repaired at the next start by NextChair.cmd)
        $code = 'replace'
        [void](New-Item -ItemType Directory -Path (Split-Path $flag -Parent) -Force)
        [IO.File]::WriteAllText($flag, ('{{"old":"{0}","new":"{1}","backup":"{2}","at":"{3}"}}' -f $OldVersion, $NewVersion, ($backup -replace '\\', '\\'), (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')), (New-Object Text.UTF8Encoding $true))
        # 3. the user's own holiday additions/removals in holidays.json move to holidays.local.json (which updates never replace)
        $hp = Join-Path $Root 'config\holidays.json'
        if (Test-Path -LiteralPath $hp) {
            try {
                $h = Read-UpdateJson $hp; $add = @($h.add | Where-Object { $_ }); $rem = @($h.remove | Where-Object { $_ })
                if ($add.Count -or $rem.Count) {
                    $lp = Join-Path $Root 'config\holidays.local.json'; $la = @(); $lr = @()
                    if (Test-Path -LiteralPath $lp) { try { $l = Read-UpdateJson $lp; $la = @($l.add | Where-Object { $_ }); $lr = @($l.remove | Where-Object { $_ }) } catch {} }
                    Write-UpdateJson $lp ([ordered]@{ add = @(@($la + $add) | Select-Object -Unique); remove = @(@($lr + $rem) | Select-Object -Unique) }) 4
                }
            } catch {}
        }
        if ($ToolsDir) { [void](Stop-UpdateCuaDaemon $Root) }
        # 4. new files over old ones
        foreach ($d in $script:UpdCodeDirs) { Copy-UpdateTree (Join-Path $NewDir $d) (Join-Path $Root $d) $added }
        Copy-UpdateTree (Join-Path $NewDir 'tools') (Join-Path $Root 'tools') $added @('cua-driver')
        foreach ($f in $script:UpdCodeFiles) {
            $s = Join-Path $NewDir $f; if (-not (Test-Path $s)) { continue }
            $t = Join-Path $Root $f; $td = Split-Path $t -Parent; if (-not (Test-Path $td)) { [void](New-Item -ItemType Directory -Path $td -Force) }
            if (-not (Test-Path $t)) { [void]$added.Add($t) }; Copy-Item -LiteralPath $s -Destination $t -Force -ErrorAction Stop
        }
        foreach ($f in @(Get-ChildItem (Join-Path $NewDir 'config') -Filter '*.default.json' -File -ErrorAction SilentlyContinue)) {
            $t = Join-Path (Join-Path $Root 'config') $f.Name; if (-not (Test-Path $t)) { [void]$added.Add($t) }; Copy-Item -LiteralPath $f.FullName -Destination $t -Force -ErrorAction Stop
        }
        if ($ToolsDir) { Copy-UpdateTree (Join-Path $ToolsDir 'tools\cua-driver') (Join-Path $Root 'tools\cua-driver') $added }
        else {   # same tools version: the hash list an older install lacks still has to arrive (the program checks the tools against it)
            $ns = Join-Path $NewDir 'tools\cua-driver\SHA256SUMS'; $os = Join-Path $Root 'tools\cua-driver\SHA256SUMS'
            if ((Test-Path -LiteralPath $ns) -and -not (Test-Path -LiteralPath $os)) { [void]$added.Add($os); Copy-Item -LiteralPath $ns -Destination $os -Force -ErrorAction Stop }
        }
        # 5. settings: only keys the new version has and the user's file lacks; update.json: an empty repo takes the new default
        $code = 'settings'
        $sp = Join-Path $Root 'config\settings.json'; $sdp = Join-Path $NewDir 'config\settings.default.json'
        if ((Test-Path $sp) -and (Test-Path $sdp)) {
            $us = Read-UpdateJson $sp; $ds = Read-UpdateJson $sdp
            if (Merge-UpdateKeys $us $ds) { Write-UpdateJson $sp $us 10 }
        }
        $up = Join-Path $Root 'config\update.json'; $udp = Join-Path $NewDir 'config\update.default.json'
        if ((Test-Path $up) -and (Test-Path $udp)) {
            $uu = Read-UpdateJson $up; $ud = Read-UpdateJson $udp
            if (-not "$($uu.repo)".Trim() -and "$($ud.repo)".Trim()) { $uu.repo = $ud.repo; Write-UpdateJson $up $uu 4 }
        }
        $ok = $true
    } catch { $etype = $_.Exception.GetType().Name }
    if ($ok) {
        # files the new version no longer has (code folders only); best effort, the backup keeps them
        foreach ($d in $script:UpdCodeDirs) {
            $nd = Join-Path $NewDir $d; $od = Join-Path $Root $d
            if (-not (Test-Path $nd) -or -not (Test-Path $od)) { continue }
            $nb = (Resolve-Path $nd).Path.TrimEnd('\'); $ob = (Resolve-Path $od).Path.TrimEnd('\')
            foreach ($f in @(Get-ChildItem $od -Recurse -File -Force)) { if (-not (Test-Path (Join-Path $nb $f.FullName.Substring($ob.Length + 1)))) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } }
        }
        try { if (Test-Path -LiteralPath $flag) { Remove-Item -LiteralPath $flag -Force } } catch {}
        # backups: this one always stays; of the other complete ones the two newest; incomplete ones are never deleted
        try {
            $cur = (Resolve-Path -LiteralPath $backup).Path
            $bs = @(Get-ChildItem (Join-Path $Root 'backup') -Directory | Where-Object { $_.FullName -ne $cur -and (Test-Path -LiteralPath (Join-Path $_.FullName '.complete')) } |
                Sort-Object { if ($_.Name -match '_(\d{8}-\d{6})$') { $Matches[1] } else { '' } }, Name)
            if ($bs.Count -gt 2) { $bs | Select-Object -First ($bs.Count - 2) | ForEach-Object { Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue } }
        } catch {}
        Write-UpdateLogLine $Root 'ok' $OldVersion $NewVersion $Note
    } else {
        if ($code -ne 'backup') { [void](Invoke-UpdateRestoreBackup $Root $backup $added) }   # a half-made backup must never be "restored": that would delete program files
        try { if (Test-Path -LiteralPath $flag) { Remove-Item -LiteralPath $flag -Force } } catch {}
        Write-UpdateLogLine $Root 'fail' $OldVersion $NewVersion "$code`t$etype"
    }
    # 6. start the program and wait until it says 'started'; otherwise put the old version back
    $launch = if ($Starter) { $Starter } else { { $pr = Start-Process -FilePath (Join-Path $Root 'NextChair.cmd') -WorkingDirectory $Root -PassThru
        [pscustomobject]@{ Alive = { -not $pr.HasExited }.GetNewClosure(); Stop = { try { & taskkill.exe /PID $pr.Id /T /F | Out-Null } catch {} }.GetNewClosure() } }.GetNewClosure() }
    if ($ok -and -not $NoRestart) {
        $since = Get-Date; $proc = $null; $started = $false; $why = 'start-timeout'
        try { $proc = & $launch } catch { $why = 'start-failed' }
        if ($proc) {
            $until = $since.AddSeconds($StartCheckSeconds)
            while ((Get-Date) -lt $until) {
                if (Test-UpdateStartedLine $Root $NewVersion $since) { $started = $true; break }
                if (-not (& $proc.Alive)) { Start-Sleep -Milliseconds 300; if (Test-UpdateStartedLine $Root $NewVersion $since) { $started = $true } else { $why = 'start-died' }; break }
                Start-Sleep -Milliseconds $PollMilliseconds
            }
        }
        if (-not $started) {
            try { if ($proc) { & $proc.Stop } } catch {}
            [void](Invoke-UpdateRestoreBackup $Root $backup $added)
            Write-UpdateLogLine $Root 'rolledback' $OldVersion $NewVersion $why
            if (-not $Starter) { try { Start-Process -FilePath (Join-Path $Root 'NextChair.cmd') -WorkingDirectory $Root } catch {} }
            $ok = $false
        }
    } elseif (-not $ok -and -not $NoRestart -and -not $Starter) { try { Start-Process -FilePath (Join-Path $Root 'NextChair.cmd') -WorkingDirectory $Root } catch {} }
    $ok
}
$script:UpdMutex = $null
if ($Root -and $NewDir) { $script:UpdMutex = New-Object System.Threading.Mutex($false, 'Local\nextchair-update'); [void]$script:UpdMutex.WaitOne(60000) }   # Restore-Previous -Auto stays out while this runs
if ($Root -and $NewDir) { $r = Invoke-UpdateApply -Root $Root -NewDir $NewDir -ToolsDir $ToolsDir -WaitPid $WaitPid -OldVersion $OldVersion -NewVersion $NewVersion -Note $Note -NoRestart:$NoRestart -StartCheckSeconds $StartCheckSeconds; exit $(if ($r) { 0 } else { 1 }) }
if ($script:UpdMutex) { try { $script:UpdMutex.ReleaseMutex() } catch {} }

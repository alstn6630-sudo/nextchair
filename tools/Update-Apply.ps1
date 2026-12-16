# Update-Apply.ps1 - swaps the program files for a new version (F9). It is copied to temp\update\ and started by the program, which then closes.
#   powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File Update-Apply.ps1 -Root <folder> -NewDir <folder> [-ToolsDir <folder>] -WaitPid <pid> -OldVersion <v> [-NewVersion <v>] [-Note <text>]
# Never touched: config\settings.json (only new keys are added), credential.dat, login_refused.flag, doctors.json, treatments.json, columns.json, update.json (an empty repo is filled), data\, logs\.
# On any failure the old files are put back from backup\<old version>\ and logs\update.log says why (never any patient data).
param([string]$Root = '', [string]$NewDir = '', [string]$ToolsDir = '', [int]$WaitPid = 0, [string]$OldVersion = '', [string]$NewVersion = '', [string]$Note = '', [switch]$NoRestart)

$script:UpdBackupItems = @('core', 'io', 'ui', 'tools', 'NextChair.cmd', 'run.cmd', 'README.md', 'config\holidays.json', 'config\treatments.json', 'config\settings.json', 'config\update.json')
$script:UpdCodeDirs = @('core', 'io', 'ui')
$script:UpdCodeFiles = @('NextChair.cmd', 'run.cmd', 'README.md', 'config\holidays.json')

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

function Invoke-UpdateApply([string]$Root, [string]$NewDir, [string]$ToolsDir = '', [int]$WaitPid = 0, [string]$OldVersion = '', [string]$NewVersion = '', [string]$Note = '', [switch]$NoRestart) {
    $enc = New-Object Text.UTF8Encoding $true
    $backup = Join-Path (Join-Path $Root 'backup') ($OldVersion -replace '[\\/:*?"<>|]', '_')
    $added = New-Object System.Collections.ArrayList
    $ok = $false; $why = ''
    try {
        if ($WaitPid -gt 0) { try { $p = Get-Process -Id $WaitPid -ErrorAction Stop; [void]$p.WaitForExit(30000) } catch {} }
        # 1. backup of what will change
        if (Test-Path $backup) { Remove-Item $backup -Recurse -Force }
        [void](New-Item -ItemType Directory -Path $backup -Force)
        foreach ($it in $script:UpdBackupItems) {
            $src = Join-Path $Root $it; if (-not (Test-Path $src)) { continue }
            $dst = Join-Path $backup $it
            if ((Get-Item $src).PSIsContainer) { $skip = if ($it -eq 'tools' -and -not $ToolsDir) { @('cua-driver') } else { @() }; Copy-UpdateTree $src $dst (New-Object System.Collections.ArrayList) $skip }
            else { $d = Split-Path $dst -Parent; if (-not (Test-Path $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }; Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop }
        }
        if ($ToolsDir) { [void](Stop-UpdateCuaDaemon $Root) }
        # 2. new files over old ones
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
        # 3. settings: only keys the new version has and the user's file lacks; update.json: an empty repo takes the new default
        $sp = Join-Path $Root 'config\settings.json'; $sdp = Join-Path $NewDir 'config\settings.default.json'
        if ((Test-Path $sp) -and (Test-Path $sdp)) {
            $us = Get-Content $sp -Raw -Encoding UTF8 | ConvertFrom-Json; $ds = Get-Content $sdp -Raw -Encoding UTF8 | ConvertFrom-Json
            if (Merge-UpdateKeys $us $ds) { [IO.File]::WriteAllText($sp, ($us | ConvertTo-Json -Depth 10), $enc) }
        }
        $up = Join-Path $Root 'config\update.json'; $udp = Join-Path $NewDir 'config\update.default.json'
        if ((Test-Path $up) -and (Test-Path $udp)) {
            $uu = Get-Content $up -Raw -Encoding UTF8 | ConvertFrom-Json; $ud = Get-Content $udp -Raw -Encoding UTF8 | ConvertFrom-Json
            if (-not "$($uu.repo)".Trim() -and "$($ud.repo)".Trim()) { $uu.repo = $ud.repo; [IO.File]::WriteAllText($up, ($uu | ConvertTo-Json -Depth 4), $enc) }
        }
        $ok = $true
    } catch { $why = $_.Exception.Message }
    if ($ok) {
        # files the new version no longer has (code folders only); best effort, the backup keeps them
        foreach ($d in $script:UpdCodeDirs) {
            $nd = Join-Path $NewDir $d; $od = Join-Path $Root $d
            if (-not (Test-Path $nd) -or -not (Test-Path $od)) { continue }
            $nb = (Resolve-Path $nd).Path.TrimEnd('\'); $ob = (Resolve-Path $od).Path.TrimEnd('\')
            foreach ($f in @(Get-ChildItem $od -Recurse -File -Force)) { if (-not (Test-Path (Join-Path $nb $f.FullName.Substring($ob.Length + 1)))) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } }
        }
        # only the two newest backups stay
        try { $bs = @(Get-ChildItem (Join-Path $Root 'backup') -Directory | Sort-Object LastWriteTimeUtc, Name); if ($bs.Count -gt 2) { $bs | Select-Object -First ($bs.Count - 2) | ForEach-Object { Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue } } } catch {}
        Write-UpdateLogLine $Root 'ok' $OldVersion $NewVersion $Note
    } else {
        $left = 0
        foreach ($a in $added) { try { Remove-Item -LiteralPath $a -Force -ErrorAction Stop } catch { $left++ } }
        if (Test-Path $backup) {
            $bb = (Resolve-Path $backup).Path.TrimEnd('\')
            foreach ($f in @(Get-ChildItem $backup -Recurse -File -Force)) {
                try { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $Root $f.FullName.Substring($bb.Length + 1)) -Force -ErrorAction Stop } catch { $left++ }
            }
        }
        Write-UpdateLogLine $Root 'fail' $OldVersion $NewVersion ("$why" + $(if ($left) { " (rollback left $left file(s))" } else { '' }))
    }
    if (-not $NoRestart) { try { Start-Process -FilePath (Join-Path $Root 'NextChair.cmd') -WorkingDirectory $Root } catch {} }
    $ok
}

if ($Root -and $NewDir) { $r = Invoke-UpdateApply -Root $Root -NewDir $NewDir -ToolsDir $ToolsDir -WaitPid $WaitPid -OldVersion $OldVersion -NewVersion $NewVersion -Note $Note -NoRestart:$NoRestart; exit $(if ($r) { 0 } else { 1 }) }
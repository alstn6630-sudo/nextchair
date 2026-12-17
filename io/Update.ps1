# Update.ps1 - find out whether a newer release exists on GitHub (F9, check part). Nothing here writes into the program folder.
# No patient data, no credentials: the only thing sent is the request to api.github.com (User-Agent: nextchair).

# -1 / 0 / 1 by numeric segments; a leading v is ignored; a missing or non-numeric segment counts as 0.
function Compare-AppVersion([string]$A, [string]$B) {
    $seg = { param($s) $t = ("$s").Trim() -replace '^[vV]', ''; @($t -split '\.' | ForEach-Object { if ($_ -match '^(\d+)') { [long]$Matches[1] } else { [long]0 } }) }
    $x = @(& $seg $A); $y = @(& $seg $B)
    for ($i = 0; $i -lt [math]::Max($x.Count, $y.Count); $i++) {
        $p = if ($i -lt $x.Count) { $x[$i] } else { 0 }; $q = if ($i -lt $y.Count) { $y[$i] } else { 0 }
        if ($p -lt $q) { return -1 }; if ($p -gt $q) { return 1 }
    }
    0
}

function Test-UpdateRepoName([string]$Repo) { $Repo -match '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' -and $Repo -notmatch '(^|/)\.\.?(/|$)' }

# config\update.json -> { Repo; Check }. A missing or broken file means 'no check'.
function Import-UpdateConfig([string]$Root) {
    $off = [pscustomobject]@{ Repo = ''; Check = $false }
    $p = Join-Path $Root 'config\update.json'
    if (-not (Test-Path $p)) { return $off }
    try { $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $off }
    [pscustomobject]@{ Repo = "$($j.repo)".Trim(); Check = [bool]$j.check }
}

# Latest release of 'owner/name' -> { Version; Notes; Assets = @{ Name; Url } } or $null (any failure: the reason goes to $Log only).
function Get-LatestRelease([string]$Repo, [scriptblock]$Http = $null, [scriptblock]$Log = { param($m) }) {
    if (-not (Test-UpdateRepoName $Repo)) { & $Log 'update: repo name missing or invalid'; return $null }
    if (-not $Http) {
        $Http = { param($url) [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                  Invoke-RestMethod -Uri $url -Headers @{ 'User-Agent' = 'nextchair'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 5 }
    }
    try {
        $r = & $Http "https://api.github.com/repos/$Repo/releases/latest"
        if (-not $r -or -not $r.tag_name) { & $Log 'update: no release information'; return $null }
        $assets = @(@($r.assets) | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Name = "$($_.name)"; Url = "$($_.browser_download_url)" } })
        [pscustomobject]@{ Version = ("$($r.tag_name)" -replace '^[vV]', ''); Notes = "$($r.body)"; Assets = $assets }
    } catch { & $Log ('update: check failed (' + $_.Exception.GetType().Name + ')'); $null }
}

# The release when it is newer than $Current, else $null. $Cfg = Import-UpdateConfig; -Force ignores check:false (the manual menu item).
# -SkipVersions: versions that were tried and rolled back; skipped by the automatic check, shown by the manual one (-Force).
# A line 'min-from: x.y.z' in the release notes means older programs must be reinstalled by hand: the offer then has RequiresManual = $true.
function Get-UpdateOffer($Cfg, [string]$Current, [scriptblock]$Http = $null, [scriptblock]$Log = { param($m) }, [switch]$Force, [string[]]$SkipVersions = @()) {
    if (-not $Cfg -or -not "$($Cfg.Repo)".Trim()) { return $null }
    if (-not $Force -and -not $Cfg.Check) { return $null }
    $rel = Get-LatestRelease "$($Cfg.Repo)".Trim() $Http $Log
    if (-not $rel -or (Compare-AppVersion $rel.Version $Current) -le 0) { return $null }
    if (-not $Force -and ($SkipVersions -contains $rel.Version)) { return $null }
    $manual = $false
    if ("$($rel.Notes)" -match '(?im)^\s*min-from:\s*v?(\d+(\.\d+)*)') { $manual = ((Compare-AppVersion $Current $Matches[1]) -lt 0) }
    $rel | Add-Member -NotePropertyName RequiresManual -NotePropertyValue $manual -Force
    $rel
}
# ---- apply part (F9) ----
function Get-UpdateSha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower() }

# The step before anything is downloaded: stop the EMR work (case reading, lookup) and make sure the EMR was put back. $false = do not update.
function Invoke-UpdatePrepare([string]$Root, [scriptblock]$StopEmrWork) {
    try { [bool](& $StopEmrWork) } catch { $false }
}

# Downloads the body zip nextchair-<version>.zip (+ .sha256), checks the hash, unpacks to <Root>\temp\update\new, checks the required files and that the
# unpacked program really is the offered version (read from ui\AppInfo.ps1 as text, never run). The tools zip is required when tools\cua-driver\VERSION differs.
# Returns { Dir; ToolsDir }; any problem removes temp\update and throws a Korean message.
function Save-UpdatePackage($Offer, [string]$Root, [scriptblock]$Download = $null) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (-not $Download) {
        $Download = { param($url, $dest)
            if ($url -notmatch '^https://') { throw 'insecure download address' }
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -TimeoutSec 900 -Headers @{ 'User-Agent' = 'nextchair' } }
    }
    $tmp = Join-Path $Root 'temp\update'
    $fetch = { param($name)   # asset by exact name -> local path; hash file checked against it
        $a = @($Offer.Assets | Where-Object { $_.Name -eq $name }) | Select-Object -First 1
        $h = @($Offer.Assets | Where-Object { $_.Name -eq ($name + '.sha256') }) | Select-Object -First 1
        if (-not $a -or -not $h) { throw "릴리스에 $name 파일(또는 해시 파일)이 없습니다." }
        $zip = Join-Path $tmp $name; $shaf = $zip + '.sha256'
        & $Download $a.Url $zip; & $Download $h.Url $shaf
        $want = ((Get-Content -LiteralPath $shaf -Raw -Encoding UTF8) -split '\s+' | Where-Object { $_ } | Select-Object -First 1).ToLower()
        if ($want -ne (Get-UpdateSha $zip)) { throw "받은 파일이 올바르지 않습니다($name). 다시 시도하세요." }
        $zip }
    $unpack = { param($zip, $dest)
        $z = [IO.Compression.ZipFile]::OpenRead($zip)
        try { foreach ($e in $z.Entries) { if ($e.FullName -match '(^|[\\/])\.\.([\\/]|$)' -or [IO.Path]::IsPathRooted($e.FullName)) { throw '받은 파일에 안전하지 않은 경로가 있습니다.' } } } finally { $z.Dispose() }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
        $top = @(Get-ChildItem $dest -Force); if ($top.Count -eq 1 -and $top[0].PSIsContainer) { $top[0].FullName } else { $dest } }
    try {
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        [void](New-Item -ItemType Directory -Path $tmp -Force)
        $zip = & $fetch ("nextchair-$($Offer.Version).zip")
        $dir = & $unpack $zip (Join-Path $tmp 'new')
        foreach ($req in 'ui\App.ps1', 'NextChair.cmd', 'ui\AppInfo.ps1') { if (-not (Test-Path (Join-Path $dir $req))) { throw "새 버전에 필요한 파일이 없습니다: $req" } }
        $info = Get-Content -LiteralPath (Join-Path $dir 'ui\AppInfo.ps1') -Raw -Encoding UTF8
        $got = if ($info -match '\$script:AppVersion\s*=\s*''([^'']+)''') { $Matches[1] } else { '' }
        if ($got -ne "$($Offer.Version)") { throw "받은 프로그램의 버전($got)이 릴리스 버전($($Offer.Version))과 다릅니다." }
        $toolsDir = $null
        $vf = Join-Path $dir 'tools\cua-driver\VERSION'; $cf = Join-Path $Root 'tools\cua-driver\VERSION'
        $newTools = if (Test-Path $vf) { (Get-Content $vf -Raw -Encoding UTF8).Trim() } else { '' }
        $curTools = if (Test-Path $cf) { (Get-Content $cf -Raw -Encoding UTF8).Trim() } else { '' }
        if ($newTools -and $newTools -ne $curTools) {
            $tz = & $fetch ("cua-driver-$newTools.zip")   # missing = stop: the new program would not match the installed tool
            $toolsDir = & $unpack $tz (Join-Path $tmp 'tools')
            if (-not (Test-Path (Join-Path $toolsDir 'tools\cua-driver'))) { throw '도구 파일에 tools\cua-driver가 없습니다.' }
        }
        [pscustomobject]@{ Dir = $dir; ToolsDir = $toolsDir }
    } catch { try { if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force } } catch {}; throw }
}
# After an update: the note of the last 'ok' line of logs\update.log when it is for $Version and was not shown yet (then marks it shown), else $null.
function Get-UpdateJustApplied([string]$Root, [string]$Version) {
    $p = Join-Path $Root 'logs\update.log'; if (-not (Test-Path $p)) { return $null }
    $lines = @(Get-Content $p -Encoding UTF8 | Where-Object { $_ })
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $c = $lines[$i] -split "`t"; if ($c.Count -lt 4 -or $c[3] -ne $Version) { continue }
        if ($c[1] -eq 'shown') { return $null }
        if ($c[1] -eq 'ok') {
            try { Add-Content -Path $p -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), 'shown', $c[2], $Version, '' -join "`t") -Encoding UTF8 } catch {}
            $n = if ($c.Count -ge 5) { $c[4] } else { '' }
            return $(if ($n) { $n } else { '(바뀐 점 설명 없음)' })
        }
    }
    $null
}
# ---- start confirmation, rollback notice, apply arguments (WP4) ----

function Add-UpdateLogLine([string]$Root, [string]$Kind, [string]$Old, [string]$New, [string]$Text = '') {
    try {
        $dir = Join-Path $Root 'logs'; if (-not (Test-Path $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        Add-Content -Path (Join-Path $dir 'update.log') -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Kind, $Old, $New, $Text -join "`t") -Encoding UTF8
    } catch {}
}

# The new program calls this once it is up: writes the 'started' line the updater waits for and removes the 'replacement in progress' flag.
function Confirm-UpdateStarted([string]$Root, [string]$Version) {
    Add-UpdateLogLine $Root 'started' '' $Version
    try { $f = Join-Path $Root 'temp\update\applying.json'; if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } } catch {}
}

# Versions that were rolled back (from logs\update.log).
function Get-UpdateRolledBackVersions([string]$Root) {
    $p = Join-Path $Root 'logs\update.log'; if (-not (Test-Path -LiteralPath $p)) { return @() }
    @(Get-Content $p -Encoding UTF8 | ForEach-Object { $c = $_ -split "`t"; if ($c.Count -ge 4 -and $c[1] -eq 'rolledback') { $c[3] } } | Select-Object -Unique)
}

# After a rollback, once: the sentence for the version the program is back on, else $null.
function Get-UpdateRollbackNotice([string]$Root, [string]$Version) {
    $p = Join-Path $Root 'logs\update.log'; if (-not (Test-Path -LiteralPath $p)) { return $null }
    $lines = @(Get-Content $p -Encoding UTF8 | Where-Object { $_ })
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $c = $lines[$i] -split "`t"; if ($c.Count -lt 4) { continue }
        if ($c[1] -eq 'rbshown' -and $c[2] -eq $Version) { return $null }
        if ($c[1] -eq 'rolledback' -and $c[2] -eq $Version) {
            Add-UpdateLogLine $Root 'rbshown' $Version $c[3]
            return "새 버전 $($c[3])이 켜지지 않아 이전 버전으로 되돌렸습니다."
        }
    }
    $null
}

# The argument list for Update-Apply.ps1 (the old argument names stay valid).
function New-UpdateApplyArgs([string]$ApplyPath, [string]$Root, $Pkg, [int]$ProcId, [string]$Old, [string]$New, [string]$Note) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $ApplyPath + '"'), '-Root', ('"' + $Root + '"'), '-NewDir', ('"' + $Pkg.Dir + '"'), '-WaitPid', $ProcId, '-OldVersion', $Old, '-NewVersion', $New)
    if ($Pkg.ToolsDir) { $a += @('-ToolsDir', ('"' + $Pkg.ToolsDir + '"')) }
    $a += @('-Note', ('"' + (("$Note" -replace '"', "'") -replace '\\+$', '') + '"'))
    $a
}
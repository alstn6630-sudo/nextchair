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
function Get-UpdateOffer($Cfg, [string]$Current, [scriptblock]$Http = $null, [scriptblock]$Log = { param($m) }, [switch]$Force) {
    if (-not $Cfg -or -not "$($Cfg.Repo)".Trim()) { return $null }
    if (-not $Force -and -not $Cfg.Check) { return $null }
    $rel = Get-LatestRelease "$($Cfg.Repo)".Trim() $Http $Log
    if ($rel -and (Compare-AppVersion $rel.Version $Current) -gt 0) { $rel } else { $null }
}

# ---- apply part (F9) ----

function Get-UpdateSha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower() }

# The step before anything is downloaded: stop the EMR work (case reading, lookup) and make sure the EMR was put back. $false = do not update.
function Invoke-UpdatePrepare([string]$Root, [scriptblock]$StopEmrWork) {
    try { [bool](& $StopEmrWork) } catch { $false }
}

# Downloads the body zip (+ .sha256), checks it, unpacks to <Root>\temp\update\new and checks the required files. The tools zip comes only
# when tools\cua-driver\VERSION differs from the installed one. Returns { Dir; ToolsDir }; any problem removes temp\update and throws.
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
        if (-not $a -or -not $h) { throw "release file missing: $name" }
        $zip = Join-Path $tmp $name; $shaf = $zip + '.sha256'
        & $Download $a.Url $zip; & $Download $h.Url $shaf
        $want = ((Get-Content -LiteralPath $shaf -Raw -Encoding UTF8) -split '\s+' | Where-Object { $_ } | Select-Object -First 1).ToLower()
        if ($want -ne (Get-UpdateSha $zip)) { throw "hash mismatch: $name" }
        $zip }
    $unpack = { param($zip, $dest)
        $z = [IO.Compression.ZipFile]::OpenRead($zip)
        try { foreach ($e in $z.Entries) { if ($e.FullName -match '(^|[\\/])\.\.([\\/]|$)' -or [IO.Path]::IsPathRooted($e.FullName)) { throw 'unsafe path in zip' } } } finally { $z.Dispose() }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
        $top = @(Get-ChildItem $dest -Force); if ($top.Count -eq 1 -and $top[0].PSIsContainer) { $top[0].FullName } else { $dest } }
    try {
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        [void](New-Item -ItemType Directory -Path $tmp -Force)
        $body = @($Offer.Assets | Where-Object { $_.Name -match '^nextchair-v?\d[\d.]*\.zip$' }) | Select-Object -First 1
        if (-not $body) { throw 'no program zip in the release' }
        $zip = & $fetch $body.Name
        $dir = & $unpack $zip (Join-Path $tmp 'new')
        foreach ($req in 'ui\App.ps1', 'NextChair.cmd') { if (-not (Test-Path (Join-Path $dir $req))) { throw "required file missing in the new version: $req" } }
        $toolsDir = $null
        $vf = Join-Path $dir 'tools\cua-driver\VERSION'; $cf = Join-Path $Root 'tools\cua-driver\VERSION'
        $newTools = if (Test-Path $vf) { (Get-Content $vf -Raw -Encoding UTF8).Trim() } else { '' }
        $curTools = if (Test-Path $cf) { (Get-Content $cf -Raw -Encoding UTF8).Trim() } else { '' }
        $toolAsset = @($Offer.Assets | Where-Object { $_.Name -match '^cua-driver-v?\d.*\.zip$' }) | Select-Object -First 1
        if ($newTools -and $newTools -ne $curTools -and $toolAsset) {
            $tz = & $fetch $toolAsset.Name
            $toolsDir = & $unpack $tz (Join-Path $tmp 'tools')
            if (-not (Test-Path (Join-Path $toolsDir 'tools\cua-driver'))) { throw 'tools zip has no tools\cua-driver' }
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
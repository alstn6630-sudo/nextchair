# Test-PublicSafe.ps1 - fails (exit 1) when a file or a zip entry contains a word of the forbidden list (real names, hospital, e-mail ...).
#   powershell -File tools\Test-PublicSafe.ps1 -Path <folder|zip> -Forbidden <file> [-UseGit]
# Prints only 'path:line' (zips: 'zip!entry:line'), never the line or the word. -UseGit: scan what git would commit (tracked + untracked, minus ignored).
# Binary files (exe dll node png ... or any file with a NUL byte) are skipped.
param([string]$Path = '', [string]$Forbidden = '', [switch]$UseGit)

$script:PsBinaryExt = '.exe', '.dll', '.node', '.png', '.jpg', '.jpeg', '.gif', '.ico', '.bmp', '.pdf', '.pyd', '.so', '.7z', '.gz'

function Get-ForbiddenWords([string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { throw "forbidden list not found: $File" }
    $w = @(Get-Content -LiteralPath $File -Encoding UTF8 | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    if (-not $w.Count) { throw 'forbidden list is empty' }
    $w
}

# Line numbers (1-based) of the lines of $Bytes that contain a word; $null for binary content.
function Find-ForbiddenLines([byte[]]$Bytes, [string[]]$Words) {
    if ($Bytes.Length -eq 0) { return @() }
    # UTF-16 text (BOM FF FE / FE FF) is full of NUL bytes: decode it instead of calling it binary
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) { $text = [Text.Encoding]::Unicode.GetString($Bytes) }
    elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFE -and $Bytes[1] -eq 0xFF) { $text = [Text.Encoding]::BigEndianUnicode.GetString($Bytes) }
    else {
        foreach ($b in $Bytes) { if ($b -eq 0) { return $null } }
        $text = [Text.Encoding]::UTF8.GetString($Bytes)
    }
    $hits = New-Object System.Collections.Generic.List[int]; $i = 0
    foreach ($line in ($text -split "`r?`n")) {
        $i++
        foreach ($w in $Words) { if ($line.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits.Add($i); break } }
    }
    , $hits.ToArray()
}

# Returns the 'location:line' strings; scans a folder (or git file list) or a zip.
function Test-PublicSafe([string]$Path, [string]$Forbidden, [switch]$UseGit) {
    $words = Get-ForbiddenWords $Forbidden
    $out = New-Object System.Collections.Generic.List[string]
    if ((Test-Path -LiteralPath $Path -PathType Leaf) -and $Path -like '*.zip') {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Path).Path)
        try {
            foreach ($e in $z.Entries) {
                if (-not $e.Name) { continue }
                foreach ($w in $words) { if ($e.FullName.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $out.Add("$(Split-Path $Path -Leaf)!$($e.FullName):0"); break } }   # the file name itself
                if ($script:PsBinaryExt -contains [IO.Path]::GetExtension($e.Name).ToLower()) { continue }
                $ms = New-Object IO.MemoryStream; $s = $e.Open(); try { $s.CopyTo($ms) } finally { $s.Dispose() }
                $hits = Find-ForbiddenLines $ms.ToArray() $words
                foreach ($h in @($hits)) { if ($null -ne $h) { $out.Add("$(Split-Path $Path -Leaf)!$($e.FullName):$h") } }
            }
        } finally { $z.Dispose() }
        return $out.ToArray()
    }
    $single = (Test-Path -LiteralPath $Path -PathType Leaf)   # one file (e.g. the release notes)
    $base = if ($single) { Split-Path (Resolve-Path -LiteralPath $Path).Path -Parent } else { (Resolve-Path -LiteralPath $Path).Path.TrimEnd('\') }
    $files = if ($single) { @(Split-Path $Path -Leaf) } elseif ($UseGit) {
        $oe = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.Encoding]::UTF8   # git prints UTF-8 paths
        Push-Location $base
        try { $raw = (git -c core.quotepath=false ls-files -co --exclude-standard -z | Out-String); if ($LASTEXITCODE -ne 0) { throw 'git ls-files failed (is the folder a git repository?)' }; @($raw -split [char]0 | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() -replace '/', '\' }) }
        finally { Pop-Location; [Console]::OutputEncoding = $oe }
    } else { @(Get-ChildItem -LiteralPath $base -Recurse -File -Force | ForEach-Object { $_.FullName.Substring($base.Length + 1) }) }
    foreach ($rel in $files) {
        $full = Join-Path $base $rel; if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
        foreach ($w in $words) { if ($rel.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $out.Add("${rel}:0"); break } }
        if ($script:PsBinaryExt -contains [IO.Path]::GetExtension($rel).ToLower()) { continue }
        if ((Get-Item -LiteralPath $full).Length -gt 20MB) { continue }
        $hits = Find-ForbiddenLines ([IO.File]::ReadAllBytes($full)) $words
        foreach ($h in @($hits)) { if ($null -ne $h) { $out.Add("${rel}:$h") } }
    }
    $out.ToArray()
}

if ($Path -and $Forbidden) {
    try { $r = @(Test-PublicSafe -Path $Path -Forbidden $Forbidden -UseGit:$UseGit) } catch { Write-Output ("public-safe check could not run: " + $_.Exception.Message); exit 2 }
    if ($r.Count) { $r | ForEach-Object { Write-Output $_ }; Write-Output ("public-safe check FAILED: {0} hit(s)" -f $r.Count); exit 1 }
    Write-Output 'public-safe check passed'; exit 0
}
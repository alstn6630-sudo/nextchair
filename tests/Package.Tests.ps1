# Package tests (WP4c): the zips are built from a temp git repository (git ls-files); fake cua files with a matching SHA256SUMS. Takes a while.
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig
$repoRootForIgnore = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference = 'Stop'
$git = { param($dir, [string[]]$a) $o = & git -C $dir -c user.name=t -c user.email=t@t.t @a 2>&1; if ($LASTEXITCODE -ne 0) { throw "git $($a -join ' '): $o" }; $o }
function New-PkgRepo {
    $r = Join-Path $env:TEMP ('pkgrepo_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $r | Out-Null
    foreach ($d in 'core', 'io', 'ui', 'tools', 'config') { Copy-Item (Join-Path $root $d) (Join-Path $r $d) -Recurse }
    foreach ($f in 'NextChair.cmd', 'run.cmd', 'Restore-Previous.cmd', 'README.md') { if (Test-Path (Join-Path $root $f)) { Copy-Item (Join-Path $root $f) $r } }
    Copy-Item (Join-Path $repoRootForIgnore '.gitignore') $r
    # user files that must never be packed, even if they sit in the folder
    foreach ($f in 'settings.json', 'doctors.json', 'update.json') { [IO.File]::WriteAllText((Join-Path $r "config\$f"), '{}') }
    # fake cua binaries + matching SHA256SUMS (the real ones are not in git)
    $cua = Join-Path $r 'tools\cua-driver'; New-Item -ItemType Directory $cua -Force | Out-Null
    $sums = @()
    foreach ($n in 'cua-driver.exe', 'cua-driver-uia.exe', 'cua_driver_sdk.dll') { [IO.File]::WriteAllText((Join-Path $cua $n), "fake $n"); $sums += ((Get-FileHash (Join-Path $cua $n) -Algorithm SHA256).Hash.ToLower() + '  ' + $n) }
    [IO.File]::WriteAllText((Join-Path $cua 'SHA256SUMS'), ($sums -join "`n") + "`n")
    [IO.File]::WriteAllText((Join-Path $cua 'VERSION'), '0.0.1-test')
    & $git $r @('init', '-q') | Out-Null; & $git $r @('add', '-A') | Out-Null; & $git $r @('commit', '-q', '-m', 'x') | Out-Null
    $r
}
function Invoke-Pkg([string]$Repo, [string]$Out, [string[]]$More = @()) {
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $msg = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Repo 'tools\Package.ps1') -Version '9.9.9' -OutDir $Out @More 2>&1
    $code = $LASTEXITCODE; $ErrorActionPreference = $eap
    @{ Code = $code; Text = ($msg | Out-String) }
}
function Get-Names([string]$z) { $f = [IO.Compression.ZipFile]::OpenRead($z); try { @($f.Entries | ForEach-Object { $_.FullName }) } finally { $f.Dispose() } }
$tmps = @()
try {
    $repo = New-PkgRepo; $tmps += $repo; $out = Join-Path $repo 'dist_out'
    [IO.File]::WriteAllText((Join-Path $repo 'core\Untracked.ps1'), 'x')   # not tracked: must not be packed
    $r = Invoke-Pkg $repo $out
    T 'pkg-built' $r.Code 0
    $zips = @(Get-ChildItem $out -Filter '*.zip' | ForEach-Object Name | Sort-Object { $_ } -CaseSensitive)
    T 'pkg-four-zips' $zips @('cua-driver-0.0.1-test.zip', 'nextchair-9.9.9.zip', 'nextchair-9.9.9-full.zip', 'nextchair-full.zip')
    $body = Get-Names "$out\nextchair-9.9.9.zip"; $full = Get-Names "$out\nextchair-9.9.9-full.zip"; $tools = Get-Names "$out\cua-driver-0.0.1-test.zip"
    T 'pkg-slash-names' @(@(@($body + $full + $tools) | Where-Object { $_ -match '\\' }).Count, @(@($body + $full + $tools) | Where-Object { $_ -notmatch '^nextchair/' }).Count) @(0, 0)
    T 'pkg-from-git-only' @(($full -contains 'nextchair/core/Untracked.ps1'), ($full -contains 'nextchair/core/Core.ps1')) @($false, $true)
    $priv = '(^|/)(data|backup|docs|tests)/|\.tsv$|credential\.dat$|login_refused\.flag$|(^|/)config/(settings|doctors|columns|update)\.json$'
    T 'pkg-no-private' @(@(@($body + $full + $tools) | Where-Object { $_ -match $priv }).Count) @(0)
    T 'pkg-defaults-present' @(@($body | Where-Object { $_ -match 'config/(settings|doctors|update)\.default\.json$' }).Count) @(3)
    T 'pkg-body-has-app' @(($body -contains 'nextchair/ui/App.ps1'), ($body -contains 'nextchair/NextChair.cmd'), ($body -contains 'nextchair/tools/Update-Apply.ps1'), ($body -contains 'nextchair/tools/Restore-Previous.ps1'), ($body -contains 'nextchair/Restore-Previous.cmd'), ($body -contains 'nextchair/tools/cua-driver/VERSION')) @($true, $true, $true, $true, $true, $true)
    T 'pkg-body-no-cua-exe' @(@($body | Where-Object { $_ -match 'cua-driver/.*\.(exe|dll|node)$' }).Count) @(0)
    T 'pkg-full-has-cua-exe' @(($full -contains 'nextchair/tools/cua-driver/cua-driver.exe'), ($full -contains 'nextchair/tools/cua-driver/cua_driver_sdk.dll')) @($true, $true)
    T 'pkg-tools-zip' @(($tools -contains 'nextchair/tools/cua-driver/cua-driver.exe'), ($tools -contains 'nextchair/tools/cua-driver/VERSION'), @($tools | Where-Object { $_ -match '/ui/' }).Count) @($true, $true, 0)
    T 'pkg-no-dev-tools' @(@(@($body + $full) | Where-Object { $_ -match 'tools/(Package|Release|Test-PublicSafe|Show-TimetableDemo|Add-Bom|Install-Hooks)\.ps1$' }).Count) @(0)
    T 'pkg-fixed-full-asset' @(((Get-FileHash "$out\nextchair-full.zip").Hash -eq (Get-FileHash "$out\nextchair-9.9.9-full.zip").Hash), ((Get-Content "$out\nextchair-full.zip.sha256" -Raw) -match '  nextchair-full\.zip')) @($true, $true)
    $okSha = $true
    foreach ($z in $zips) { $w = ((Get-Content "$out\$z.sha256" -Raw) -split '\s+')[0]; if ($w -ne (Get-FileHash "$out\$z" -Algorithm SHA256).Hash.ToLower()) { $okSha = $false } }
    T 'pkg-sha' $okSha $true
    T 'pkg-logs-temp-dirs' @(($body -contains 'nextchair/logs/'), ($body -contains 'nextchair/temp/')) @($true, $true)
    # an update-style unpack works with the body zip alone
    $x = Join-Path $env:TEMP ('pkgx_' + [guid]::NewGuid().ToString('N')); $tmps += $x; [IO.Compression.ZipFile]::ExtractToDirectory("$out\nextchair-9.9.9.zip", $x)
    T 'pkg-unpacked-required' @((Test-Path "$x\nextchair\ui\App.ps1"), (Test-Path "$x\nextchair\NextChair.cmd")) @($true, $true)

    # dirty tree refused, -AllowDirty accepted
    [IO.File]::AppendAllText((Join-Path $repo 'README.md'), 'edit')
    $rd = Invoke-Pkg $repo (Join-Path $repo 'dist_out2'); T 'pkg-dirty-refused' @(($rd.Code -ne 0), ($rd.Text -match 'uncommitted')) @($true, $true)
    $ra = Invoke-Pkg $repo (Join-Path $repo 'dist_out3') @('-AllowDirty'); T 'pkg-allow-dirty' $ra.Code 0
    # a cua file that no longer matches SHA256SUMS is refused
    $repo2 = New-PkgRepo; $tmps += $repo2
    [IO.File]::WriteAllText((Join-Path $repo2 'tools\cua-driver\cua-driver.exe'), 'tampered')
    $rm = Invoke-Pkg $repo2 (Join-Path $repo2 'o'); T 'pkg-cua-sums-mismatch-refused' @(($rm.Code -ne 0), ($rm.Text -match 'SHA256SUMS')) @($true, $true)
    # a script without BOM is refused
    $repo3 = New-PkgRepo; $tmps += $repo3
    [IO.File]::WriteAllText((Join-Path $repo3 'io\NoBom.ps1'), 'x', (New-Object Text.UTF8Encoding $false)); & $git $repo3 @('add', '-A') | Out-Null; & $git $repo3 @('commit', '-q', '-m', 'y') | Out-Null
    $rb = Invoke-Pkg $repo3 (Join-Path $repo3 'o'); T 'pkg-bom-check' @(($rb.Code -ne 0), ($rb.Text -match 'no BOM')) @($true, $true)
    # no git repository: refused
    $plain = Join-Path $env:TEMP ('pkgplain_' + [guid]::NewGuid().ToString('N')); $tmps += $plain; New-Item -ItemType Directory $plain | Out-Null; Copy-Item (Join-Path $root 'tools') (Join-Path $plain 'tools') -Recurse; Copy-Item (Join-Path $root 'ui') (Join-Path $plain 'ui') -Recurse
    $rp = Invoke-Pkg $plain (Join-Path $plain 'o'); T 'pkg-no-git-refused' @(($rp.Code -ne 0), ($rp.Text -match 'git')) @($true, $true)
} finally { foreach ($p in $tmps) { if (Test-Path $p) { Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue } } }
Complete-Tests

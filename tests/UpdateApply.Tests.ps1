# Update apply tests (F9 apply part): package download/verify, apply with backup, keep user files, rollback. Temp folders only; no network.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'io\Update.ps1'); . (Join-Path $root 'tools\Update-Apply.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
$enc = New-Object Text.UTF8Encoding $true
function W([string]$Path, [string]$Text) { $d = Split-Path $Path -Parent; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }; [IO.File]::WriteAllText($Path, $Text, $enc) }
function Get-Txt([string]$Path) { [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) }
$tmps = @()
function New-Tmp { $p = Join-Path $env:TEMP ('updt_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $p | Out-Null; $script:tmps += $p; $p }
# an installed (old) program folder
function New-OldTree([string]$ver = '1.0') {
    $r = New-Tmp
    W "$r\ui\App.ps1" "old app $ver"; W "$r\ui\Gone.ps1" 'only in old'; W "$r\core\Core.ps1" 'old core'; W "$r\io\X.ps1" 'old io'
    W "$r\NextChair.cmd" 'old cmd'; W "$r\run.cmd" 'old run'; W "$r\README.md" 'old readme'
    W "$r\tools\Package.ps1" 'old pkg'; W "$r\tools\cua-driver\cua.exe" 'old cua'; W "$r\tools\cua-driver\VERSION" '0.1'
    W "$r\config\holidays.json" '{"old":1}'; W "$r\config\treatments.json" '{"mine":"edited"}'
    W "$r\config\settings.json" '{"emr":{"doctorName":"ZZ의사"},"keep":5}'; W "$r\config\settings.default.json" '{"emr":{"doctorName":""},"keep":1}'
    W "$r\config\doctors.json" '{"mine":1}'; W "$r\config\columns.json" '{"mine":2}'; W "$r\config\update.json" '{"repo":"me/nextchair","check":true}'
    W "$r\config\credential.dat" 'secret'; W "$r\data\cases.tsv" 'patients'; W "$r\logs\x.log" 'log'
    $r
}
# a new version's extracted tree
function New-NewTree([string]$toolsVer = '0.1') {
    $r = New-Tmp
    W "$r\ui\App.ps1" 'NEW app'; W "$r\core\Core.ps1" 'NEW core'; W "$r\io\X.ps1" 'NEW io'; W "$r\io\Y.ps1" 'NEW y'
    W "$r\NextChair.cmd" 'NEW cmd'; W "$r\run.cmd" 'NEW run'; W "$r\README.md" 'NEW readme'
    W "$r\tools\Update-Apply.ps1" 'NEW applier'; W "$r\tools\cua-driver\VERSION" $toolsVer
    W "$r\config\holidays.json" '{"new":1}'; W "$r\config\treatments.json" '{"shipped":1}'
    W "$r\config\settings.default.json" '{"emr":{"doctorName":"","extra":2},"keep":9,"x":1}'
    W "$r\config\doctors.default.json" '{"version":2,"doctors":[],"last":""}'; W "$r\config\update.default.json" '{"repo":"me/nextchair","check":true}'
    $r
}
# ---- apply ----
$old = New-OldTree; $new = New-NewTree
$ok = Invoke-UpdateApply -Root $old -NewDir $new -OldVersion '1.0' -NewVersion '1.1' -Note '고친 점' -NoRestart
T 'upd-apply-ok' $ok $true
T 'upd-replace-code' @((Get-Txt "$old\ui\App.ps1"), (Get-Txt "$old\core\Core.ps1"), (Get-Txt "$old\io\Y.ps1"), (Get-Txt "$old\NextChair.cmd"), (Get-Txt "$old\README.md"), (Get-Txt "$old\config\holidays.json")) @('NEW app', 'NEW core', 'NEW y', 'NEW cmd', 'NEW readme', '{"new":1}')
T 'upd-removes-stale-code-file' (Test-Path "$old\ui\Gone.ps1") $false
T 'upd-keep-user-files' @((Get-Txt "$old\config\treatments.json"), (Get-Txt "$old\config\doctors.json"), (Get-Txt "$old\config\columns.json"), (Get-Txt "$old\config\update.json"), (Get-Txt "$old\config\credential.dat"), (Get-Txt "$old\data\cases.tsv"), (Get-Txt "$old\logs\x.log")) @('{"mine":"edited"}', '{"mine":1}', '{"mine":2}', '{"repo":"me/nextchair","check":true}', 'secret', 'patients', 'log')
$s = (Get-Txt "$old\config\settings.json") | ConvertFrom-Json
T 'upd-settings-merge' @($s.x, $s.keep, $s.emr.doctorName, $s.emr.extra) @(1, 5, 'ZZ의사', 2)
T 'upd-default-files-new' @(((Get-Txt "$old\config\settings.default.json") -match '"x"'), (Test-Path "$old\config\doctors.default.json")) @($true, $true)
T 'upd-backup' @((Get-Txt "$old\backup\1.0\ui\App.ps1"), (Get-Txt "$old\backup\1.0\config\treatments.json"), (Test-Path "$old\backup\1.0\NextChair.cmd")) @('old app 1.0', '{"mine":"edited"}', $true)
T 'upd-tools-untouched-when-no-toolsdir' (Get-Txt "$old\tools\cua-driver\cua.exe") 'old cua'
T 'upd-tools-code-replaced' (Test-Path "$old\tools\Update-Apply.ps1") $true
$lg = @(Get-Content "$old\logs\update.log" -Encoding UTF8)
T 'upd-log-ok' @(($lg[-1] -split "`t")[1], ($lg[-1] -split "`t")[2], ($lg[-1] -split "`t")[3], ($lg[-1] -split "`t")[4]) @('ok', '1.0', '1.1', '고친 점')
# only two backups are kept
foreach ($v in '1.1', '1.2') { $nt = New-NewTree; [void](Invoke-UpdateApply -Root $old -NewDir $nt -OldVersion $v -NewVersion "$v.9" -NoRestart); Start-Sleep -Milliseconds 30 }
T 'upd-backup-keeps-two' @((Get-ChildItem "$old\backup" -Directory | Sort-Object Name | ForEach-Object Name)) @('1.1', '1.2')
# tools come along when a tools dir is given
$old2 = New-OldTree; $new2 = New-NewTree '0.2'; $tdir = New-Tmp; W "$tdir\tools\cua-driver\cua.exe" 'NEW cua'; W "$tdir\tools\cua-driver\VERSION" '0.2'
[void](Invoke-UpdateApply -Root $old2 -NewDir $new2 -ToolsDir $tdir -OldVersion '1.0' -NewVersion '1.1' -NoRestart)
T 'upd-tools-replaced' @((Get-Txt "$old2\tools\cua-driver\cua.exe"), (Get-Txt "$old2\tools\cua-driver\VERSION"), (Test-Path "$old2\backup\1.0\tools\cua-driver\cua.exe")) @('NEW cua', '0.2', $true)
# a repo that was empty gets the new default
$old3 = New-OldTree; W "$old3\config\update.json" '{"repo":"","check":true}'; $new3 = New-NewTree
[void](Invoke-UpdateApply -Root $old3 -NewDir $new3 -OldVersion '1.0' -NewVersion '1.1' -NoRestart)
T 'upd-empty-repo-filled' ((Get-Txt "$old3\config\update.json") | ConvertFrom-Json).repo 'me/nextchair'
# ---- rollback: one old file is held open (read-only share) so it cannot be overwritten ----
$old4 = New-OldTree; $new4 = New-NewTree
$fs = New-Object IO.FileStream("$old4\io\X.ps1", 'Open', 'Read', 'Read')
try { $r4 = Invoke-UpdateApply -Root $old4 -NewDir $new4 -OldVersion '1.0' -NewVersion '1.1' -NoRestart } finally { $fs.Dispose() }
T 'upd-apply-copy-fail-rollback' @($r4, (Get-Txt "$old4\ui\App.ps1"), (Get-Txt "$old4\core\Core.ps1"), (Get-Txt "$old4\io\X.ps1"), (Test-Path "$old4\io\Y.ps1"), (Get-Txt "$old4\README.md")) @($false, 'old app 1.0', 'old core', 'old io', $false, 'old readme')
$lg4 = @(Get-Content "$old4\logs\update.log" -Encoding UTF8)
T 'upd-fail-logged' @(($lg4[-1] -split "`t")[1], ((($lg4[-1] -split "`t")[4]).Length -gt 0)) @('fail', $true)
T 'upd-fail-keeps-user' @((Get-Txt "$old4\config\settings.json"), (Get-Txt "$old4\data\cases.tsv")) @('{"emr":{"doctorName":"ZZ의사"},"keep":5}', 'patients')
# ---- prepare ----
$script:stopCalled = 0
T 'upd-stops-worker-first' @((Invoke-UpdatePrepare $old { $script:stopCalled++; $true }), $script:stopCalled) @($true, 1)
T 'upd-restore-fail-cancels' (Invoke-UpdatePrepare $old { $false }) $false
T 'upd-prepare-throws-cancels' (Invoke-UpdatePrepare $old { throw 'x' }) $false
# ---- package: download + verify ----
function New-ZipFrom([string]$Dir, [string]$Zip, [string]$Top = 'nextchair') {
    $stage = New-Tmp; Copy-Item $Dir "$stage\$Top" -Recurse; if (Test-Path $Zip) { Remove-Item $Zip }; [IO.Compression.ZipFile]::CreateFromDirectory($stage, $Zip)
}
function Get-Sha([string]$f) { (Get-FileHash $f -Algorithm SHA256).Hash.ToLower() }
$pkgRoot = New-OldTree; $newSrc = New-NewTree '0.2'; $web = New-Tmp
New-ZipFrom $newSrc "$web\nextchair-1.1.zip"; W "$web\nextchair-1.1.zip.sha256" ((Get-Sha "$web\nextchair-1.1.zip") + '  nextchair-1.1.zip')
$toolSrc = New-Tmp; W "$toolSrc\tools\cua-driver\cua.exe" 'NEW cua'; W "$toolSrc\tools\cua-driver\VERSION" '0.2'
New-ZipFrom $toolSrc "$web\cua-driver-0.2.zip"; W "$web\cua-driver-0.2.zip.sha256" ((Get-Sha "$web\cua-driver-0.2.zip") + '  cua-driver-0.2.zip')
$assets = @('nextchair-1.1.zip', 'nextchair-1.1.zip.sha256', 'cua-driver-0.2.zip', 'cua-driver-0.2.zip.sha256', 'nextchair-full-1.1.zip') | ForEach-Object { [pscustomobject]@{ Name = $_; Url = "http://fake/$_" } }
$offer = [pscustomobject]@{ Version = '1.1'; Notes = 'n'; Assets = $assets }
$script:dl = @()
$dlOk = { param($url, $dest) $script:dl += (Split-Path $url -Leaf); Copy-Item (Join-Path $web (Split-Path $url -Leaf)) $dest -Force }
$pk = Save-UpdatePackage $offer $pkgRoot $dlOk
T 'upd-package-ok' @((Test-Path "$($pk.Dir)\ui\App.ps1"), (Test-Path "$($pk.Dir)\NextChair.cmd"), [bool]$pk.ToolsDir, (Test-Path "$($pk.ToolsDir)\tools\cua-driver\cua.exe")) @($true, $true, $true, $true)
T 'upd-downloads-no-full' @($script:dl | Where-Object { $_ -like '*full*' }).Count 0
Remove-Item "$pkgRoot\temp" -Recurse -Force -ErrorAction SilentlyContinue
# tools only when their version changed
W "$pkgRoot\tools\cua-driver\VERSION" '0.2'; $script:dl = @()
$pk2 = Save-UpdatePackage $offer $pkgRoot $dlOk
T 'upd-tools-only-when-changed' @($pk2.ToolsDir, @($script:dl | Where-Object { $_ -like '*cua-driver*' }).Count) @($null, 0)
Remove-Item "$pkgRoot\temp" -Recurse -Force -ErrorAction SilentlyContinue
# hash mismatch
W "$web\nextchair-1.1.zip.sha256" ('0' * 64 + '  x')
$before = (Get-ChildItem $pkgRoot -Recurse -File | ForEach-Object { $_.FullName + $_.Length }) -join '|'
$e1 = try { Save-UpdatePackage $offer $pkgRoot $dlOk; $null } catch { $_.Exception.Message }
T 'upd-hash-mismatch' @([bool]$e1, (Test-Path "$pkgRoot\temp\update"), (((Get-ChildItem $pkgRoot -Recurse -File | ForEach-Object { $_.FullName + $_.Length }) -join '|') -eq $before)) @($true, $false, $true)
# partial download
$dlBad = { param($url, $dest) if ($url -like '*cua-driver*') { throw 'cut' }; Copy-Item (Join-Path $web (Split-Path $url -Leaf)) $dest -Force }
W "$web\nextchair-1.1.zip.sha256" ((Get-Sha "$web\nextchair-1.1.zip") + '  nextchair-1.1.zip'); W "$pkgRoot\tools\cua-driver\VERSION" '0.1'
$e2 = try { Save-UpdatePackage $offer $pkgRoot $dlBad; $null } catch { $_.Exception.Message }
T 'upd-download-partial' @([bool]$e2, (Test-Path "$pkgRoot\temp\update"), (Get-Txt "$pkgRoot\ui\App.ps1")) @($true, $false, 'old app 1.0')
# a zip without the required files
$bad = New-Tmp; W "$bad\readme.txt" 'x'; New-ZipFrom $bad "$web\nextchair-1.1.zip"; W "$web\nextchair-1.1.zip.sha256" ((Get-Sha "$web\nextchair-1.1.zip") + '  a')
$e3 = try { Save-UpdatePackage $offer $pkgRoot $dlOk; $null } catch { $_.Exception.Message }
T 'upd-missing-required' @([bool]$e3, (Test-Path "$pkgRoot\temp\update")) @($true, $false)
# no body asset in the release
$e4 = try { Save-UpdatePackage ([pscustomobject]@{ Version = '1.1'; Notes = ''; Assets = @() }) $pkgRoot $dlOk; $null } catch { $_.Exception.Message }
T 'upd-no-asset' @([bool]$e4) @($true)
# ---- "just updated" note, shown once ----
$o5 = New-OldTree; [void](Invoke-UpdateApply -Root $o5 -NewDir (New-NewTree) -OldVersion '1.0' -NewVersion '1.1' -Note "첫 줄`n둘째" -NoRestart)
T 'upd-note-once' @((Get-UpdateJustApplied $o5 '1.1'), (Get-UpdateJustApplied $o5 '1.1'), (Get-UpdateJustApplied $o5 '1.0')) @('첫 줄', $null, $null)
foreach ($x in $tmps) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue }
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n UPDATE APPLY CHECKS PASSED" -ForegroundColor Green }
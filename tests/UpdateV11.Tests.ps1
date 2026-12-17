# WP4 tests: offer rules, package checks, apply with timestamped backup / start check / rollback, restore. Temp folders and fake downloads only.
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig; $testRoot = $root
. (Join-Path $root 'io\Update.ps1'); . (Join-Path $root 'tools\Update-Apply.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference = 'Stop'
$enc = New-Object Text.UTF8Encoding $true
function W([string]$Path, [string]$Text) { $d = Split-Path $Path -Parent; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }; [IO.File]::WriteAllText($Path, $Text, $enc) }
function Get-Txt([string]$Path) { [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) }
$tmps = @()
function New-Tmp { $p = Join-Path $env:TEMP ('upd11_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $p | Out-Null; $script:tmps += $p; $p }

# ---- offer rules ----
$http = { param($u) [pscustomobject]@{ tag_name = 'v1.1.0'; body = "Fixes`nmin-from: 1.0.4"; assets = @() } }
$cfgOn = [pscustomobject]@{ Repo = 'gaga/nextchair'; Check = $true }
$o = Get-UpdateOffer $cfgOn '1.0.3' $http
T 'offer-min-from-manual' @($o.Version, $o.RequiresManual) @('1.1.0', $true)
$o = Get-UpdateOffer $cfgOn '1.0.4' $http
T 'offer-min-from-ok' @($o.Version, $o.RequiresManual) @('1.1.0', $false)
T 'offer-skip-rolledback-auto' ($null -eq (Get-UpdateOffer $cfgOn '1.0.4' $http -SkipVersions @('1.1.0'))) $true
T 'offer-skip-shown-manual' @((Get-UpdateOffer $cfgOn '1.0.4' $http -SkipVersions @('1.1.0') -Force).Version) @('1.1.0')

# ---- apply args, started line, rollback notice ----
$a = @(New-UpdateApplyArgs 'C:\t\Update-Apply.ps1' 'C:\app' ([pscustomobject]@{ Dir = 'C:\new'; ToolsDir = 'C:\tools' }) 123 '1.0.4' '1.1.0' 'Note "x"\')
T 'apply-args-built' @(($a -contains '-WaitPid'), ($a -contains '"C:\new"'), ($a -contains '-ToolsDir'), ($a[-1] -notmatch '\\"$'), ($a -contains '-NewVersion')) @($true, $true, $true, $true, $true)
$r = New-Tmp
W "$r\temp\update\applying.json" '{}'
Confirm-UpdateStarted $r '1.1.0'
$last = @(Get-Content "$r\logs\update.log" -Encoding UTF8)[-1] -split "`t"
T 'started-confirm-line' @($last[1], $last[3], (Test-Path "$r\temp\update\applying.json")) @('started', '1.1.0', $false)
W "$r\logs\update.log" ("2027-01-01 10:00:00`trolledback`t1.0.4`t1.1.0`tstart-timeout`r`n")
$n1 = Get-UpdateRollbackNotice $r '1.0.4'; $n2 = Get-UpdateRollbackNotice $r '1.0.4'
T 'rollback-notice-once' @(([bool]$n1 -and $n1 -match '1\.1\.0'), $n2) @($true, $null)
T 'rollback-skip-versions' @((Get-UpdateRolledBackVersions $r)) @('1.1.0')

# ---- package checks (fake downloads) ----
function New-PkgZip([string]$Dir, [string]$AppVer, [string]$ToolVer) {
    $s = New-Tmp; $top = Join-Path $s 'nextchair'
    W "$top\ui\App.ps1" 'app'; W "$top\ui\AppInfo.ps1" "`$script:AppVersion = '$AppVer'"; W "$top\NextChair.cmd" 'cmd'; W "$top\tools\cua-driver\VERSION" $ToolVer
    $z = Join-Path $Dir "nextchair-$AppVer.zip"; [IO.Compression.ZipFile]::CreateFromDirectory($s, $z, 'Optimal', $false); $z
}
function New-Offer([string]$Ver, [string[]]$Names, [string]$Dir) {
    $assets = foreach ($n in $Names) { [pscustomobject]@{ Name = $n; Url = "https://x/$n" } }
    [pscustomobject]@{ Version = $Ver; Notes = ''; Assets = @($assets) }
}
$dl = New-Tmp
$z110 = New-PkgZip $dl '1.1.0' '0.1'
$sha = (Get-FileHash $z110 -Algorithm SHA256).Hash.ToLower()
W "$dl\nextchair-1.1.0.zip.sha256" "$sha  nextchair-1.1.0.zip"
Copy-Item $z110 "$dl\nextchair-full.zip"; W "$dl\nextchair-full.zip.sha256" "$sha  nextchair-full.zip"
$down = { param($url, $dest) Copy-Item (Join-Path $dl ($url -replace '^https://x/', '')) $dest -Force }.GetNewClosure()
$inst = New-Tmp; W "$inst\tools\cua-driver\VERSION" '0.1'
$offer = New-Offer '1.1.0' @('nextchair-full.zip', 'nextchair-full.zip.sha256', 'nextchair-1.1.0.zip', 'nextchair-1.1.0.zip.sha256') $dl
$pk = Save-UpdatePackage $offer $inst $down
T 'pkg-exact-body-name' (Test-Path (Join-Path $pk.Dir 'ui\App.ps1')) $true
# the release says 1.1.1 but the zip holds 1.1.0
$offerBad = New-Offer '1.1.1' @('nextchair-1.1.1.zip', 'nextchair-1.1.1.zip.sha256') $dl
Copy-Item $z110 "$dl\nextchair-1.1.1.zip"; W "$dl\nextchair-1.1.1.zip.sha256" "$sha  nextchair-1.1.1.zip"
T 'pkg-version-mismatch-fails' $(try { Save-UpdatePackage $offerBad $inst $down | Out-Null; 'no' } catch { 'threw' }) 'threw'
# tools version differs and no tools zip in the release
W "$inst\tools\cua-driver\VERSION" '0.0'
T 'pkg-tools-missing-throws' $(try { Save-UpdatePackage $offer $inst $down | Out-Null; 'no' } catch { 'threw' }) 'threw'

# ---- apply: timestamped complete backup, flag, keep current, holidays, start check ----
function New-OldTree([string]$ver = '1.0.4') {
    $r = New-Tmp
    W "$r\ui\App.ps1" "old app $ver"; W "$r\core\Core.ps1" 'old core'; W "$r\io\X.ps1" 'old io'; W "$r\NextChair.cmd" 'old cmd'; W "$r\run.cmd" 'old run'; W "$r\README.md" 'old readme'
    W "$r\tools\cua-driver\VERSION" '0.1'; W "$r\tools\Restore-Previous.ps1" 'old restore'
    W "$r\config\holidays.json" '{"holidays":["2027-01-01"],"add":["2027-02-02"],"remove":["2027-03-03"]}'; W "$r\config\treatments.json" '{"mine":1}'
    W "$r\config\settings.json" '{"emr":{"doctorName":"ZZ의사"},"keep":5}'; W "$r\config\settings.default.json" '{"emr":{"doctorName":""},"keep":1}'
    $r
}
function New-NewTree { $r = New-Tmp
    W "$r\ui\App.ps1" 'NEW app'; W "$r\core\Core.ps1" 'NEW core'; W "$r\io\X.ps1" 'NEW io'; W "$r\NextChair.cmd" 'NEW cmd'; W "$r\run.cmd" 'NEW run'; W "$r\README.md" 'NEW readme'; W "$r\Restore-Previous.cmd" 'NEW undo'
    W "$r\tools\Update-Apply.ps1" 'NEW applier'; W "$r\tools\Restore-Previous.ps1" 'NEW restore'; W "$r\tools\cua-driver\VERSION" '0.1'
    W "$r\config\holidays.json" '{"holidays":["2027-01-01","2028-01-01"]}'; W "$r\config\settings.default.json" '{"emr":{"doctorName":"","extra":2},"keep":9,"x":1}'
    $r }
$old = New-OldTree; $new = New-NewTree
$ok = Invoke-UpdateApply -Root $old -NewDir $new -OldVersion '1.0.4' -NewVersion '1.1.0' -Note 'n' -NoRestart
$bk = @(Get-ChildItem "$old\backup" -Directory)
T 'apply-backup-timestamped-complete' @($ok, $bk.Count, ($bk[0].Name -match '^1\.0\.4_\d{8}-\d{6}$'), (Test-Path "$($bk[0].FullName)\.complete"), (Get-Txt "$($bk[0].FullName)\ui\App.ps1")) @($true, 1, $true, $true, 'old app 1.0.4')
T 'apply-flag-removed-on-ok' (Test-Path "$old\temp\update\applying.json") $false
$hl = (Get-Txt "$old\config\holidays.local.json") | ConvertFrom-Json
T 'apply-holidays-local-migrated' @(@($hl.add), @($hl.remove), ((Get-Txt "$old\config\holidays.json") -match '2028')) @(@('2027-02-02'), @('2027-03-03'), $true)
T 'apply-root-files' @((Get-Txt "$old\Restore-Previous.cmd"), (Get-Txt "$old\tools\Restore-Previous.ps1")) @('NEW undo', 'NEW restore')
# keeps the current backup, trims old complete ones, leaves incomplete ones
$incomplete = Join-Path $old 'backup\0.9_20200101-000000'; New-Item -ItemType Directory $incomplete | Out-Null
foreach ($v in '1.1.0', '1.1.1', '1.1.2') { Start-Sleep -Milliseconds 1100; [void](Invoke-UpdateApply -Root $old -NewDir (New-NewTree) -OldVersion $v -NewVersion "$v.9" -NoRestart) }
$names = @(Get-ChildItem "$old\backup" -Directory | ForEach-Object Name)
$comp = @($names | Where-Object { Test-Path "$old\backup\$_\.complete" })
T 'apply-keeps-current-backup' @(($names -match '^1\.1\.2_').Count, $comp.Count, ($names -contains '0.9_20200101-000000')) @(1, 3, $true)
# old argument set still accepted
$cmd = Get-Command (Join-Path $testRoot 'tools\Update-Apply.ps1')
T 'apply-old-arg-set-accepted' @(@('Root', 'NewDir', 'ToolsDir', 'WaitPid', 'OldVersion', 'NewVersion', 'Note', 'NoRestart') | Where-Object { $cmd.Parameters.ContainsKey($_) }).Count 8
# start check
function Run-StartWith([scriptblock]$Make) { $o = New-OldTree; $n = New-NewTree; $st = & $Make $o; $res = Invoke-UpdateApply -Root $o -NewDir $n -OldVersion '1.0.4' -NewVersion '1.1.0' -StartCheckSeconds 2 -Starter $st -PollMilliseconds 100; @{ Ok = $res; Root = $o } }
$r1 = Run-StartWith { param($o) { Confirm-UpdateStarted $o '1.1.0'; [pscustomobject]@{ Alive = { $true }; Stop = { } } }.GetNewClosure() }
T 'apply-start-confirmed-ok' @($r1.Ok, (Get-Txt "$($r1.Root)\ui\App.ps1")) @($true, 'NEW app')
$r2 = Run-StartWith { param($o) { [pscustomobject]@{ Alive = { $false }; Stop = { } } } }
$lg2 = (Get-Txt "$($r2.Root)\logs\update.log")
T 'apply-start-died-rollback' @($r2.Ok, (Get-Txt "$($r2.Root)\ui\App.ps1"), ($lg2 -match 'rolledback')) @($false, 'old app 1.0.4', $true)
$r3 = Run-StartWith { param($o) { [pscustomobject]@{ Alive = { $true }; Stop = { } } } }
T 'apply-start-timeout-rollback' @($r3.Ok, (Get-Txt "$($r3.Root)\ui\App.ps1")) @($false, 'old app 1.0.4')
# the log never carries a message text
$o4 = New-OldTree; $n4 = New-NewTree; W "$o4\config\settings.json" '{broken'
[void](Invoke-UpdateApply -Root $o4 -NewDir $n4 -OldVersion '1.0.4' -NewVersion '1.1.0' -NoRestart)
$l4 = @(Get-Content "$o4\logs\update.log" -Encoding UTF8)[-1] -split "`t"
T 'apply-log-no-message' @($l4[1], $l4.Count, ($l4[4] -match '^[a-z]+ [A-Za-z]+$')) @('fail', 5, $true)

# ---- manual restore ----
$o5 = New-OldTree; [void](Invoke-UpdateApply -Root $o5 -NewDir (New-NewTree) -OldVersion '1.0.4' -NewVersion '1.1.0' -NoRestart)
$bkx = Get-LatestCompleteBackup $o5
T 'restore-previous-latest-complete' @(($bkx.Name -match '^1\.0\.4_'), (Invoke-UpdateRestoreBackup $o5 $bkx.FullName), (Get-Txt "$o5\ui\App.ps1"), (Test-Path "$o5\io\Y.ps1")) @($true, $true, 'old app 1.0.4', $false)
foreach ($p in $tmps) { Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue }
# review fixes: SHA256SUMS arrives even when the tools version is unchanged; a manual restore keeps today's user files
$o5 = New-OldTree; $n5 = New-NewTree; W "$n5\tools\cua-driver\SHA256SUMS" 'abc  x'
[void](Invoke-UpdateApply -Root $o5 -NewDir $n5 -OldVersion '1.0.4' -NewVersion '1.1.0' -NoRestart)
T 'sums-installed-when-missing' (Test-Path "$o5\tools\cua-driver\SHA256SUMS") $true
$bk5 = Get-LatestCompleteBackup $o5
W "$o5\config\settings.json" '{"emr":{"doctorName":"TODAY"}}'
[void](Invoke-UpdateRestoreBackup $o5 $bk5.FullName @() -KeepUserFiles)
T 'restore-keeps-user-settings' (Get-Content "$o5\config\settings.json" -Raw) '{"emr":{"doctorName":"TODAY"}}'
T 'restore-still-restores-code' ((Get-Content "$o5\ui\App.ps1" -Raw) -match 'old app') $true
Complete-Tests

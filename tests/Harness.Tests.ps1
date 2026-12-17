# Run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\Harness.Tests.ps1   (exit 0 = pass)
. (Join-Path $PSScriptRoot '_Harness.ps1') -Strict

# 1. Strict comparison: $null vs '' vs @()
T 'harness-null-vs-empty' @(
    (Test-ValueEqual $null ''),
    (Test-ValueEqual $null @()),
    (Test-ValueEqual '' @()),
    (Test-ValueEqual $null $null),
    (Test-ValueEqual @() @()),
    (Test-ValueEqual '' '')
) @($false, $false, $false, $true, $true, $true)

# 2. Strict comparison: 1-element array vs scalar, order, count, numbers, types, case
T 'harness-array1-vs-scalar' @(
    (Test-ValueEqual @(5) 5),
    (Test-ValueEqual 5 @(5)),
    (Test-ValueEqual @(5) @(5)),
    (Test-ValueEqual @(1, 2) @(2, 1)),
    (Test-ValueEqual @(1, 2) @(1, 2, 3)),
    (Test-ValueEqual 1 ([long]1)),
    (Test-ValueEqual 1 1.0),
    (Test-ValueEqual $true 'True'),
    (Test-ValueEqual '5' 5),
    (Test-ValueEqual 'a' 'A')
) @($false, $false, $true, $false, $false, $true, $true, $false, $false, $false)

# 3. Loose comparison (-Loose): legacy join rule
$f0 = $script:HarnessFail
T 'harness-loose-probe' @(5) 5 -Loose
$looseProbeOk = ($script:HarnessFail -eq $f0)
T 'harness-loose-legacy' @(
    (Test-ValueEqual @(5) 5 -Loose),
    (Test-ValueEqual $null '' -Loose),
    (Test-ValueEqual $true 'True' -Loose),
    (Test-ValueEqual @(1, 2) '1,2' -Loose),
    (Test-ValueEqual 'a' 'A' -Loose),
    (Test-ValueEqual 'a' 'b' -Loose),
    $looseProbeOk
) @($true, $true, $true, $true, $true, $false, $true)

# 4. Stop on error & StrictMode 3.0 active in caller
$caughtNonTerminating = $false
try {
    Get-Item (Join-Path ([IO.Path]::GetTempPath()) ('nope_' + [guid]::NewGuid().ToString('N'))) | Out-Null
} catch {
    $caughtNonTerminating = $true
}
$caughtUnsetVar = $false
try {
    $null = $harnessNeverSetVariable
} catch {
    $caughtUnsetVar = $true
}
T 'harness-stop-on-error' @(
    ($ErrorActionPreference -eq 'Stop'),
    $caughtNonTerminating,
    $caughtUnsetVar
) @($true, $true, $true)

# 5. Isolated temp root layout & unique test lock names
$r = New-TestRoot
$r2 = New-TestRoot
$l1 = New-TestLockName
$l2 = New-TestLockName
$noBinaries = (@(Get-ChildItem (Join-Path $r 'tools\cua-driver') -Recurse -File | Where-Object { $_.Extension -eq '.exe' -or $_.Extension -eq '.dll' }).Count -eq 0)
T 'testroot-has-defaults' @(
    ($r -is [string]),
    ($r.StartsWith([IO.Path]::GetTempPath(), [StringComparison]::OrdinalIgnoreCase)),
    ($r -ne $r2),
    (Test-Path (Join-Path $r 'core\Core.ps1')),
    (Test-Path (Join-Path $r 'io\Config.ps1')),
    (Test-Path (Join-Path $r 'io\EmrLock.ps1')),
    (Test-Path (Join-Path $r 'ui\App.ps1')),
    (Test-Path (Join-Path $r 'tools\Add-Bom.ps1')),
    (Test-Path (Join-Path $r 'tools\cua-driver') -PathType Container),
    (Test-Path (Join-Path $r 'config\settings.default.json')),
    (Test-Path (Join-Path $r 'config\columns.default.json')),
    (Test-Path (Join-Path $r 'config\holidays.json')),
    (Test-Path (Join-Path $r 'config\treatments.json')),
    (Test-Path (Join-Path $r 'NextChair.cmd')),
    (Test-Path (Join-Path $r 'run.cmd')),
    (Test-Path (Join-Path $r 'config\settings.json')),
    (Test-Path (Join-Path $r 'tests')),
    (Test-Path (Join-Path $r 'logs')),
    (Test-Path (Join-Path $r 'data')),
    $noBinaries,
    ($l1 -cmatch '^Local\\nextchair-test-[0-9a-f]{32}$'),
    ($l1 -ne $l2)
) @(
    $true, $true, $true,
    $true, $true, $true, $true, $true, $true, $true, $true, $true, $true, $true, $true,
    $false, $false, $false, $false,
    $true, $true, $true
)

# 6. PSObject / DateTime / PSCustomObject / multi-dimensional array regression
$d = Get-Date '2026-01-01'
$dt = [datetime]'2026-01-01'
$dtOther = [datetime]'2026-01-02'
$pso1 = [pscustomobject]@{ a = 1 }
$pso2 = [pscustomobject]@{ a = 1 }
T 'harness-psobject-datetime' @(
    (Test-ValueEqual $d $d),
    (Test-ValueEqual $d $dt),
    (Test-ValueEqual $dt $d),
    (Test-ValueEqual $d $dtOther),
    (Test-ValueEqual $pso1 $pso1),
    (Test-ValueEqual $pso1 $pso2)
) @($true, $true, $true, $false, $true, $false)

$m1 = New-Object 'int[,]' 2, 2
$m2 = New-Object 'int[,]' 2, 2
$mThrew = $false
$mSame = $false
$mDiff = $true
$mFlat = $true
$mFmt = ''
try {
    $mSame = Test-ValueEqual $m1 $m1
    $mDiff = Test-ValueEqual $m1 $m2
    $mFlat = Test-ValueEqual $m1 @(0, 0, 0, 0)
    $mFmt = Format-TestValue $m1
} catch {
    $mThrew = $true
}
T 'harness-multidim-array' @(
    $mThrew,
    $mSame,
    $mDiff,
    $mFlat,
    (-not [string]::IsNullOrWhiteSpace($mFmt))
) @($false, $true, $false, $false, $true)

# 7. Real failure-path child process tests (temp scripts under $r, deleted after)
function Invoke-ChildPs([string]$ScriptPath, [string[]]$ExtraArgs = @()) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $ScriptPath @ExtraArgs 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    return [pscustomobject]@{
        ExitCode = $code
        Output   = ($out -join "`n")
    }
}

$utf8Bom = New-Object System.Text.UTF8Encoding $true
$harnessEsc = (Join-Path $PSScriptRoot '_Harness.ps1').Replace("'", "''")

$childFail = Join-Path $r 'child_fail.ps1'
try {
    [IO.File]::WriteAllText($childFail, ". '$harnessEsc'`r`nT 'x' 1 2`r`nComplete-Tests 'CHILD'`r`n", $utf8Bom)
    $resFail = Invoke-ChildPs $childFail
} finally {
    if (Test-Path -LiteralPath $childFail) { Remove-Item -LiteralPath $childFail -Force }
}
T 'harness-child-fail' @(
    ($resFail.ExitCode -eq 1),
    ($resFail.Output.Contains('FAIL x')),
    (-not (Test-Path -LiteralPath $childFail))
) @($true, $true, $true)

$childZero = Join-Path $r 'child_zero.ps1'
try {
    [IO.File]::WriteAllText($childZero, ". '$harnessEsc'`r`nComplete-Tests 'ZERO'`r`n", $utf8Bom)
    $resZero = Invoke-ChildPs $childZero
} finally {
    if (Test-Path -LiteralPath $childZero) { Remove-Item -LiteralPath $childZero -Force }
}
T 'harness-child-zero-checks' @(
    ($resZero.ExitCode -eq 1),
    ($resZero.Output.Contains('NO CHECKS RAN')),
    (-not (Test-Path -LiteralPath $childZero))
) @($true, $true, $true)

$childCollide = Join-Path $r 'child_collide.ps1'
try {
    [IO.File]::WriteAllText($childCollide, ". '$harnessEsc'`r`nT 'collide' 1 2`r`n`$fail = `$false`r`n`$n = 5`r`nComplete-Tests 'COLLIDE'`r`n", $utf8Bom)
    $resCollide = Invoke-ChildPs $childCollide
} finally {
    if (Test-Path -LiteralPath $childCollide) { Remove-Item -LiteralPath $childCollide -Force }
}
T 'harness-child-counter-collision' @(
    ($resCollide.ExitCode -eq 1),
    ($resCollide.Output.Contains('FAIL collide')),
    (-not (Test-Path -LiteralPath $childCollide))
) @($true, $true, $true)

# 8. Run-All completion marker & fail+throw tail regression
$runAllPath = Join-Path $PSScriptRoot 'Run-All.ps1'
$raDir = Join-Path $r 'runall_cases'
New-Item -ItemType Directory -Path $raDir -Force | Out-Null
try {
    $noMarker = Join-Path $raDir 'NoMarker.Tests.ps1'
    [IO.File]::WriteAllText($noMarker, "Write-Host 'silent exit'`r`nexit 0`r`n", $utf8Bom)
    $resNoMarker = Invoke-ChildPs $runAllPath @('-TestDir', $raDir, '-Filter', 'NoMarker.Tests.ps1')

    $failThrow = Join-Path $raDir 'FailThenThrow.Tests.ps1'
    $failThrowSrc = ". '$harnessEsc'`r`nT 'before-throw' 1 2`r`nWrite-Host 'TAIL_LINE_MARKER'`r`nWrite-Host 'pad-1'`r`nWrite-Host 'pad-2'`r`nWrite-Host 'pad-3'`r`nthrow 'BOOM_EXCEPTION_MARKER'`r`n"
    [IO.File]::WriteAllText($failThrow, $failThrowSrc, $utf8Bom)
    $resFailThrow = Invoke-ChildPs $runAllPath @('-TestDir', $raDir, '-Filter', 'FailThenThrow.Tests.ps1')

    $emptyLabel = Join-Path $raDir 'EmptyLabelPass.Tests.ps1'
    [IO.File]::WriteAllText($emptyLabel, ". '$harnessEsc'`r`nT 'ok' 1 1`r`nComplete-Tests`r`n", $utf8Bom)
    $resEmptyLabel = Invoke-ChildPs $runAllPath @('-TestDir', $raDir, '-Filter', 'EmptyLabelPass.Tests.ps1')
} finally {
    if (Test-Path -LiteralPath $raDir) { Remove-Item -LiteralPath $raDir -Recurse -Force }
}
T 'runall-marker-and-fail-throw' @(
    ($resNoMarker.ExitCode -eq 1),
    ($resNoMarker.Output -match 'no completion marker'),
    ($resFailThrow.ExitCode -eq 1),
    ($resFailThrow.Output.Contains('FAIL before-throw')),
    ($resFailThrow.Output.Contains('BOOM_EXCEPTION_MARKER')),
    ($resFailThrow.Output.Contains('TAIL_LINE_MARKER')),
    ($resEmptyLabel.ExitCode -eq 0),
    (-not (Test-Path -LiteralPath $raDir))
) @($true, $true, $true, $true, $true, $true, $true, $true)

Complete-Tests 'HARNESS'

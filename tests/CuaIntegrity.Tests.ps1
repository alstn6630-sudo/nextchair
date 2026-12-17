# CuaIntegrity tests: the cua-driver files must match tools\cua-driver\SHA256SUMS before the driver is started. Fake files only.
. (Join-Path $PSScriptRoot '_Harness.ps1') -Strict
$root = New-TestRoot
. (Join-Path $root 'io\EmrAutomation.ps1')
function New-CuaRoot {
    $r = Join-Path ([IO.Path]::GetTempPath()) ('nccua_' + [guid]::NewGuid().ToString('N')); $d = Join-Path $r 'tools\cua-driver'
    New-Item -ItemType Directory $d -Force | Out-Null
    $sums = @()
    foreach ($n in 'cua-driver.exe', 'cua_driver_sdk.dll') {
        [IO.File]::WriteAllText((Join-Path $d $n), "fake $n", (New-Object Text.UTF8Encoding $false))
        $sums += ('{0}  {1}' -f (Get-FileHash (Join-Path $d $n) -Algorithm SHA256).Hash.ToLower(), $n)
    }
    [IO.File]::WriteAllText((Join-Path $d 'SHA256SUMS'), (($sums -join "`n") + "`n"), (New-Object Text.UTF8Encoding $false))
    $r
}
$r1 = New-CuaRoot
$res = Test-CuaDriverIntegrity $r1
T 'cua-sums-ok' @($res.Ok, $res.Problem) @($true, '')
# cached: a second check with unchanged files hashes nothing
$n0 = $script:CuaHashCount; [void](Test-CuaDriverIntegrity $r1)
T 'cua-sums-cached' ($script:CuaHashCount - $n0) 0
# a changed file is found (length differs, so the cache does not hide it)
[IO.File]::WriteAllText((Join-Path $r1 'tools\cua-driver\cua-driver.exe'), 'tampered file content', (New-Object Text.UTF8Encoding $false))
$res = Test-CuaDriverIntegrity $r1
T 'cua-sums-mismatch' @($res.Ok, [bool]$res.Problem) @($false, $true)
# a missing file and a missing list are problems too
$r2 = New-CuaRoot; Remove-Item (Join-Path $r2 'tools\cua-driver\cua_driver_sdk.dll')
T 'cua-sums-missing-file' (Test-CuaDriverIntegrity $r2).Ok $false
$r3 = New-CuaRoot; Remove-Item (Join-Path $r3 'tools\cua-driver\SHA256SUMS')
T 'cua-sums-missing-list' (Test-CuaDriverIntegrity $r3).Ok $false
# Initialize-CuaDaemon refuses to start a driver that does not match
$cfg = [pscustomobject]@{ CuaExe = (Join-Path $r1 'tools\cua-driver\cua-driver.exe'); CuaSession = 'x' }
$stage = ''; try { Initialize-CuaDaemon $cfg } catch { $stage = [string]$_.Exception.Data['Stage'] }
T 'cua-sums-mismatch-driver-error' $stage 'driver'
# the real list in the repository names every shipped cua file with a 64-hex hash
$real = Get-Content (Join-Path $script:HarnessRepoRoot 'tools\cua-driver\SHA256SUMS') -Encoding UTF8
T 'cua-sums-real-format' @(@($real | Where-Object { $_ -notmatch '^[0-9a-f]{64}  \S+$' }).Count, $real.Count) @(0, 6)
foreach ($x in $r1, $r2, $r3) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue }
Complete-Tests

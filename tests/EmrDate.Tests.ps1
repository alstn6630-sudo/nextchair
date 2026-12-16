# Typed EMR date move: key planner, method choice, FastEmr hooks (synthetic; no EMR access).
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\EmrAutomation.ps1'); . (Join-Path $root 'io\ScreenReader.ps1'); . (Join-Path $root 'io\SessionReader.ps1'); . (Join-Path $root 'io\FastEmr.ps1'); . (Join-Path $root 'io\TabSwitch.ps1'); . (Join-Path $root 'io\Credential.ps1'); . (Join-Path $root 'io\Flow.ps1')
. (Join-Path $root 'io\EmrDateTyped.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }

$ymd = @('year', 'month', 'day')
T 'order' @(((Get-EmrDateFieldOrder '2026-12-07') -join ','), ($null -eq (Get-EmrDateFieldOrder '2026년 12월 7일')), ($null -eq (Get-EmrDateFieldOrder ''))) @('year,month,day', $true, $true)
$pl = { param($a, $b) (@(Get-EmrDateKeyPlan ([datetime]$a) ([datetime]$b) $ymd) | ForEach-Object { "$($_.Field)=$($_.Digits)>$($_.Expect.ToString('yyyy-MM-dd'))" }) -join ' ' }
T 'plan-far' (& $pl '2026-12-07' '2025-03-01') 'day=01>2026-12-01 year=2025>2025-12-01 month=03>2025-03-01'
T 'plan-feb' (& $pl '2025-01-31' '2025-02-28') 'day=01>2025-01-01 month=02>2025-02-01 day=28>2025-02-28'
T 'plan-leap' (& $pl '2024-02-29' '2025-03-15') 'day=01>2024-02-01 year=2025>2025-02-01 month=03>2025-03-01 day=15>2025-03-15'
T 'plan-sameym' (& $pl '2026-12-07' '2026-12-22') 'day=01>2026-12-01 day=22>2026-12-22'
T 'plan-from-first' (& $pl '2026-12-01' '2025-03-01') 'year=2025>2025-12-01 month=03>2025-03-01'
T 'plan-same' @(Get-EmrDateKeyPlan ([datetime]'2026-12-07') ([datetime]'2026-12-07') $ymd).Count 0
T 'plan-index' (@(Get-EmrDateKeyPlan ([datetime]'2026-12-07') ([datetime]'2025-03-09') $ymd) | ForEach-Object Index) @(2, 0, 1, 2)
T 'digit-keys' ((Get-EmrDigitKeys '0307') -join ',') '48,51,48,55'

$fe = Get-Content (Join-Path $root 'io\FastEmr.ps1') -Raw -Encoding UTF8
T 'fast-cap' ([bool]($fe -match '\[math\]::Max\(400,')) $true
T 'fast-onclick-2' ([regex]::Matches($fe, 'if \(\$H\.OnClick\)').Count) 2

# hooks with the real FastEmr functions (no window: posts to a null handle, finds no popup)
$script:hook = 0
$h2 = [pscustomobject]@{ Pid = [uint32]0; Search = [IntPtr]::Zero; OnClick = { param($x) $script:hook++ } }
[void](Invoke-EmrFastSearch $h2); T 'hook-called' $script:hook 1
$h3 = [pscustomobject]@{ Pid = [uint32]0; Search = [IntPtr]::Zero }
$ok = $true; try { [void](Invoke-EmrFastSearch $h3) } catch { $ok = $false }; T 'hook-absent-ok' $ok $true
$h4 = [pscustomobject]@{ Pid = [uint32]0; Search = [IntPtr]::Zero; OnClick = { param($x) throw 'boom' } }
$ok = $true; try { [void](Invoke-EmrFastSearch $h4) } catch { $ok = $false }; T 'hook-throw-swallowed' $ok $true

# typed move re-checks the same-thread guard before every click (M1 #1); search always runs afterwards (M1 #4)
$script:dates = @([datetime]'2026-12-07', [datetime]'2026-12-01', [datetime]'2025-12-01', [datetime]'2025-03-01'); $script:di = 0
function Get-EmrFastDate($H) { $d = $script:dates[[math]::Min($script:di, $script:dates.Count - 1)]; $script:di++; $d }   # each read: the picker after the next step
function Get-EmrPickerText($H) { '2026-12-07' }
function Wait-EmrPopup($H, $Ms) { 'nodata' }
$script:guard = @($false, $true); $script:gi = 0
function Test-EmrForegroundSameThread($H) { $v = $script:guard[[math]::Min($script:gi, $script:guard.Count - 1)]; $script:gi++; $v }
$hT = [pscustomobject]@{ Pid = [uint32]0; Form = [IntPtr]::Zero; Picker = [IntPtr]::Zero }
$stage = $null; try { [void](Set-EmrDateTyped $hT ([datetime]'2025-03-01')) } catch { $stage = $_.Exception.Data['Stage'] }
T 'typed-guard-each-step' @($stage, $script:gi) @('date', 2)
$script:di = 0; $script:guard = @($false); $script:gi = 0
T 'typed-never-skips-search' (Set-EmrDateTyped $hT ([datetime]'2025-03-01')) $false

# method choice (fakes)
$script:calls = @()
function Set-EmrDateFast($H, $T) { $script:calls += 'arrow'; $false }
function Set-EmrDateTyped($H, $T) { $script:calls += 'typed'; if ($script:failTyped) { throw (New-EmrError $script:failTyped 'x') }; $false }
function Test-EmrForegroundSameThread($H) { $script:sameThread }
function Get-EmrFastDate($H) { [datetime]'2026-12-07' }
$h = [pscustomobject]@{ Pid = 0; Form = [IntPtr]::Zero; Picker = [IntPtr]::Zero }
$script:calls = @(); [void](Set-EmrDate $h ([datetime]'2026-12-09')); T 'pick-near-arrow' ($script:calls -join ',') 'arrow'
$script:calls = @(); [void](Set-EmrDate $h ([datetime]'2025-03-01')); T 'pick-far-typed' ($script:calls -join ',') 'typed'
$script:calls = @(); $script:failTyped = 'date'; [void](Set-EmrDate $h ([datetime]'2025-03-01')); T 'pick-fallback' ($script:calls -join ',') 'typed,arrow'
$script:calls = @(); $script:failTyped = 'popup'; $thrown = $false; try { [void](Set-EmrDate $h ([datetime]'2025-03-01')) } catch { $thrown = $true }; T 'pick-popup-no-fallback' @(($script:calls -join ','), $thrown) @('typed', $true)
$script:calls = @(); $script:failTyped = $null; $script:sameThread = $true; [void](Set-EmrDate $h ([datetime]'2025-03-01')); T 'pick-same-thread-arrow' ($script:calls -join ',') 'arrow'
$script:calls = @(); $script:sameThread = $false; [void](Set-EmrDate $h ([datetime]'2026-12-07')); T 'pick-same-day-nothing' ($script:calls -join ',') ''

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) EMR DATE CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

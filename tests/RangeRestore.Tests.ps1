# Read-EmrRange restores the doctor screen the user had (regression: the text-read stats once overwrote the saved state). Fake EMR functions only.
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
foreach ($f in 'core\Core.ps1', 'io\Config.ps1', 'io\EmrAutomation.ps1', 'io\ScreenReader.ps1', 'io\SessionReader.ps1', 'io\FastEmr.ps1', 'io\EmrDateTyped.ps1') { . (Join-Path $root $f) }
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
$cfg = Import-SlotConfig $root
$script:restored = New-Object System.Collections.ArrayList
function Initialize-CuaDaemon($Cfg) { }
function Get-EmrScreen($Cfg) { [pscustomobject]@{ Pid = 1; Hwnd = 7 } }
function Initialize-EmrDoctorScreen($Cfg, $Scr, $State) { $State.Orig = [pscustomobject]@{ ClnDr = $false; Doctor = 'ZZ원래의사' }; $State.Orig }
function Get-EmrFastHandles($Cfg, $Scr) { [pscustomobject]@{ Pid = [uint32]1; Form = [IntPtr]7; Picker = [IntPtr]8; Left = [IntPtr]9; Right = [IntPtr]10; Search = [IntPtr]11 } }
function Add-EmrClickHook($H) { $H }
$script:pickerDate = [datetime]'2026-12-07'
function Get-EmrFastDate($H) { $script:pickerDate }
function Move-EmrDate($H, $Target) { $script:pickerDate = [datetime]$Target; $false }
function Invoke-EmrFastSearch($H) { $script:emptyDay }
function Read-EmrDayFast($H, $Day) { @(New-Busy ($Day.AddHours(9)) ($Day.AddHours(9.5)) 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan 'p' -Memo 'm') }
function Restore-EmrDoctorScreen($Cfg, $Orig) { [void]$script:restored.Add($(if ($Orig) { "$($Orig.Doctor)|$($Orig.ClnDr)" } else { 'null' })) }

$script:emptyDay = $false
$r = Read-EmrRange $cfg ([datetime]'2026-12-14') ([datetime]'2026-12-15')
T 'range-restore-after-read-days' @($script:restored) @('ZZ원래의사|False')
T 'range-blocks' @(@($r.Blocks).Count, $script:pickerDate.ToString('MM-dd')) @(2, '12-07')
$script:restored.Clear(); $script:emptyDay = $true
[void](Read-EmrRange $cfg ([datetime]'2026-12-14') ([datetime]'2026-12-14'))
T 'range-restore-empty-day' @($script:restored) @('ZZ원래의사|False')
$script:restored.Clear(); $script:emptyDay = $false
function Read-EmrDayFast($H, $Day) { throw (New-EmrError 'ocr' 'x') }
try { [void](Read-EmrRange $cfg ([datetime]'2026-12-14') ([datetime]'2026-12-14')) } catch { }
T 'range-restore-on-error' @($script:restored) @('ZZ원래의사|False')

Write-Host "RangeRestore: $($script:n - $script:fail)/$($script:n) passed"
exit $script:fail
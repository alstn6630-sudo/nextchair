# Clinic tag in the name ("이름 / IM" = implant center, anything else = prosthodontics): no EMR.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual: [$a]" -ForegroundColor Red } }
function B($name) { New-Busy ([datetime]'2026-12-16 09:00') ([datetime]'2026-12-16 09:30') 'appt' -Name $name }
T 'clinic-im'        (Get-ApptClinic (B '가나다 / IM')) 'IM'
T 'clinic-im-nospace' (Get-ApptClinic (B '가나다/IM')) 'IM'
T 'clinic-im-lower'  (Get-ApptClinic (B '가나다 / im')) 'IM'
T 'clinic-im-ocr'    (Get-ApptClinic (B '가나다 / lM')) 'IM'
T 'clinic-plain'     (Get-ApptClinic (B '가나다')) 'PR'
T 'clinic-noname'    (Get-ApptClinic (B $null)) 'PR'
T 'clinic-im-inside-name' (Get-ApptClinic (B 'IMA')) 'PR'
T 'clinic-slash-other' (Get-ApptClinic (B '가나다 / 보철')) 'PR'
T 'name-clean'       (Get-ApptDisplayName (B '가나다 / IM')) '가나다'
T 'name-clean-plain' (Get-ApptDisplayName (B '가나다')) '가나다'
T 'name-clean-null'  ($null -eq (Get-ApptDisplayName (B $null))) $true
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n CLINIC CHECKS PASSED" -ForegroundColor Green }
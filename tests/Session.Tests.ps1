# Session/schedule-cell + note formatting tests (synthetic; no EMR access).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\ScreenReader.ps1'); . (Join-Path $root 'io\SessionReader.ps1'); . (Join-Path $root 'ui\Format.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }

# (1) Get-SessionClass
T 'cls-Assist' (Get-SessionClass 'Assist') 'assist'
T 'cls-ASSIST' (Get-SessionClass 'ASSIST') 'assist'
T 'cls-sinhwan' (Get-SessionClass '신환') 'newpt'
T 'cls-E-sinhwan' (Get-SessionClass 'E신환') 'newpt'
T 'cls-sinhoen-ocr' (Get-SessionClass '신횐') 'newpt'
T 'cls-jinryo' (Get-SessionClass '진료') 'work'
T 'cls-empty' (Get-SessionClass '') 'unknown'
T 'cls-xyz' (Get-SessionClass 'xyz') 'unknown'

# (2) ConvertFrom-ScheduleCell
function C($t, $ink, $tr) { $r = ConvertFrom-ScheduleCell $t $ink $tr; "$($r.AM)/$($r.PM)/$($r.Placed)" }
T 'cell-am-newpt' (C 'AM 신환' $true $false) 'newpt/work/True'
T 'cell-am-assist-pm-work' (C 'AM Assist PM 진료' $true $false) 'assist/work/True'
T 'cell-am-work-pm-assist' (C 'AM 진료 PM Assist' $true $false) 'work/assist/True'
T 'cell-empty-noink' (C '' $false $false) 'work/work/False'
T 'cell-empty-ink' (C '' $true $false) 'unknown/unknown/False'
T 'cell-truncated' (C 'AM 신환' $true $true) 'newpt/unknown/True'
T 'cell-no-token' (C '13신환' $true $false) 'newpt/newpt/False'
T 'cell-A-ring' (C 'ÅM 신환' $true $false) 'newpt/work/True'

# (3) Format-SlotResult with and without Notes
$cfg = Import-SlotConfig $root
$day = [datetime]'2030-01-07'
$res = @(Find-Slots $day 1 ([timespan]::FromMinutes(60)) @() $cfg)
$noteText = '테스트메모'
$out = Format-SlotResult $res 60 @{ '2030-01-07' = $noteText }
T 'fmt-note-mark' ($out -match '※') $true
T 'fmt-note-text' ($out -match [regex]::Escape($noteText)) $true
$outNo = Format-SlotResult $res 60
T 'fmt-nonotes-ok' ($outNo -match '2030-01-07') $true
T 'fmt-nonotes-nomark' ($outNo -match '※') $false
$outNo2 = Format-SlotResult $res 60 @{ '2030-01-08' = $noteText }
T 'fmt-other-day-note' ($outNo2 -match '※') $false

# OCR variants of 'Assist' seen on the real screen
foreach ($v in 'ÅSSlSt','SSlSt','ASSIS','ASSI St','Åsslst') { T ("assist-ocr $v") (Get-SessionClass $v) 'assist' }
T 'work-not-assist' (Get-SessionClass 'E진료') 'work'
T 'closed-hyujin' (Get-SessionClass '휴진') 'closed'
T 'closed-hakhoe' (Get-SessionClass '학회') 'closed'
T 'work-jinro-ocr' (Get-SessionClass 'E진로') 'work'
T 'work-split' (Get-SessionClass '진 료') 'work'
if ($script:fail -eq 0) { Write-Host "ALL $($script:n) SESSION CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

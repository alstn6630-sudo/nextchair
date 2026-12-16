# Korean OCR check tests (F8): no EMR, no OCR run; the probe is faked.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'io\OcrCheck.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
T 'ocr-missing' (Test-KoreanOcr { $null }) $false
T 'ocr-ok' (Test-KoreanOcr { [pscustomobject]@{ x = 1 } }) $true
T 'ocr-probe-throws' (Test-KoreanOcr { throw 'x' }) $false
T 'ocr-real-probe-bool' ((Test-KoreanOcr) -is [bool]) $true
# ocr-blocks-run: the guard used before a lookup / auto read starts
$script:shown = 0
T 'ocr-blocks-run' @((Assert-KoreanOcr -Probe { $null } -Show { $script:shown++ }), $script:shown) @($false, 1)
T 'ocr-allows-run' @((Assert-KoreanOcr -Probe { 1 } -Show { $script:shown++ }), $script:shown) @($true, 1)
T 'ocr-quiet' @((Assert-KoreanOcr -Probe { $null } -Show { $script:shown++ } -Quiet), $script:shown) @($false, 1)
$h = Get-KoreanOcrHelpText
T 'ocr-help-korean' @(($h -match '[가-힣]{4}'), ($h -match 'Windows 10'), ($h -match '한국어'), ($h -match 'OCR|광학')) @($true, $true, $true, $true)
# the error texts that reach the status line are Korean (no English-only message)
$flow = [IO.File]::ReadAllText((Join-Path $root 'io\Flow.ps1'), [Text.Encoding]::UTF8)
$m = [regex]::Match($flow, "New-EmrError 'ocr' '([^']*OCR[^']*)'")
T 'ocr-msg-korean' @($m.Success, ($m.Groups[1].Value -match '[가-힣]{3}')) @($true, $true)
$sr = [IO.File]::ReadAllText((Join-Path $root 'io\ScreenReader.ps1'), [Text.Encoding]::UTF8)
$m2 = [regex]::Match($sr, "New-EmrScreenError '([^']*OCR[^']*)'")
T 'ocr-msg-korean-screen' @($m2.Success, ($m2.Groups[1].Value -match '[가-힣]{3}')) @($true, $true)
$app = [IO.File]::ReadAllText((Join-Path $root 'ui\App.ps1'), [Text.Encoding]::UTF8) + [IO.File]::ReadAllText((Join-Path $root 'ui\CaseTallyView.ps1'), [Text.Encoding]::UTF8)
T 'ocr-guards-wired' @(([regex]::Matches($app, 'Assert-KoreanOcr')).Count -ge 3) @($true)
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n OCR CHECKS PASSED" -ForegroundColor Green }
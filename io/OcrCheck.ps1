# OcrCheck.ps1 - is the Korean OCR language feature installed on this PC? (F8) Nothing here reads the screen or the EMR.

# $Probe returns the OCR engine (or $null / throws) for Korean; the default asks Windows.
function Test-KoreanOcr([scriptblock]$Probe = {
        [void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
        [void][Windows.Globalization.Language, Windows.Foundation, ContentType = WindowsRuntime]
        [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage([Windows.Globalization.Language]::new('ko'))
    }) {
    try { return [bool](& $Probe) } catch { return $false }
}

function Get-KoreanOcrHelpText {
    @(
        '이 PC에는 한국어 글자 읽기(OCR) 기능이 설치되어 있지 않아 EMR 화면을 읽을 수 없습니다.',
        '',
        '설치 방법 (Windows 11):',
        '  설정 > 시간 및 언어 > 언어 및 지역 > 한국어 > 언어 옵션 > 광학 문자 인식(OCR) 설치',
        '  (한국어가 목록에 없으면 먼저 [언어 추가]에서 한국어를 추가하세요.)',
        '',
        'Windows 10은 메뉴 이름이 다를 수 있습니다. (설정 > 시간 및 언어 > 언어 > 한국어 > 옵션)',
        '설치 뒤에는 프로그램을 다시 실행하세요.'
    ) -join "`r`n"
}

function Show-KoreanOcrHelp {
    Add-Type -AssemblyName System.Windows.Forms
    $r = [System.Windows.Forms.MessageBox]::Show((Get-KoreanOcrHelpText) + "`r`n`r`n지금 Windows 언어 설정을 열까요?", '한국어 OCR 필요', 'YesNo', 'Information')
    if ($r -eq 'Yes') { try { Start-Process 'ms-settings:regionlanguage' } catch {} }
}

# Guard before a lookup or the automatic reading starts: $true = go on. Without Korean OCR it shows the help (unless -Quiet) and returns $false.
function Assert-KoreanOcr([scriptblock]$Probe = $null, [scriptblock]$Show = { Show-KoreanOcrHelp }, [switch]$Quiet) {
    $ok = if ($Probe) { Test-KoreanOcr $Probe } else { Test-KoreanOcr }
    if ($ok) { return $true }
    if (-not $Quiet) { & $Show }
    $false
}
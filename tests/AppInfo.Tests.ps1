# AppInfo tests: app name, version, window title.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'ui\AppInfo.ps1')
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
T 'title-owner'   (Get-AppTitle '가상의사') "넥스트체어 NextChair - 가상의사  (v$script:AppVersion)"
T 'title-noowner' (Get-AppTitle '')         "넥스트체어 NextChair  (v$script:AppVersion)"
T 'name-ko'       $script:AppNameKo '넥스트체어'
T 'name-en'       $script:AppNameEn 'NextChair'
T 'version-1.0.2' $script:AppVersion '1.0.2'
T 'firstrun-title' (Get-AppFirstRunTitle) '넥스트체어 처음 설정'
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n APPINFO CHECKS PASSED" -ForegroundColor Green }
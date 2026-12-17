# Restore-Previous.ps1 - puts the previous program version back from the newest complete backup (backup\<version>_<time>\).
#   Restore-Previous.cmd -> this script (asks first).   NextChair.cmd -> this script -Auto when an update was interrupted (temp\update\applying.json exists).
# The user's settings, case data and logs are not part of the backup swap and stay as they are.
param([switch]$Auto)
$appRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot 'Update-Apply.ps1')   # the functions only (no arguments: nothing runs); note it has its own $Root parameter
$flag = Join-Path $appRoot 'temp\update\applying.json'
$bk = Get-LatestCompleteBackup $appRoot
if (-not $bk) { Write-Host '되돌릴 수 있는 백업이 없습니다.'; if ($Auto) { Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue }; exit 1 }
if (-not $Auto) {
    Write-Host ''; Write-Host '넥스트체어를 이전 버전으로 되돌립니다.'
    Write-Host ("가장 최근 백업: {0}" -f $bk.Name)
    $a = Read-Host '계속하려면 Y를 입력하고 Enter를 누르세요'
    if ($a -notmatch '^[yY]') { Write-Host '취소했습니다.'; exit 0 }
}
$mx = New-Object System.Threading.Mutex($false, 'Local\nextchair-update')
if (-not $mx.WaitOne(0)) { Write-Host '업데이트가 진행 중입니다. 잠시 뒤 다시 하세요.'; exit 0 }   # the updater holds this while it replaces files
$ok = Invoke-UpdateRestoreBackup $appRoot $bk.FullName @() -KeepUserFiles   # the settings, doctor list and case data of today stay
Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
$ver = ($bk.Name -replace '_\d{8}-\d{6}$', '')
Write-UpdateLogLine $appRoot 'restored' $ver '' $(if ($ok) { 'ok' } else { 'partial' })
if ($ok) { Write-Host "이전 버전($ver)으로 되돌렸습니다. 넥스트체어를 다시 켜세요." } else { Write-Host '일부 파일을 되돌리지 못했습니다. 전체 zip으로 다시 설치하세요.' }
exit $(if ($ok) { 0 } else { 1 })

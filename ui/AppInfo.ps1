# AppInfo.ps1 - app name, version and window titles in one place.
$script:AppNameKo = '넥스트체어'
$script:AppNameEn = 'NextChair'
$script:AppVersion = '1.0.1'
function Get-AppTitle([string]$Owner) {
    $base = "$script:AppNameKo $script:AppNameEn"
    if ($Owner) { return "$base - $Owner  (v$script:AppVersion)" }
    return "$base  (v$script:AppVersion)"
}
function Get-AppFirstRunTitle { return "$script:AppNameKo 처음 설정" }
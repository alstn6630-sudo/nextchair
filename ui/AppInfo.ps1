# AppInfo.ps1 - app name, version and window titles in one place.
$script:AppNameKo = '넥스트체어'
$script:AppNameEn = 'NextChair'
$script:AppVersion = '1.1.0'
function Get-AppTitle([string]$Owner) {
    $base = "$script:AppNameKo $script:AppNameEn"
    if ($Owner) { return "$base - $Owner  (v$script:AppVersion)" }
    return "$base  (v$script:AppVersion)"
}
function Get-AppFirstRunTitle { return "$script:AppNameKo 처음 설정" }
# Where [개발자에게 전송] posts program-error reports (a Cloudflare Worker address, https only). Empty = the send button stays off.
$script:ReportEndpoint = 'https://emr.dentlst.workers.dev/report'

# AppInfo tests: app name, version, window title.
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig
. (Join-Path $root 'ui\AppInfo.ps1')
T 'title-owner'   (Get-AppTitle '가상의사') "넥스트체어 NextChair - 가상의사  (v$script:AppVersion)"
T 'title-noowner' (Get-AppTitle '')         "넥스트체어 NextChair  (v$script:AppVersion)"
T 'name-ko'       $script:AppNameKo '넥스트체어'
T 'name-en'       $script:AppNameEn 'NextChair'
T 'version-1.1.0' $script:AppVersion '1.1.0'
T 'firstrun-title' (Get-AppFirstRunTitle) '넥스트체어 처음 설정'
Complete-Tests

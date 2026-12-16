# Update check tests (F9 check part): version compare, release parse, offer. No network: $Http is faked.
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'io\Update.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
T 'ver-order' @((Compare-AppVersion '2026.12.8' '2026.12.16'), (Compare-AppVersion '2026.12.16' '2026.12.16.1'), (Compare-AppVersion 'v2026.12.16' '2026.12.16'), (Compare-AppVersion '2026.12.16.1' '2026.12.16')) @(-1, -1, 0, 1)
T 'ver-1-0' @((Compare-AppVersion '1.0' '1.0.1'), (Compare-AppVersion '1.0' '1.0.0'), (Compare-AppVersion '1.10' '1.9'), (Compare-AppVersion '2026.12.08' '1.0'), (Compare-AppVersion 'v1.0' 'V1.0')) @(-1, 0, 1, 1, 0)
T 'ver-garbage' @((Compare-AppVersion '' '1.0'), (Compare-AppVersion 'abc' '1.0'), (Compare-AppVersion '1.0-beta' '1.0')) @(-1, -1, 0)   # unknown segments count as 0
$json = '{"tag_name":"v1.1","body":"고친 점 하나\n둘째","assets":[{"name":"nextchair-1.1.zip","browser_download_url":"https://x/a.zip"},{"name":"nextchair-1.1.zip.sha256","browser_download_url":"https://x/a.sha"},{"name":"nextchair-tools-1.1.zip","browser_download_url":"https://x/t.zip"}]}'
$http = { param($url) $script:lastUrl = $url; $json | ConvertFrom-Json }
$r = Get-LatestRelease 'gaga/nextchair' $http
T 'rel-parse' @($r.Version, @($r.Assets).Count, $r.Assets[0].Name, $r.Assets[0].Url, $r.Notes.StartsWith('고친 점')) @('1.1', 3, 'nextchair-1.1.zip', 'https://x/a.zip', $true)
T 'rel-url' $script:lastUrl 'https://api.github.com/repos/gaga/nextchair/releases/latest'
T 'rel-fail-silent' ($null -eq (Get-LatestRelease 'gaga/nextchair' { throw 'offline' })) $true
T 'rel-bad-json' ($null -eq (Get-LatestRelease 'gaga/nextchair' { [pscustomobject]@{ nothing = 1 } })) $true
T 'rel-bad-repo' @(($null -eq (Get-LatestRelease '' $http)), ($null -eq (Get-LatestRelease 'a b/c' $http)), ($null -eq (Get-LatestRelease 'x/../y' $http))) @($true, $true, $true)
$cfgOn = [pscustomobject]@{ Repo = 'gaga/nextchair'; Check = $true }
T 'offer-none-when-same' ($null -eq (Get-UpdateOffer $cfgOn '1.1' $http)) $true
T 'offer-none-when-older' ($null -eq (Get-UpdateOffer $cfgOn '1.2' $http)) $true
T 'offer-none-when-disabled' ($null -eq (Get-UpdateOffer ([pscustomobject]@{ Repo = 'gaga/nextchair'; Check = $false }) '1.0' $http)) $true
T 'offer-none-when-norepo' ($null -eq (Get-UpdateOffer ([pscustomobject]@{ Repo = ''; Check = $true }) '1.0' $http)) $true
T 'offer-newer' @((Get-UpdateOffer $cfgOn '1.0' $http).Version) @('1.1')
T 'offer-manual-ignores-check' @((Get-UpdateOffer ([pscustomobject]@{ Repo = 'gaga/nextchair'; Check = $false }) '1.0' $http -Force).Version) @('1.1')
# Import-UpdateConfig reads config\update.json; missing / broken file = disabled
$tmp = Join-Path $env:TEMP ('upd_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path "$tmp\config" -Force | Out-Null
T 'cfg-missing' @((Import-UpdateConfig $tmp).Check, (Import-UpdateConfig $tmp).Repo) @($false, '')
[IO.File]::WriteAllText("$tmp\config\update.json", '{"repo":"gaga/nextchair","check":true}', (New-Object Text.UTF8Encoding $true))
T 'cfg-read' @((Import-UpdateConfig $tmp).Check, (Import-UpdateConfig $tmp).Repo) @($true, 'gaga/nextchair')
[IO.File]::WriteAllText("$tmp\config\update.json", '{broken', (New-Object Text.UTF8Encoding $true))
T 'cfg-broken' @((Import-UpdateConfig $tmp).Check) @($false)
Remove-Item $tmp -Recurse -Force
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n UPDATE CHECKS PASSED" -ForegroundColor Green }
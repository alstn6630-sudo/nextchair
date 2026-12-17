# Release.ps1 early checks (WP4c): version format, dirty tree, notes file. Nothing is built or uploaded.
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig
$ErrorActionPreference = 'Stop'
$repo = Join-Path $env:TEMP ('relrepo_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $repo | Out-Null
try {
    foreach ($d in 'tools', 'ui') { Copy-Item (Join-Path $root $d) (Join-Path $repo $d) -Recurse }
    $git = { param([string[]]$a) $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; & git -C $repo -c user.name=t -c user.email=t@t.t @a 2>&1 | Out-Null; $ErrorActionPreference = $eap }
    & $git @('init', '-q'); & $git @('add', '-A'); & $git @('commit', '-q', '-m', 'x')
    $notes = Join-Path $repo 'notes.txt'; [IO.File]::WriteAllText($notes, 'notes')
    function Invoke-Rel([string[]]$More) {
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        $msg = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repo 'tools\Release.ps1') @More 2>&1 | Out-String
        $code = $LASTEXITCODE; $ErrorActionPreference = $eap; @{ Code = $code; Text = $msg }
    }
    $r = Invoke-Rel @('-Version', '1.1', '-NotesFile', $notes, '-SkipTests')
    T 'release-version-format' @(($r.Code -ne 0), ($r.Text -match 'version must look like')) @($true, $true)
    $r = Invoke-Rel @('-Version', '1.1.0', '-NotesFile', (Join-Path $repo 'missing.txt'), '-SkipTests')
    T 'release-notes-missing' @(($r.Code -ne 0), ($r.Text -match 'notes file not found')) @($true, $true)
    [IO.File]::AppendAllText((Join-Path $repo 'tools\Add-Bom.ps1'), "`n# edit")
    $r = Invoke-Rel @('-Version', '1.1.0', '-NotesFile', $notes, '-SkipTests')
    T 'release-dirty-refused' @(($r.Code -ne 0), ($r.Text -match 'uncommitted')) @($true, $true)
    # git writes progress to stderr: that alone must not stop the script (it stops later, on the missing word list, not on git)
    & $git @('checkout', '--', 'tools\Add-Bom.ps1')
    . (Join-Path $repo 'ui\AppInfo.ps1'); $cur = $script:AppVersion
    $r = Invoke-Rel @('-Version', $cur, '-NotesFile', $notes, '-SkipTests', '-Forbidden', (Join-Path $repo 'no-such-list.txt'))
    T 'native-stderr-not-fatal' @(($r.Text -match 'forbidden word list not found'), ($r.Text -notmatch 'git status failed')) @($true, $true)
} finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
Complete-Tests

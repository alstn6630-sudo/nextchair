# Public-safe check tests: fake forbidden words only (the real list lives outside the repository).
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig
. (Join-Path $root 'tools\Test-PublicSafe.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference = 'Stop'
$enc = New-Object Text.UTF8Encoding $true
function Test-Throws([scriptblock]$B) { try { & $B | Out-Null; $false } catch { $true } }
$tmp = Join-Path $env:TEMP ('psafe_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path "$tmp\proj\sub" -Force | Out-Null
$fb = "$tmp\forbidden.txt"; [IO.File]::WriteAllText($fb, "# comment`r`nZZSECRETNAME`r`n가상금지어`r`n", $enc)
[IO.File]::WriteAllText("$tmp\proj\clean.ps1", "# nothing here`r`nWrite-Host 'hi'`r`n", $enc)
[IO.File]::WriteAllText("$tmp\proj\sub\bad.txt", "line one`r`nthe zzsecretname is here`r`nline three`r`n", $enc)
$r = @(Test-PublicSafe "$tmp\proj" $fb)
T 'safe-hit' $r @('sub\bad.txt:2')
$o = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Test-PublicSafe.ps1') -Path "$tmp\proj" -Forbidden $fb 2>&1 | Out-String)
T 'safe-hit-exit-and-silent' @($LASTEXITCODE, ($o -match 'sub\\bad\.txt:2'), ($o -match '(?i)zzsecretname'), ($o -match '가상금지어')) @(1, $true, $false, $false)
Remove-Item "$tmp\proj\sub\bad.txt"
T 'safe-clean' @(@(Test-PublicSafe "$tmp\proj" $fb).Count) @(0)
$o2 = (& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Test-PublicSafe.ps1') -Path "$tmp\proj" -Forbidden $fb 2>&1 | Out-String)
T 'safe-clean-exit' @($LASTEXITCODE) @(0)
# zip: inside an entry, and in an entry's file name
[IO.File]::WriteAllText("$tmp\proj\sub\z.md", "x`r`n가상금지어 appears`r`n", $enc)
$zp = "$tmp\a.zip"; [IO.Compression.ZipFile]::CreateFromDirectory("$tmp\proj", $zp)
T 'safe-zip' @(Test-PublicSafe $zp $fb | ForEach-Object { $_ -replace '\\', '/' }) @('a.zip!sub/z.md:2')
Remove-Item "$tmp\proj\sub\z.md"; [IO.File]::WriteAllText("$tmp\proj\sub\ZZSecretName.txt", 'ok', $enc)
T 'safe-file-name' @(Test-PublicSafe "$tmp\proj" $fb) @('sub\ZZSecretName.txt:0')
Remove-Item "$tmp\proj\sub\ZZSecretName.txt"
# binary files are skipped (extension, or a NUL byte)
[IO.File]::WriteAllBytes("$tmp\proj\x.exe", [Text.Encoding]::UTF8.GetBytes('ZZSECRETNAME'))
[IO.File]::WriteAllBytes("$tmp\proj\y.dat", [byte[]](0, 1, 2) + [Text.Encoding]::UTF8.GetBytes('ZZSECRETNAME'))
T 'safe-binary-skip' @(@(Test-PublicSafe "$tmp\proj" $fb).Count) @(0)
# empty / missing list is an error, not a pass
[IO.File]::WriteAllText("$tmp\e.txt", "# only comment`r`n", $enc)
T 'safe-empty-list' (Test-Throws { Test-PublicSafe "$tmp\proj" "$tmp\e.txt" }) $true
T 'safe-missing-list' (Test-Throws { Test-PublicSafe "$tmp\proj" "$tmp\nope.txt" }) $true
# -UseGit: ignored files are not scanned
if (Get-Command git -ErrorAction SilentlyContinue) {
    Remove-Item "$tmp\proj\x.exe", "$tmp\proj\y.dat" -Force
    Push-Location "$tmp\proj"; try {
        git init -q 2>&1 | Out-Null
        [IO.File]::WriteAllText("$tmp\proj\.gitignore", "docs/`r`n", (New-Object Text.UTF8Encoding $false))
        New-Item -ItemType Directory "$tmp\proj\docs" | Out-Null; [IO.File]::WriteAllText("$tmp\proj\docs\n.md", "ZZSECRETNAME`r`n", $enc)
        [IO.File]::WriteAllText("$tmp\proj\sub\bad2.txt", "ZZSECRETNAME`r`n", $enc)
    } finally { Pop-Location }
    T 'safe-usegit' @(Test-PublicSafe "$tmp\proj" $fb -UseGit) @('sub\bad2.txt:1')
    T 'safe-no-usegit-sees-ignored' @(@(Test-PublicSafe "$tmp\proj" $fb | Where-Object { $_ -like 'docs*' }).Count) @(1)
}
# --- WP6: UTF-16 files, single file (release notes), .gitignore kinds, pre-push hook ---
New-Item -ItemType Directory "$tmp\u16dir" -Force | Out-Null
[IO.File]::WriteAllText("$tmp\u16dir\u16.txt", "x`r`nZZSECRETNAME here`r`n", [Text.Encoding]::Unicode)
T 'publicsafe-utf16-caught' @(Test-PublicSafe "$tmp\u16dir" $fb) @('u16.txt:2')
$notes = "$tmp\notes.md"; [IO.File]::WriteAllText($notes, "ok`r`nZZSECRETNAME`r`n", $enc)
T 'publicsafe-notes-file' @(Test-PublicSafe $notes $fb) @('notes.md:2')
if (Get-Command git -ErrorAction SilentlyContinue) {
    $gr = "$tmp\gi"; New-Item -ItemType Directory "$gr\tools\cua-driver" -Force | Out-Null
    Copy-Item (Join-Path $script:HarnessRepoRoot '.gitignore') "$gr\.gitignore"
    Push-Location $gr; try {
        git init -q 2>&1 | Out-Null
        $kinds = 'a.xlsx', 'a.xls', 'a.csv', 'a.tsv', 'a.jpg', 'a.jpeg', 'a.zip', 'a.log', 'a.dpapi', 'a.bak', 'tools/cua-driver/cua-driver.exe'
        $ign = @($kinds | ForEach-Object { git check-ignore -q $_; if ($LASTEXITCODE -eq 0) { $_ } })
        T 'gitignore-blocks-private-kinds' @($ign.Count) @($kinds.Count)
        $keep = @('tools/cua-driver/SHA256SUMS', 'tools/cua-driver/SOURCE.md', 'tools/cua-driver/VERSION') | ForEach-Object { git check-ignore -q $_; $LASTEXITCODE }
        T 'gitignore-keeps-cua-sums-source' @($keep) @(1, 1, 1)
    } finally { Pop-Location }
    $hk = "$tmp\hookrepo"; New-Item -ItemType Directory $hk | Out-Null; Push-Location $hk; try { git init -q 2>&1 | Out-Null } finally { Pop-Location }
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Install-Hooks.ps1') -RepoRoot $hk | Out-Null
    $hf = Join-Path $hk '.git\hooks\pre-push'
    T 'prepush-hook-written' @((Test-Path $hf), ((Test-Path $hf) -and ((Get-Content $hf -Raw) -match 'Test-PublicSafe\.ps1')), ((Test-Path $hf) -and ((Get-Content $hf -Raw) -match '-UseGit'))) @($true, $true, $true)
}
Remove-Item $tmp -Recurse -Force
Complete-Tests

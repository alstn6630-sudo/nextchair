# Public-safe check tests: fake forbidden words only (the real list lives outside the repository).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'tools\Test-PublicSafe.ps1')
Add-Type -AssemblyName System.IO.Compression.FileSystem
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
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
Remove-Item $tmp -Recurse -Force
if ($script:fail) { Write-Host "$script:fail of $script:n FAILED" -ForegroundColor Red; exit 1 } else { Write-Host "ALL $script:n PUBLIC SAFE CHECKS PASSED" -ForegroundColor Green }
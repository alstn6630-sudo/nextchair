# Install-Hooks.ps1 - installs a pre-push hook that runs the public-safe check (tools\Test-PublicSafe.ps1 -UseGit) and refuses the push when it fails.
# Local to this PC (.git\hooks is not committed). Run once:  powershell -File tools\Install-Hooks.ps1
param([string]$RepoRoot = '')
$ErrorActionPreference = 'Stop'
if (-not $RepoRoot) { $RepoRoot = Split-Path $PSScriptRoot -Parent }
$hooks = Join-Path $RepoRoot '.git\hooks'
if (-not (Test-Path -LiteralPath $hooks)) { throw "not a git repository: $RepoRoot" }
$hook = @'
#!/bin/sh
# nextchair pre-push: the public-safe check must pass before anything is pushed
root="$(git rev-parse --show-toplevel)"
forbidden="$root/../nextchair-private/forbidden.txt"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root/tools/Test-PublicSafe.ps1" -Path "$root" -Forbidden "$forbidden" -UseGit
status=$?
if [ $status -ne 0 ]; then
  echo "push refused: tools/Test-PublicSafe.ps1 -UseGit failed (exit $status)"
  exit 1
fi
exit 0
'@
$p = Join-Path $hooks 'pre-push'
[IO.File]::WriteAllText($p, ($hook -replace "`r`n", "`n") + "`n", (New-Object Text.UTF8Encoding $false))   # sh needs LF and no BOM
Write-Output "installed: $p"

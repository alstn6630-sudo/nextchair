# Agent cursor overlay helper tests (no EMR, no real cursor; cua-driver is never reached here).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'io\AgentCursor.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }

$e = [IntPtr]100; $o = [IntPtr]200
T 'vis-table' @((Test-AgentCursorVisible $true $true $e $e $e), (Test-AgentCursorVisible $false $false $e $e $e), (Test-AgentCursorVisible $false $true $o $e $e), (Test-AgentCursorVisible $false $true $e $o $e), (Test-AgentCursorVisible $false $true 'skip' $e $e), (Test-AgentCursorVisible $false $true $e $e $e)) @($false, $false, $false, $false, $true, $true)
$mp = New-AgentCursorMoveParams 10 20 '케이스 집계 중'; T 'move-scope-window' @($mp.scope, $mp.x, $mp.y, $mp.session) @('window', 10, 20, '케이스 집계 중')
T 'src-no-desktop' ([bool]((Get-Content (Join-Path $root 'io\AgentCursor.ps1') -Raw -Encoding UTF8) -match 'desktop')) $false
T 'json-ascii' (ConvertTo-CuaJson @{ session = '케이스' }) '{"session":"\ucf00\uc774\uc2a4"}'
$bad = [pscustomobject]@{ CuaExe = 'C:\nope\cua-driver.exe'; CuaSession = 'x' }
$f0 = $script:AgentCursor.Fails
$sw = [Diagnostics.Stopwatch]::StartNew(); Send-CuaQuiet $bad 'move_cursor' @{ x = 1; y = 1 }; T 'send-bad-fast' @(($sw.ElapsedMilliseconds -lt 50), ($script:AgentCursor.Fails - $f0)) @($true, 1)
$p1 = Start-Process powershell -ArgumentList '-NoProfile -Command Start-Sleep 5' -PassThru -WindowStyle Hidden; $p2 = Start-Process powershell -ArgumentList '-NoProfile -Command Start-Sleep 5' -PassThru -WindowStyle Hidden
$script:AgentCursor.Procs.Clear(); $script:AgentCursor.Procs.Add($p1); $script:AgentCursor.Procs.Add($p2); $d0 = $script:AgentCursor.Dropped
Send-CuaQuiet $bad 'move_cursor' @{ x = 1; y = 1 }; T 'send-third-dropped' ($script:AgentCursor.Dropped - $d0) 1
$d1 = $script:AgentCursor.Dropped; $sentHide = Send-CuaQuiet $bad 'set_agent_cursor_enabled' @{ enabled = $false }
T 'hide-never-dropped' @(($script:AgentCursor.Dropped - $d1), $sentHide) @(0, $false); $p1.Kill(); $p2.Kill()
$ok = $true; try { Move-AgentCursorTo ([IntPtr]::Zero); [void](Update-AgentCursorVisibility ([IntPtr]::Zero)); Stop-AgentCursor } catch { $ok = $false }; T 'never-throws' $ok $true

# with fakes: what is sent, and when
$script:sent = @(); $script:sendOk = $true; function Send-CuaQuiet($Cfg, $Tool, $Params, $WaitMs = 0) { $script:sent += $Tool; $script:sendOk }
function Test-AgentCursorShown([IntPtr]$h) { $true }; function Get-AgentTargetPoint([IntPtr]$h) { @(50, 60) }
$script:AgentCursor.Enabled = $true; $script:AgentCursor.LastTarget = $null
Move-AgentCursorTo ([IntPtr]5); Move-AgentCursorTo ([IntPtr]5); T 'move-once-same-target' @($script:sent | Where-Object { $_ -eq 'move_cursor' }).Count 1
Move-AgentCursorTo ([IntPtr]6); T 'move-new-target' @($script:sent | Where-Object { $_ -eq 'move_cursor' }).Count 2
$script:seq = @($true, $true, $false, $false, $true); $script:si = 0
function Test-AgentCursorShown([IntPtr]$h) { $v = $script:seq[$script:si]; $script:si++; $v }
$script:sent = @(); $script:AgentCursor.Enabled = $null
1..5 | ForEach-Object { [void](Update-AgentCursorVisibility ([IntPtr]5)) }
T 'vis-toggle-once' @($script:sent | Where-Object { $_ -eq 'set_agent_cursor_enabled' }).Count 3
$script:sendOk = $false; $script:seq = @($false, $false); $script:si = 0; $script:sent = @(); $script:AgentCursor.Enabled = $true
1..2 | ForEach-Object { [void](Update-AgentCursorVisibility ([IntPtr]5)) }; $script:sendOk = $true
T 'vis-retry-after-failed-send' @(($script:sent | Where-Object { $_ -eq 'set_agent_cursor_enabled' }).Count, $script:AgentCursor.Enabled) @(2, $true)
function Test-AgentCursorShown([IntPtr]$h) { $false }
$script:sent = @(); $script:AgentCursor.Enabled = $false; $script:AgentCursor.LastTarget = $null
Move-AgentCursorTo ([IntPtr]7); T 'hidden-no-move' @($script:sent | Where-Object { $_ -eq 'move_cursor' }).Count 0
$script:sent = @(); Start-AgentCursor $bad '케이스 집계 중' ([IntPtr]9); Stop-AgentCursor
T 'session-start-stop' ($script:sent -join ',') 'start_session,end_session'
T 'state-reset' @(($null -eq $script:AgentCursor.Session), ($null -eq $script:AgentCursor.Enabled)) @($true, $true)

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) AGENT CURSOR CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

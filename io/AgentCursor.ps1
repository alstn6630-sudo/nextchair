# AgentCursor.ps1 - shows colleagues that the program is working: cua-driver draws its own overlay cursor (with the
# session name as a badge) gliding to each EMR control the case tally presses. The real mouse pointer never moves:
# move_cursor is always sent with the window scope (screen coordinates of the overlay only).
# Shown only while the dedicated EMR window is really visible, so it never wanders over the window the user works in.
# Best effort: nothing here may stop or slow reading. Calls are fire-and-forget; every public function swallows errors.

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class AgentCursorWin {
  [StructLayout(LayoutKind.Sequential)] public struct PT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct RC { public int L, T, R, B; }
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(PT p);
  [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint f);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RC r);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  public static IntPtr RootAt(int x, int y) { PT p; p.X = x; p.Y = y; IntPtr w = WindowFromPoint(p); return w == IntPtr.Zero ? w : GetAncestor(w, 2); }
  public static IntPtr Root(IntPtr h) { return h == IntPtr.Zero ? h : GetAncestor(h, 2); }
  public static uint PidOf(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return p; }
}
'@

if (-not $script:AgentCursor) {
    $script:AgentCursor = @{ Cfg = $null; Session = $null; EmrHwnd = [IntPtr]::Zero; Enabled = $null; LastTarget = $null
                             Procs = (New-Object System.Collections.Generic.List[System.Diagnostics.Process]); Fails = 0; Dropped = 0 }
}

# JSON with every non-ASCII character escaped, so the child's console code page cannot garble Korean text.
function ConvertTo-CuaJson([hashtable]$Params) {
    $j = $Params | ConvertTo-Json -Compress -Depth 6
    $sb = New-Object Text.StringBuilder
    foreach ($ch in $j.ToCharArray()) { if ([int]$ch -gt 127) { [void]$sb.AppendFormat('\u{0:x4}', [int]$ch) } else { [void]$sb.Append($ch) } }
    $sb.ToString()
}

# Fire-and-forget cua call; $true when the command was started. Moves may be dropped when two are still running;
# session and show/hide commands never are (a lost "hide" would leave the overlay over the user's window).
function Send-CuaQuiet($Cfg, [string]$Tool, [hashtable]$Params, [int]$WaitMs = 0) {
    try {
        $st = $script:AgentCursor
        foreach ($p in @($st.Procs.ToArray())) {
            try { if ($p.HasExited) { [void]$st.Procs.Remove($p) } elseif (((Get-Date) - $p.StartTime).TotalSeconds -gt 2) { $p.Kill(); [void]$st.Procs.Remove($p) } } catch { [void]$st.Procs.Remove($p) }
        }
        if ($st.Procs.Count -ge 2 -and $Tool -eq 'move_cursor') { $st.Dropped++; return $false }
        if (-not $Cfg -or -not $Cfg.CuaExe -or -not (Test-Path $Cfg.CuaExe)) { $st.Fails++; return $false }
        if (-not $Params.ContainsKey('session') -and $st.Session) { $Params['session'] = $st.Session }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $Cfg.CuaExe; $psi.Arguments = "call $Tool"
        $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $false; $psi.RedirectStandardError = $false
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.StandardInput.Write((ConvertTo-CuaJson $Params)); $p.StandardInput.Close()
        $st.Procs.Add($p)
        if ($WaitMs -gt 0) { [void]$p.WaitForExit($WaitMs) }
        return $true
    } catch { $script:AgentCursor.Fails++; return $false }
}

function New-AgentCursorMoveParams([double]$X, [double]$Y, $Session) { @{ x = $X; y = $Y; scope = 'window'; session = "$Session" } }

# Visible = EMR window not minimized, visible, and the EMR window itself is what lies under both the target point and
# its centre ('skip' = the overlay's own window, which may lie on top).
function Test-AgentCursorVisible([bool]$Iconic, [bool]$Visible, $RootAtTarget, $RootAtCenter, $EmrHwnd) {
    if ($Iconic -or -not $Visible) { return $false }
    foreach ($r in @($RootAtTarget, $RootAtCenter)) {
        if ("$r" -eq 'skip') { continue }
        if ($null -eq $r -or [IntPtr]$r -ne [IntPtr]$EmrHwnd) { return $false }
    }
    $true
}

function Get-AgentRootAt([int]$X, [int]$Y, [int[]]$SkipPids) {
    $h = [AgentCursorWin]::RootAt($X, $Y)
    if ($h -ne [IntPtr]::Zero -and $SkipPids -and ($SkipPids -contains [int][AgentCursorWin]::PidOf($h))) { return 'skip' }
    $h
}

function Get-AgentTargetPoint([IntPtr]$Hwnd) {
    $r = New-Object AgentCursorWin+RC
    if (-not [AgentCursorWin]::GetWindowRect($Hwnd, [ref]$r)) { return $null }
    @([int](($r.L + $r.R) / 2), [int](($r.T + $r.B) / 2))
}

function Test-AgentCursorShown([IntPtr]$TargetHwnd) {
    $emr = [IntPtr]$script:AgentCursor.EmrHwnd
    if ($emr -eq [IntPtr]::Zero) { return $false }
    $tp = Get-AgentTargetPoint $TargetHwnd; $cp = Get-AgentTargetPoint $emr
    if (-not $tp -or -not $cp) { return $false }
    $skip = @(Get-Process cua-driver* -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    Test-AgentCursorVisible ([AgentCursorWin]::IsIconic($emr)) ([AgentCursorWin]::IsWindowVisible($emr)) (Get-AgentRootAt $tp[0] $tp[1] $skip) (Get-AgentRootAt $cp[0] $cp[1] $skip) $emr
}

function Start-AgentCursor($Cfg, [string]$Session, [IntPtr]$EmrHwnd) {
    try {
        $st = $script:AgentCursor
        $top = if ($EmrHwnd -ne [IntPtr]::Zero) { [AgentCursorWin]::Root($EmrHwnd) } else { $EmrHwnd }   # a form handle is a child: compare top-level windows
        $st.Cfg = $Cfg; $st.Session = $Session; $st.EmrHwnd = $top; $st.Enabled = $null; $st.LastTarget = $null
        [void](Send-CuaQuiet $Cfg 'start_session' @{ session = $Session; cursor_badge = @{ show_session_label = $true }; cursor_motion = @{ timing = 'fixed'; glide_duration_ms = 300; idle_hide_ms = 20000 } })
    } catch { $script:AgentCursor.Fails++ }
}

# Shows or hides the overlay to match the EMR window; sends only on a change. Returns whether it is shown.
function Update-AgentCursorVisibility([IntPtr]$TargetHwnd) {
    try {
        $st = $script:AgentCursor
        $shown = [bool](Test-AgentCursorShown $TargetHwnd)
        if ($st.Enabled -ne $shown) { if (Send-CuaQuiet $st.Cfg 'set_agent_cursor_enabled' @{ session = "$($st.Session)"; enabled = $shown }) { $st.Enabled = $shown } }   # not sent: retried next time
        return $shown
    } catch { $script:AgentCursor.Fails++; return $false }
}

function Move-AgentCursorTo([IntPtr]$Hwnd) {
    try {
        $st = $script:AgentCursor
        if (-not (Update-AgentCursorVisibility $Hwnd)) { $st.LastTarget = $null; return }
        if ($st.LastTarget -and [IntPtr]$st.LastTarget -eq $Hwnd) { return }
        $pt = Get-AgentTargetPoint $Hwnd
        if (-not $pt) { return }
        if (Send-CuaQuiet $st.Cfg 'move_cursor' (New-AgentCursorMoveParams $pt[0] $pt[1] $st.Session) -WaitMs 300) { $st.LastTarget = $Hwnd }
    } catch { $script:AgentCursor.Fails++ }
}

# Called before every cua click (they share the session): hidden while the EMR window is covered or minimized.
# No-op when no cursor session was started (e.g. tests, or AgentCursor.ps1 not loaded by the caller).
function Sync-AgentCursor([IntPtr]$TargetHwnd) {
    try { if ($script:AgentCursor -and $script:AgentCursor.Session) { [void](Update-AgentCursorVisibility $TargetHwnd) } } catch {}
}

function Stop-AgentCursor {
    try {
        $st = $script:AgentCursor
        if ($st.Session) { [void](Send-CuaQuiet $st.Cfg 'end_session' @{ session = "$($st.Session)" }) }
        $st.Session = $null; $st.Enabled = $null; $st.LastTarget = $null; $st.EmrHwnd = [IntPtr]::Zero
    } catch { $script:AgentCursor.Fails++ }
}

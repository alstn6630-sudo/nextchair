# EmrAutomation.ps1 - shared EMR helpers: the cua-driver client, picking the EMR window, finding the reservation screens.
# Rules: never SendInput / SetForegroundWindow; every step verified; unknown state -> throw EmrError(stage).
# The program never presses the EMR's Excel button and never saves anything from the EMR (the screen is read by OCR).
# Findings (measured): cua cannot read the EMR main form, but reads the reservation child window when given its HWND;
#   date pickers are NOT visible to cua (FastEmr.ps1 / EmrDateTyped.ps1 drive them with window messages).
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes

function New-EmrError([string]$Stage, [string]$Message) {
    $e = New-Object System.Exception("[$Stage] $Message"); $e.Data['Stage'] = $Stage; $e
}

# ---- Cua client -------------------------------------------------------------------------------
function Invoke-Cua($Cfg, [string]$Tool, $Params = @{}, [int]$TimeoutMs = 30000) {
    if (-not (Test-Path $Cfg.CuaExe)) { throw (New-EmrError 'driver' "cua-driver not found: $($Cfg.CuaExe)") }
    if (-not $Params.ContainsKey('session')) { $Params['session'] = $Cfg.CuaSession }
    # a cua click may draw the session's overlay cursor: hide it first while the EMR window is covered (AgentCursor.ps1, when loaded)
    if ($Tool -in 'click', 'set_value' -and $Params.ContainsKey('window_id') -and (Get-Command Sync-AgentCursor -ErrorAction SilentlyContinue)) { Sync-AgentCursor ([IntPtr][int64]$Params['window_id']) }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Cfg.CuaExe; $psi.Arguments = "call $Tool"
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    # non-ASCII (Korean session label, doctor name) as \uXXXX: the child's console code page cannot garble it
    $j = $Params | ConvertTo-Json -Compress -Depth 6; $sb = New-Object Text.StringBuilder
    foreach ($ch in $j.ToCharArray()) { if ([int]$ch -gt 127) { [void]$sb.AppendFormat('\u{0:x4}', [int]$ch) } else { [void]$sb.Append($ch) } }
    $p.StandardInput.Write($sb.ToString()); $p.StandardInput.Close()
    $errTask = $p.StandardError.ReadToEndAsync(); $outTask = $p.StandardOutput.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutMs)) { try { $p.Kill() } catch {}; throw (New-EmrError 'driver' "$Tool timed out") }
    $out = $outTask.Result
    if ($p.ExitCode -ne 0) { $er = $errTask.Result; if ($er.Length -gt 160) { $er = $er.Substring(0,160) }; throw (New-EmrError 'driver' "$Tool failed (exit $($p.ExitCode)) $er $($out.Substring(0,[math]::Min(160,$out.Length)))") }
    if ($out.Trim().StartsWith('{')) { $out | ConvertFrom-Json } else { $out }
}

# The cua-driver files must be the ones the release was built with: tools\cua-driver\SHA256SUMS lists '<sha256>  <file name>' per line.
# Hashing 100 MB is slow, so a file's result is remembered by its length and write time for the rest of the session.
if (-not (Get-Variable CuaHashCount -Scope Script -ErrorAction SilentlyContinue)) { $script:CuaHashCount = 0 }
if (-not (Get-Variable CuaHashCache -Scope Script -ErrorAction SilentlyContinue)) { $script:CuaHashCache = @{} }
function Test-CuaDriverIntegrity([string]$Root) {
    $dir = Join-Path $Root 'tools\cua-driver'; $list = Join-Path $dir 'SHA256SUMS'
    if (-not (Test-Path -LiteralPath $list)) { return @{ Ok = $false; Problem = 'cua-driver hash list (SHA256SUMS) not found' } }
    $bad = @()
    foreach ($line in (Get-Content -LiteralPath $list -Encoding UTF8)) {
        $m = [regex]::Match("$line", '^([0-9a-fA-F]{64})\s+(\S+)\s*$'); if (-not $m.Success) { continue }
        $want = $m.Groups[1].Value.ToLower(); $name = $m.Groups[2].Value; $f = Join-Path $dir $name
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { $bad += $name; continue }
        $fi = Get-Item -LiteralPath $f; $key = "$($fi.FullName)|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
        $got = $script:CuaHashCache[$key]
        if (-not $got) { $got = (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLower(); $script:CuaHashCount++; $script:CuaHashCache[$key] = $got }
        if ($got -ne $want) { $bad += $name }
    }
    if ($bad.Count) { return @{ Ok = $false; Problem = ('cua-driver files differ from the release: ' + ($bad -join ', ')) } }
    @{ Ok = $true; Problem = '' }
}

function Initialize-CuaDaemon($Cfg) {
    if (-not (Test-Path $Cfg.CuaExe)) { throw (New-EmrError 'driver' "cua-driver not found: $($Cfg.CuaExe)") }
    $ci = Test-CuaDriverIntegrity (Split-Path (Split-Path (Split-Path $Cfg.CuaExe -Parent) -Parent) -Parent)
    if (-not $ci.Ok) { throw (New-EmrError 'driver' '화면 조작 도구 파일이 배포본과 다릅니다. 전체 zip으로 다시 설치하세요.') }
    if ((& $Cfg.CuaExe status 2>&1 | Out-String) -match 'daemon is running') { return }
    Start-Process $Cfg.CuaExe -ArgumentList 'serve' -WindowStyle Hidden
    for ($i = 0; $i -lt 20; $i++) { Start-Sleep -Milliseconds 500; if ((& $Cfg.CuaExe status 2>&1 | Out-String) -match 'daemon is running') { return } }
    throw (New-EmrError 'driver' 'cua-driver daemon did not start')
}

# ---- UI tree helpers (pure, unit-tested) -------------------------------------------------------
# Lines look like:  - [12] Button "조 회" [id=btnSearch enabled=true actions=[invoke]]
function ConvertFrom-CuaTree([string]$Markdown) {
    foreach ($line in ($Markdown -split "`n")) {
        $m = [regex]::Match($line, '^\s*-\s*\[(\d+)\]\s+(\w+)(?:\s+"([^"]*)")?(.*)$')
        if ($m.Success) {
            [pscustomobject]@{ Index = [int]$m.Groups[1].Value; Type = $m.Groups[2].Value; Name = $m.Groups[3].Value
                               Rest = $m.Groups[4].Value; Id = ([regex]::Match($m.Groups[4].Value, 'id=([^\s\]]+)').Groups[1].Value) }
        }
    }
}
# Exact match by automation Id (preferred) or whitespace-insensitive name; $null unless exactly ONE element matches.
function Find-CuaElement($Elements, [string]$NameLike, [string]$Type = '') {
    $key = $NameLike -replace '\s', ''
    $m = @($Elements | Where-Object { ($_.Id -eq $NameLike -or (($_.Name -replace '\s', '') -eq $key)) -and (-not $Type -or $_.Type -eq $Type) })
    if ($m.Count -eq 1) { $m[0] } else { $null }
}

# ---- Locating the EMR reservation screen (read-only native UI Automation; moves nothing) -------
# The EMR can run as several processes of the same name (main + reservation list): pick the one whose title is the reservation list.
# Window/form title made safe for the diagnostics file: keeps '[XxxForm]' tokens and plain screen names (…리스트, [화면]);
# anything else (a chart title could hold a patient name or number) becomes '(other)'.
function ConvertTo-SafeFormName([string]$Name) {
    $forms = @([regex]::Matches($Name, '\[\w+Form\]') | ForEach-Object { $_.Value })
    if ($forms.Count) { return ($forms -join ' ') }
    $n = ($Name -replace '\s+', ' ').Trim()
    if ($n -notmatch '\d{4,}' -and ($n -match '^[가-힣 ]{2,20}리스트$' -or $n -match '^\[[^\]]{1,20}\]$')) { return $n }
    '(other)'
}
# Which EMR window the free-slot lookup may drive. Each EMR window is its own process and every window has the same forms,
# so the title (the tab in front) is the only clue. Never: a bare login window, a window showing 환자진료/차트/진료.
# Exactly one candidate (or the window the user picked, or the one reservation-list window) -> that one; else none ('ambiguous'):
# the program then asks the user instead of guessing (a guess could drive the window the user is treating a patient in).
$script:SlotEmrPid = 0                # picked by the user (this app session only; PIDs change when the EMR restarts)
$script:SlotEmrPickReason = $null     # 'window' (none) | 'ambiguous' (2 or more) | $null (picked)
function Get-EmrTabName([string]$Title) { [regex]::Match("$Title", '- \[([^\]]+)\]\s*$').Groups[1].Value }
function Select-SlotEmrProcess($Procs, [int]$PreferPid = 0) {
    $cands = @($Procs | Where-Object {
        $t = "$($_.MainWindowTitle)"
        $_.MainWindowHandle -and [int64]$_.MainWindowHandle -ne 0 -and $t -match '치과병원 - \[' -and (Get-EmrTabName $t) -notmatch '환자진료|차트|진료'
    })
    if ($cands.Count -eq 0) { return @{ Proc = $null; Reason = 'window'; Cands = @() } }
    if ($PreferPid) { $keep = @($cands | Where-Object { $_.Id -eq $PreferPid }); if ($keep.Count -eq 1) { return @{ Proc = $keep[0]; Reason = $null; Cands = $cands } } }
    if ($cands.Count -eq 1) { return @{ Proc = $cands[0]; Reason = $null; Cands = $cands } }
    $resv = @($cands | Where-Object { "$($_.MainWindowTitle)" -like '*예약리스트*' })
    if ($resv.Count -eq 1) { return @{ Proc = $resv[0]; Reason = $null; Cands = $cands } }
    @{ Proc = $null; Reason = 'ambiguous'; Cands = $cands }
}
function Get-EmrProcess($Cfg) {
    $r = Select-SlotEmrProcess @(Get-Process $Cfg.Emr.processName -ErrorAction SilentlyContinue) $script:SlotEmrPid
    $script:SlotEmrPickReason = $r.Reason
    $r.Proc
}
Add-Type -ErrorAction SilentlyContinue @"
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public class EmrWalk {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RC r);
  [StructLayout(LayoutKind.Sequential)] public struct RC { public int L, T, R, B; }
  public class Win { public IntPtr Hwnd; public string Cls; public string Text; public bool Visible; public int L, T, W, H; }
  // All descendant windows (native, fast even when the EMR has many forms open).
  public static List<Win> Children(IntPtr parent) {
    var list = new List<Win>();
    EnumChildWindows(parent, (h, l) => {
      var c = new StringBuilder(256); GetClassName(h, c, 256); var t = new StringBuilder(256); GetWindowText(h, t, 256);
      RC r; GetWindowRect(h, out r);
      list.Add(new Win { Hwnd = h, Cls = c.ToString(), Text = t.ToString(), Visible = IsWindowVisible(h), L = r.L, T = r.T, W = r.R - r.L, H = r.B - r.T });
      return true; }, IntPtr.Zero);
    return list;
  }
}
"@
# Finds the visible form of $Cfg.Emr.screenName in any signed-in EMR window (native window list; UI Automation got very slow with many forms open).
function Get-EmrScreen($Cfg) {
    # Touching UI Automation once switches this process to the DPI mode all capture sizes/OCR settings were measured in. Keep it.
    if (-not $script:UiaWarm) { [void][System.Windows.Automation.AutomationElement]::RootElement.Current.Name; $script:UiaWarm = $true }
    $procs = @(Get-Process $Cfg.Emr.processName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero })
    if ($procs.Count -eq 0) { throw (New-EmrError 'window' 'EMR is not running') }
    $pref = Get-EmrProcess $Cfg
    # only the EMR window the program works in (the one tabs are clicked in), never another window the user is busy with
    $ordered = @($procs | Where-Object { $pref -and $_.Id -eq $pref.Id })
    foreach ($p in $ordered) {
        $w = @([EmrWalk]::Children($p.MainWindowHandle) | Where-Object { $_.Visible -and $_.W -gt 200 -and $_.H -gt 200 -and $_.Text -like "*$($Cfg.Emr.screenName)*" }) | Select-Object -First 1
        if ($w) { return [pscustomobject]@{ Pid = $p.Id; Hwnd = [int]$w.Hwnd; Rect = [pscustomobject]@{ X = $w.L; Y = $w.T; Width = $w.W; Height = $w.H } } }
    }
    throw (New-EmrError 'screen' "Open the '$($Cfg.Emr.screenName)' screen in the EMR first (and restore the EMR window if it is minimized).")
}

function Read-EmrTree($Cfg, $Scr) {
    $s = Invoke-Cua $Cfg 'get_window_state' @{ pid = $Scr.Pid; window_id = $Scr.Hwnd; include_screenshot = $false; max_elements = 400 }
    [pscustomobject]@{ Snapshot = $s.snapshot_id; Elements = @(ConvertFrom-CuaTree $s.tree_markdown) }
}

function Invoke-EmrToggle($Cfg, $Scr, $El) {   # accessibility invoke on a non-blocking control (checkbox)
    if (-not $El -or $El.Rest -notmatch 'invoke|toggle') { throw (New-EmrError 'view' 'view toggle not available') }
    $tree = Read-EmrTree $Cfg $Scr; $El = Find-CuaElement $tree.Elements $El.Id
    [void](Invoke-Cua $Cfg 'click' @{ pid = $Scr.Pid; window_id = $Scr.Hwnd; element_token = "$($tree.Snapshot):$($El.Index)" })
}

Add-Type -ErrorAction SilentlyContinue @"
using System; using System.Runtime.InteropServices;
public class EmrWin { [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l); }
"@
# Press the OK button of a message box natively (BM_CLICK posted to the button window: no focus, no cursor, no driver lane needed).
function Close-EmrMessageBox([int]$Hwnd) {
    $w = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]$Hwnd)
    foreach ($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
        if ($e.Current.AutomationId -eq '2' -and $e.Current.NativeWindowHandle) { return [EmrWin]::PostMessage([IntPtr]$e.Current.NativeWindowHandle, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero) }
    }
    $false
}

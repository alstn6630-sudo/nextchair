# TabSwitch.ps1 - switches the EMR sub-tab (일일 과별 / 일일 의사별 ...) by posting mouse messages to the tab row:
# no cursor movement, no focus change. Needs ScreenReader.ps1 + EmrAutomation.ps1 loaded first.
Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class TabClick {
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [DllImport("user32.dll")] static extern IntPtr ChildWindowFromPointEx(IntPtr p, POINT pt, uint flags);
  [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr h, ref POINT pt);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  // physical screen point -> deepest visible child window of 'top' containing it, plus the point in that window's client coords (physical).
  public static IntPtr Deepest(IntPtr top, int sx, int sy, out int cx, out int cy) {
    IntPtr cur = top; POINT p = new POINT { X = sx, Y = sy };
    for (int i = 0; i < 20; i++) { POINT q = p; ScreenToClient(cur, ref q); IntPtr c = ChildWindowFromPointEx(cur, q, 0x1 | 0x2 | 0x4); if (c == IntPtr.Zero || c == cur) break; cur = c; }
    POINT r = p; ScreenToClient(cur, ref r); cx = r.X; cy = r.Y; return cur;
  }
  public static void Click(IntPtr h, int x, int y) { IntPtr l = (IntPtr)((y << 16) | (x & 0xFFFF));
    PostMessage(h, 0x200, IntPtr.Zero, l); PostMessage(h, 0x201, (IntPtr)1, l); PostMessage(h, 0x202, IntPtr.Zero, l); }
}
'@

# Finds the tab label (space separated words, e.g. '일일 의사별 예약 리스트') in the tab row by OCR and clicks it.
# The label as written, then (for a name of several words) with the spaces removed: the OCR often joins a tab name into one word.
function Get-TabLabelVariants([string]$Label) {
    $l = ($Label -replace '\s+', ' ').Trim(); $v = @($l)
    if ($l -match ' ') { $v += ($l -replace ' ', '') }
    $v
}

# $Want = the label's words; returns the runs of consecutive OCR words (same text row) that spell it. A one-word label also matches inside a longer word.
function Find-TabLabelHits($Ws, [string[]]$Want) {
    $ws = @($Ws); $hits = @()
    for ($i = 0; $i -le $ws.Count - $Want.Count; $i++) {
        $ok = $true
        for ($k = 0; $k -lt $Want.Count; $k++) { if (($ws[$i + $k].Text -ne $Want[$k] -and -not ($Want.Count -eq 1 -and $ws[$i + $k].Text -like ('*' + $Want[$k] + '*'))) -or [math]::Abs($ws[$i + $k].Y - $ws[$i].Y) -gt 8) { $ok = $false; break } }
        if ($ok) { $hits += , @($ws[$i..($i + $Want.Count - 1)]) }
    }
    $hits
}
function Select-EmrTab($Cfg, [string]$Label, [string]$Row = 'tab', [int]$ProcId = 0, [switch]$NoClick) {   # Row: 'tab' (tab rows) | 'toolbar' (top button bar)
    $p = if ($ProcId) { Get-Process -Id $ProcId -ErrorAction SilentlyContinue } else { Get-EmrProcess $Cfg }
    if (-not $p) { throw (New-EmrError 'window' 'EMR is not running') }
    $main = [int]$p.MainWindowHandle
    $r = New-Object PwCap+RECT; [void][PwCap]::GetWindowRect([IntPtr]$main, [ref]$r)   # logical (DPI-virtualized) rect
    $bmp = Get-WindowBitmap $main
    try {
        # PrintWindow draws the window at physical size into a logical-size canvas: measure the drawn width (title bar row) to get logical/physical
        $drawn = 0; for ($x = $bmp.Width - 1; $x -gt 0; $x--) { $px = $bmp.GetPixel($x, 6); if (-not ($px.R -eq 255 -and $px.G -eq 255 -and $px.B -eq 254)) { $drawn = $x + 1; break } }
        if ($drawn -lt 400) { throw (New-EmrError 'tab' 'Could not measure the EMR window capture.') }
        $scale = [double]($r.R - $r.L) / $drawn
        # search the whole top area (toolbar + tab rows); positions differ with screen scaling, so no fixed band
        $by0 = 20; $bh = [int][math]::Min($bmp.Height - $by0, 220)
        $band = Get-CropScaled $bmp 0 $by0 $bmp.Width $bh 2
        try { $ws = @(Invoke-OcrBitmap $band | ForEach-Object { [pscustomobject]@{ Text = $_.Text; X = $_.X / 2; Y = $_.Y / 2 + $by0; W = $_.W / 2; H = $_.H / 2 } }) } finally { $band.Dispose() }
    } finally { $bmp.Dispose() }
    $hits = @(); $want = @()
    foreach ($lv in (Get-TabLabelVariants $Label)) {   # the OCR may read a tab name as several words or as one (\"A B C\" -> \"ABC\")
        $want = @($lv -split '\s+'); $hits = @(Find-TabLabelHits $ws $want)
        if ($hits.Count) { break }
    }
    # the same word can be both a toolbar button (higher) and a tab (lower): pick by row
    $hit = $null
    if ($hits.Count -gt 0) { $sorted = @($hits | Sort-Object { $_[0].Y }); $hit = if ($Row -eq 'toolbar') { $sorted[0] } else { $sorted[-1] } }
    if ($want.Count -eq 1 -and $hits.Count -eq 1) {   # a lone match: is it on the toolbar line (next to its other buttons) or on the tab row?
        $tb = @($ws | Where-Object { $_.Text -match '환자조회|환자정보|환자관리|수술관리' } | Sort-Object Y | Select-Object -First 1)
        $onToolbar = ($tb.Count -eq 1 -and [math]::Abs($hits[0][0].Y - $tb[0].Y) -le 8)
        if (($Row -eq 'tab' -and $onToolbar) -or ($Row -eq 'toolbar' -and $tb.Count -eq 1 -and -not $onToolbar)) { $hit = $null }
    }
    if (-not $hit) { throw (New-EmrError 'tab' "Tab '$Label' not found in the EMR tab row.") }
    $bx = ($hit | ForEach-Object { $_.X + $_.W / 2 } | Measure-Object -Average).Average; $by = $hit[0].Y + $hit[0].H / 2
    $cx = 0; $cy = 0
    $h = [TabClick]::Deepest([IntPtr]$main, [int]($r.L + $bx * $scale), [int]($r.T + $by * $scale), [ref]$cx, [ref]$cy)
    if (-not $NoClick) { [TabClick]::Click($h, $cx, $cy) }
    [pscustomobject]@{ Hwnd = [int]$h; Scale = $scale; X = [int]$bx; Y = [int]$by }
}

function Wait-EmrScreen($Cfg, [string]$ScreenName, [int]$Seconds = 8) {
    for ($i = 0; $i -lt $Seconds * 2; $i++) {
        try { $c = New-ScreenCfg $Cfg $ScreenName; $s = Get-EmrScreen $c; if ($s) { return $s } } catch {}
        Start-Sleep -Milliseconds 500
    }
    $null
}

# SessionReader.ps1 - reads the doctor's AM/PM session type (진료 / Assist / 신환 ...) from the "schedule" row (first row) of the
# daily per-department list, using the same background capture + Windows OCR as ScreenReader.ps1.
# Safety rule: only a half-day positively read as 진료 (or with no text at all in the cell) is treated as workable.
# Ink without a readable label, or text running to the cell edge, is 'unknown' and is blocked (never fail-open).

# Classify one label text. Returns work | assist | newpt | unknown
function Get-SessionClass([string]$Text) {
    $s = ($Text -replace '[\s\p{P}\p{S}]', '')
    if (-not $s) { return 'unknown' }
    if ($s -match '(?i)assist|asst|assi|ss[il1|]s|어시|보조') { return 'assist' }
    if ($s -match '[신산싣][환횐횡]|[환횐횡]$|(?i)newpt|new') { return 'newpt' }
    if ($s -match '휴|학회|연차|출장|교육|결근|(?i)closed|off') { return 'closed' }
    if ($s -match '진.?료|진로') { return 'work' }
    'unknown'
}

# Pure. Text of the schedule cell -> @{ AM; PM } classes.
function ConvertFrom-ScheduleCell([string]$Text, [bool]$HasInk, [bool]$Truncated, [bool]$TwoLines = $false) {
    $t = if ($Text) { $Text.Trim() } else { '' }
    if (-not $t) { $c = if ($HasInk) { 'unknown' } else { 'work' }; return [pscustomobject]@{ AM = $c; PM = $c; Placed = $false } }
    $ms = [regex]::Matches($t, '(?i)(?<![a-z])([AÅÄ]\s?M|P\s?M)(?![a-z])')
    if ($ms.Count -eq 0) { $c = Get-SessionClass $t; return [pscustomobject]@{ AM = $c; PM = $c; Placed = $false } }
    $res = @{ AM = $null; PM = $null }
    for ($i = 0; $i -lt $ms.Count; $i++) {
        $key = if (($ms[$i].Groups[1].Value -replace '\s', '').ToUpper() -like '*M' -and ($ms[$i].Groups[1].Value -replace '\s', '').ToUpper() -notlike 'P*') { 'AM' } else { 'PM' }
        $from = $ms[$i].Index + $ms[$i].Length; $to = if ($i + 1 -lt $ms.Count) { $ms[$i + 1].Index } else { $t.Length }
        $c = Get-SessionClass $t.Substring($from, $to - $from)
        if ($res[$key] -and $res[$key] -ne $c) { $c = 'unknown' }
        $res[$key] = $c
    }
    foreach ($k in 'AM', 'PM') { if (-not $res[$k]) { $res[$k] = if ($Truncated -or $TwoLines) { 'unknown' } else { 'work' } } }
    [pscustomobject]@{ AM = $res['AM']; PM = $res['PM']; Placed = $true }
}

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public class GridScroll {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  // Scroll every large child window (the grid and its container) to the top: WM_VSCROLL / SB_TOP and WM_HSCROLL / SB_LEFT. No cursor, no focus.
  public static int Page(IntPtr parent) { int n = 0; EnumChildWindows(parent, (h, l) => { RECT r; GetWindowRect(h, out r);
      if (r.R - r.L >= 1000 && r.B - r.T >= 300) { PostMessage(h, 0x115, (IntPtr)3, IntPtr.Zero); n++; } return true; }, IntPtr.Zero); return n; }   // SB_PAGEDOWN
  public static int ToTop(IntPtr parent) { int n = 0; EnumChildWindows(parent, (h, l) => { RECT r; GetWindowRect(h, out r);
      if (r.R - r.L >= 1000 && r.B - r.T >= 300) { PostMessage(h, 0x115, (IntPtr)6, IntPtr.Zero); PostMessage(h, 0x114, (IntPtr)6, IntPtr.Zero); n++; } return true; }, IntPtr.Zero); return n; }
}
'@

# Reads the doctor's session classes from a captured daily-department screen (grid already scrolled to the top and filtered to the doctor).
function Read-ScheduleRow([System.Drawing.Bitmap]$Bmp, [string]$Doctor) {
    $band = [int][math]::Min($Bmp.Height, [math]::Max(130, $Bmp.Height * 0.18)); $hdr = $null
    foreach ($sc in 2, 3, 1) {
        $crop = Get-CropScaled $Bmp 0 0 $Bmp.Width $band $sc
        try { $ws = @(Invoke-OcrBitmap $crop | ForEach-Object { [pscustomobject]@{ Text = $_.Text; X = $_.X / $sc; Y = $_.Y / $sc; W = $_.W / $sc; H = $_.H / $sc } }) } finally { $crop.Dispose() }
        $hit = @($ws | Where-Object { $_.Y -gt 55 -and ($_.Text -eq $Doctor -or ($Doctor.Length -ge 3 -and $_.Text -like ('*' + $Doctor.Substring(1) + '*'))) } | Sort-Object X -Descending | Select-Object -First 1)
        if ($hit.Count -eq 1) { $hdr = $hit[0]; break }
    }
    if (-not $hdr) { throw (New-EmrScreenError "doctor column '$Doctor' not found on the department screen") }
    # sizes below were measured at a header text height of ~11.6 px; scale them with the actual text height (other screen scaling / fonts)
    $f = [math]::Min(2.5, [math]::Max(0.7, $hdr.H / 11.6))
    $y0 = [int]($hdr.Y + $hdr.H + 3 * $f); $rowH = [int](22 * $f)
    # the first row must be the '스케줄' row
    $lab = Get-CropScaled $Bmp ([int](36 * $f)) $y0 ([int](60 * $f)) ([int](40 * $f)) 5   # 40: covers a two-line row (AM+PM registered: label is vertically centred lower)
    try { $lt = (Invoke-OcrBitmap $lab | ForEach-Object { $_.Text }) -join '' } finally { $lab.Dispose() }
    if ($lt -notmatch '스|케|줄') { throw (New-EmrScreenError 'schedule row not found (scroll position?)') }
    # column half-width: half the distance to the neighbouring doctor names in the header row (fallback: measured 58 px)
    $cx = $hdr.X + $hdr.W / 2
    $nb = @($ws | Where-Object { [math]::Abs($_.Y - $hdr.Y) -lt 6 -and [math]::Abs(($_.X + $_.W / 2) - $cx) -gt $hdr.W } | ForEach-Object { [math]::Abs(($_.X + $_.W / 2) - $cx) } | Sort-Object | Select-Object -First 1)
    $half = if ($nb.Count -eq 1 -and $nb[0] -lt 300 * $f) { $nb[0] / 2 - 2 } else { 58 * $f }
    $x0 = [int][math]::Max(0, $cx - $half); $x1 = [int][math]::Min($Bmp.Width - 1, $cx + $half - 2)
    # the row grows to two lines when both AM and PM are registered: find the grey separator line under the row
    $rowH = [int](22 * $f)
    for ($yy = $y0 + [int](12 * $f); $yy -lt [math]::Min($Bmp.Height - 1, $y0 + [int](60 * $f)); $yy++) {
        $g = 0; for ($xx = $x0; $xx -le $x1; $xx += 2) { $q = $Bmp.GetPixel($xx, $yy); if ($q.R -ge 90 -and $q.R -le 200 -and [math]::Abs($q.R - $q.G) -lt 14 -and [math]::Abs($q.G - $q.B) -lt 14) { $g++ } }
        if ($g -gt (($x1 - $x0) / 2) * 0.7) { $rowH = $yy - $y0; break }
    }
    # ink = blue text pixels; truncated = ink touching the right edge of the visible column
    $ink = 0; $edge = 0
    for ($yy = $y0; $yy -lt [math]::Min($Bmp.Height, $y0 + $rowH); $yy++) {
        for ($xx = $x0; $xx -le $x1; $xx++) { $p = $Bmp.GetPixel($xx, $yy); if (($p.B -gt 150 -and $p.R -lt 110 -and $p.G -lt 110) -or ($p.R -lt 110 -and $p.G -lt 110 -and $p.B -lt 110)) { $ink++; if ($xx -ge $x1 - [int](6 * $f)) { $edge++ } } }
    }
    # Small text: OCR is noisy, so read several scales/offsets and vote. Passes that located an AM/PM token place each half;
    # passes without a token can only describe "the whole cell". Two agreeing placed passes are required, otherwise 'unknown'.
    $placed = @(); $unplaced = @()
    foreach ($sc in 3, 4, 8) {
        foreach ($dy in -2, 0) {
            $crop = Get-CropScaled $Bmp $x0 ($y0 + $dy) ($x1 - $x0) ($rowH + 2) $sc
            try { $txt = (Invoke-OcrBitmap $crop | ForEach-Object { $_.Text }) -join ' ' } finally { $crop.Dispose() }
            $r = ConvertFrom-ScheduleCell $txt ($ink -gt 6 * $f * $f) ($edge -gt 0) ($rowH -gt 28 * $f)
            if ($r.Placed) { $placed += , $r } else { $unplaced += , $r }
        }
    }
    # Vote (fail-safe): ANY pass that reads assist/newpt/closed blocks the half; 'work' needs 2+ passes and more work than unknown readings.
    function Get-Vote($Items, [string]$Key) {
        $v = @($Items | ForEach-Object { $_.$Key })
        $bad = @($v | Where-Object { $_ -eq 'assist' -or $_ -eq 'newpt' -or $_ -eq 'closed' } | Group-Object | Sort-Object Count -Descending)
        if ($bad.Count -ge 1) { return $bad[0].Name }
        $work = @($v | Where-Object { $_ -eq 'work' }).Count; $unk = @($v | Where-Object { $_ -eq 'unknown' }).Count
        if ($work -ge 2 -and $work -gt $unk) { 'work' } else { 'unknown' }
    }
    if ($placed.Count -ge 2) { $am = Get-Vote $placed 'AM'; $pm = Get-Vote $placed 'PM' }
    else { $all = @($placed) + @($unplaced); $am = Get-Vote $all 'AM'; $pm = Get-Vote $all 'PM'; if ($am -eq 'work' -or $pm -eq 'work') { if ($ink -gt 6 * $f * $f) { $am = 'unknown'; $pm = 'unknown' } } }
    [pscustomobject]@{ AM = $am; PM = $pm; Ink = $ink }
}

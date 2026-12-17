# ScreenReader.ps1 - reads the start/end time columns of the EMR "daily per-doctor" list from a background window capture
# (PrintWindow: no focus, no cursor) + Windows built-in OCR (offline, free). Nothing is written to disk; images stay in memory.
# Safety: two OCR passes at different scales must agree, every pair must be start<end, otherwise throw (never "looks free").
Add-Type -AssemblyName System.Drawing, System.Runtime.WindowsRuntime
Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class PwCap {
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
}
'@
[void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
[void][Windows.Globalization.Language, Windows.Foundation, ContentType = WindowsRuntime]
[void][Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
[void][Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]
$script:AsTaskOp = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Wait-WinRt($Op, [Type]$T) { $tk = $script:AsTaskOp.MakeGenericMethod($T).Invoke($null, @($Op)); $tk.Wait(); $tk.Result }

function New-EmrScreenError([string]$Message) { $e = New-Object System.Exception("[ocr] $Message"); $e.Data['Stage'] = 'ocr'; $e }

function Get-WindowBitmap([int]$Hwnd) {
    $r = New-Object PwCap+RECT
    if (-not [PwCap]::GetWindowRect([IntPtr]$Hwnd, [ref]$r)) { throw (New-EmrScreenError 'window rect unavailable') }
    $w = $r.R - $r.L; $h = $r.B - $r.T
    if ($w -lt 200 -or $h -lt 200) { throw (New-EmrScreenError 'window is too small (minimized?)') }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.Clear([System.Drawing.Color]::FromArgb(255, 255, 255, 254))   # sentinel background: lets callers measure the drawn area
    $hdc = $g.GetHdc()
    $ok = [PwCap]::PrintWindow([IntPtr]$Hwnd, $hdc, 2); $g.ReleaseHdc($hdc); $g.Dispose()
    if (-not $ok) { $bmp.Dispose(); throw (New-EmrScreenError 'window capture failed') }
    , $bmp
}

# Windows OCR refuses images larger than OcrEngine.MaxImageDimension (10000 px) on either side (wide/tall windows at 3-6x).
# Pure: the factor (<= 1) to shrink a $W x $H image by so it fits.
function Get-OcrFitFactor([int]$W, [int]$H, [int]$Max) { $m = [math]::Max($W, $H); if ($Max -le 0 -or $m -le $Max) { 1.0 } else { [double]($Max - 1) / $m } }

function Invoke-OcrBitmap([System.Drawing.Bitmap]$Bmp) {   # returns OCR words: @{Text;X;Y;W;H} in $Bmp coordinates
    $fit = Get-OcrFitFactor $Bmp.Width $Bmp.Height ([int][Windows.Media.Ocr.OcrEngine]::MaxImageDimension)
    if ($fit -lt 1.0) {
        $small = Get-CropScaledF $Bmp $fit
        try { return @(Invoke-OcrBitmap $small | ForEach-Object { [pscustomobject]@{ Text = $_.Text; X = $_.X / $fit; Y = $_.Y / $fit; W = $_.W / $fit; H = $_.H / $fit } }) } finally { $small.Dispose() }
    }
    $ms = New-Object System.IO.MemoryStream; $Bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $ras = New-Object Windows.Storage.Streams.InMemoryRandomAccessStream
    $dw = New-Object Windows.Storage.Streams.DataWriter($ras); $dw.WriteBytes($ms.ToArray())
    [void](Wait-WinRt $dw.StoreAsync() ([uint32])); [void]$dw.DetachStream(); $ras.Seek(0)
    $dec = Wait-WinRt ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($ras)) ([Windows.Graphics.Imaging.BitmapDecoder])
    $sb = Wait-WinRt ($dec.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
    $eng = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage([Windows.Globalization.Language]::new('ko'))
    if (-not $eng) { throw (New-EmrScreenError '이 PC에 한국어 OCR이 설치되어 있지 않습니다. (Windows 설정 > 시간 및 언어 > 언어 및 지역)') }
    $res = Wait-WinRt ($eng.RecognizeAsync($sb)) ([Windows.Media.Ocr.OcrResult])
    foreach ($ln in $res.Lines) { foreach ($wd in $ln.Words) { $b = $wd.BoundingRect; [pscustomobject]@{ Text = $wd.Text; X = [double]$b.X; Y = [double]$b.Y; W = [double]$b.Width; H = [double]$b.Height } } }
    $ras.Dispose(); $ms.Dispose()
}

function Get-CropScaled([System.Drawing.Bitmap]$Src, [int]$X, [int]$Y, [int]$W, [int]$H, [int]$Scale) {
    $rect = New-Object System.Drawing.Rectangle $X, $Y, $W, $H
    $dst = New-Object System.Drawing.Bitmap ($W * $Scale), ($H * $Scale)
    $g = [System.Drawing.Graphics]::FromImage($dst); $g.InterpolationMode = 'HighQualityBicubic'
    $g.DrawImage($Src, (New-Object System.Drawing.Rectangle 0, 0, $dst.Width, $dst.Height), $rect, [System.Drawing.GraphicsUnit]::Pixel); $g.Dispose()
    , $dst
}

Add-Type -ErrorAction SilentlyContinue -ReferencedAssemblies System.Drawing @'
using System; using System.Drawing;
public static class GridImg {
  static bool Ink(Color c) { return (0.299 * c.R + 0.587 * c.G + 0.114 * c.B) < 235; }
  // A vertical grid line: the first x (walking from xFrom to xTo) where at least frac of the pixels in [y0,y1) are not white.
  public static int LineX(Bitmap b, int y0, int y1, int xFrom, int xTo, double frac) {
    y0 = Math.Max(0, y0); y1 = Math.Min(b.Height, y1); if (y1 - y0 < 4) return -1;
    int step = xTo >= xFrom ? 1 : -1;
    for (int x = xFrom; step > 0 ? x <= xTo : x >= xTo; x += step) {
      if (x < 0 || x >= b.Width) continue;
      int n = 0; for (int y = y0; y < y1; y++) if (Ink(b.GetPixel(x, y))) n++;
      if (n >= (y1 - y0) * frac) return x;
    }
    return -1;
  }
  // Cell crop for OCR: copy, whiten vertical grid lines (text never fills a column of pixels), white margin, enlarge.
  // Number of dark (text-like) pixels in the rectangle: whether a cell holds anything at all, even letters the OCR cannot read.
  public static int DarkCount(Bitmap b, int x0, int y0, int x1, int y1) {
    x0 = Math.Max(0, x0); y0 = Math.Max(0, y0); x1 = Math.Min(b.Width, x1); y1 = Math.Min(b.Height, y1); int n = 0;
    for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) { Color c = b.GetPixel(x, y); if ((0.299 * c.R + 0.587 * c.G + 0.114 * c.B) < 150) n++; }
    return n;
  }
  public static Bitmap CropPadClean(Bitmap src, int x, int y, int w, int h, int pad, int scale) {
    Bitmap c = new Bitmap(w, h);
    for (int yy = 0; yy < h; yy++) for (int xx = 0; xx < w; xx++) c.SetPixel(xx, yy, src.GetPixel(x + xx, y + yy));
    for (int xx = 0; xx < w; xx++) { int n = 0; for (int yy = 0; yy < h; yy++) if (Ink(c.GetPixel(xx, yy))) n++; if (n >= h * 0.8) for (int yy = 0; yy < h; yy++) c.SetPixel(xx, yy, Color.White); }
    Bitmap d = new Bitmap((w + 2 * pad) * scale, (h + 2 * pad) * scale);
    using (Graphics g = Graphics.FromImage(d)) {
      g.Clear(Color.White); g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
      g.DrawImage(c, new Rectangle(pad * scale, pad * scale, w * scale, h * scale), new Rectangle(0, 0, w, h), GraphicsUnit.Pixel);
    }
    c.Dispose(); return d;
  }
}
'@

# Text cells are left-aligned from the grid line, which lies LEFT of the midpoint between two titles: a crop starting at the
# midpoint cut the first letter (live 2026-12-08: 인상채득 -> |상채득, Upper -> | i pper, 1개월 -> Ⅲ월). Move each text column's
# edges to the grid lines next to its title. The phone/guardian columns stay out (an edge never moves into them).
function Set-GridColumnEdges($G, [System.Drawing.Bitmap]$Bmp, [int]$Y0, [int]$Y1, [double]$TimeX0) {
    if (-not $G.Titles) { return $G }
    foreach ($k in 'Name', 'PtNo', 'Dept', 'Plan', 'Memo') {
        $r = $G[$k]; $t = $G.Titles[$k]; if (-not $r -or -not $t) { continue }
        $lx = [GridImg]::LineX($Bmp, $Y0, $Y1, [int]$t[0] - 2, [int][math]::Max(0, $t[0] - 90), 0.8)
        $rx = [GridImg]::LineX($Bmp, $Y0, $Y1, [int]$t[1] + 2, [int][math]::Min($Bmp.Width - 1, $t[1] + 400), 0.8)
        $n0 = if ($lx -ge 0) { $lx + 1 } else { $r[0] }; $n1 = if ($rx -ge 0) { $rx } else { $r[1] }
        if ($G.Phone -and ($k -in 'Plan', 'Memo') -and $n0 -lt $G.Phone[1]) { $n0 = $r[0] }
        if ($k -in 'Name', 'PtNo') { $n1 = [math]::Min($n1, [int]$TimeX0) }
        if ($n1 - $n0 -ge 8) { $G[$k] = @([int]$n0, [int]$n1) }
    }
    $G
}

function Get-CropScaledF([System.Drawing.Bitmap]$Src, [double]$F) {   # whole image resized by a real factor
    $dst = New-Object System.Drawing.Bitmap ([int][math]::Max(1, [math]::Floor($Src.Width * $F))), ([int][math]::Max(1, [math]::Floor($Src.Height * $F)))
    $g = [System.Drawing.Graphics]::FromImage($dst); $g.InterpolationMode = 'HighQualityBicubic'
    $g.DrawImage($Src, 0, 0, $dst.Width, $dst.Height); $g.Dispose()
    , $dst
}

# Pure: OCR words -> rows of "HH:mm" tokens. Words are grouped into lines by vertical position (tolerance = half word height).
function ConvertFrom-OcrTimeWords($Words) {
    $rows = @(); $cur = $null
    foreach ($w in ($Words | Sort-Object Y, X)) {
        if ($cur -and [math]::Abs($w.Y - $cur.Y) -le [math]::Max(8, $w.H * 0.6)) { $cur.Text += ' ' + $w.Text } else { if ($cur) { $rows += $cur }; $cur = [pscustomobject]@{ Y = $w.Y; H = $w.H; Text = $w.Text } }
    }
    if ($cur) { $rows += $cur }
    foreach ($r in $rows) {
        $m = [regex]::Matches(($r.Text -replace '[;.•·∙]', ':'), '(?<![\d:])(\d{1,2})\s*:\s*(\d{2})(?!\d)')
        if ($m.Count -ge 2) { [pscustomobject]@{ Y = $r.Y; H = $r.H; Start = ('{0:00}:{1}' -f [int]$m[0].Groups[1].Value, $m[0].Groups[2].Value); End = ('{0:00}:{1}' -f [int]$m[1].Groups[1].Value, $m[1].Groups[2].Value) } }
    }
}

# Reads all (start,end) time pairs listed in the grid. Throws if the screen cannot be understood.
# Pure: is one OCR pass of the time columns believable? Non-empty, end after start, ascending starts, 5-minute grid, sane hours/length.
function Test-OcrPassPlausible($Pairs) {
    $pp = @($Pairs); if ($pp.Count -eq 0) { return $false }
    $prev = [timespan]::Zero
    foreach ($p in $pp) {
        $s = [timespan]$p.Start; $e = [timespan]$p.End
        if ($e -le $s -or $s -lt $prev -or ($s.Minutes % 5) -ne 0 -or ($e.Minutes % 5) -ne 0) { return $false }
        if ($s.TotalHours -lt 6 -or $e.TotalHours -gt 22 -or ($e - $s).TotalHours -gt 16) { return $false }
        $prev = $s
    }
    $true
}

function Read-DailyTimes([System.Drawing.Bitmap]$Bmp, [bool]$AllowPartialBottom = $false) {
    # locate the two header cells ('시작' / '종료') in the top band; small fonts are misread at 1x, so retry at larger scales
    $hs = @(); $he = @(); $header = @(); $band = [int][math]::Min($Bmp.Height, [math]::Max(130, $Bmp.Height * 0.18))
    foreach ($sc in 1, 2, 3) {
        $crop = Get-CropScaled $Bmp 0 0 $Bmp.Width $band $sc
        try { $ws = @(Invoke-OcrBitmap $crop | ForEach-Object { [pscustomobject]@{ Text = $_.Text; X = $_.X / $sc; Y = $_.Y / $sc; W = $_.W / $sc; H = $_.H / $sc } }) } finally { $crop.Dispose() }
        $hs = @($ws | Where-Object { $_.Text -match '^시작' -and $_.Y -gt 40 } | Sort-Object Y | Select-Object -First 1)
        $he = @($ws | Where-Object { $_.Text -match '^종료' -and $_.Y -gt 40 } | Sort-Object Y | Select-Object -First 1)
        if ($hs.Count -eq 1 -and $he.Count -eq 1 -and [math]::Abs($hs[0].Y - $he[0].Y) -lt 10) { $header = @($ws | Where-Object { [math]::Abs($_.Y - $hs[0].Y) -lt 10 } | Sort-Object X); break }
        $hs = @(); $he = @()
    }
    if ($hs.Count -ne 1 -or $he.Count -ne 1) { throw (New-EmrScreenError 'time column header not found') }
    $x0 = [int][math]::Max(0, [math]::Min($hs[0].X, $he[0].X) - 12); $x1 = [int][math]::Min($Bmp.Width, [math]::Max($hs[0].X + $hs[0].W, $he[0].X + $he[0].W) + 12)
    # column titles (환자명, 전화번호 ...) are misread at small scales: read the title line again (taller strip, left part only, 3x and 2x)
    # and keep whichever reading finds the most columns
    $hx1 = $x1; $best = $header; $bestN = -1
    $ty = [int][math]::Max(0, $hs[0].Y - $hs[0].H); $th = [int][math]::Min($Bmp.Height - $ty, ($hs[0].Y + $hs[0].H + 2) - $ty); $tw = [int][math]::Min($Bmp.Width, 2400)
    foreach ($cand in @(@{ S = 0 }, @{ S = 3 }, @{ S = 2 })) {
        if ($cand.S -eq 0) { $ws2 = $header } else {
            $crop = Get-CropScaled $Bmp 0 $ty $tw $th $cand.S; $q = $cand.S
            try { $ws2 = @(Invoke-OcrBitmap $crop | Where-Object { "$($_.Text)".Trim() } | ForEach-Object { [pscustomobject]@{ Text = $_.Text; X = $_.X / $q; Y = $ty + $_.Y / $q; W = $_.W / $q; H = $_.H / $q } }) } catch { $ws2 = @() } finally { $crop.Dispose() }
        }
        try { $gg = Get-GridColumnRanges $ws2 $x0 $hx1 $Bmp.Width; $nn = @('Name', 'PtNo', 'Dept', 'Plan', 'Memo', 'Phone' | Where-Object { $gg[$_] }).Count } catch { $nn = -1 }
        if ($nn -gt $bestN) { $bestN = $nn; $best = @($ws2 | Sort-Object X) }
        if ($bestN -ge 6) { break }
    }
    $header = $best
    $y0 = [int]($hs[0].Y + $hs[0].H + 2); $h = $Bmp.Height - $y0   # just under the first header line: the first data row must stay inside the crop
    $flat = ConvertTo-FlatGridBitmap $Bmp $x0 $x1   # the selected row (coloured background) becomes black on white: OCR and the line count see it like any row
    $passes = @(); $scs = @()
    $keys = @()
    # Passes that are not believable (empty, end before start such as 09:30-00:00, off-grid ...) never count: their key is unique.
    # Accept when two believable passes at different scales agree exactly; a 4th scale is tried before giving up.
    $findPair = { for ($i = 0; $i -lt $keys.Count; $i++) { for ($j = $i + 1; $j -lt $keys.Count; $j++) { if ($keys[$i] -eq $keys[$j]) { return $i } } }; -1 }
    $win = -1
    # crop only down to the last dark text line (a short list leaves a tall white area that large-scale OCR reads as nothing)
    $hText = $h
    for ($yy = $Bmp.Height - 1; $yy -gt $y0; $yy--) { $dk = $false; for ($xx = $x0; $xx -lt $x1; $xx++) { $q = $flat.GetPixel($xx, $yy); if (Test-InkPixel $q) { $dk = $true; break } }; if ($dk) { $hText = [int][math]::Min($h, $yy - $y0 + 3 * $hs[0].H); break } }
    foreach ($sc in 4, 3, 6, 5, 2) {
        $crop = Get-CropScaled $flat $x0 $y0 ($x1 - $x0) $hText $sc
        try { $pp = @(ConvertFrom-OcrTimeWords (Invoke-OcrBitmap $crop)) } catch { $pp = @() } finally { $crop.Dispose() }
        $k = (($pp | ForEach-Object { "$($_.Start)-$($_.End)" }) -join ',')
        $passes += , $pp; $scs += $sc; $keys += $(if (Test-OcrPassPlausible $pp) { $k } else { "!$sc|$k" })
        $win = & $findPair; if ($win -ge 0) { break }
    }
    # no exact pair: accept a believable pass that contains every row any other believable pass read (the others only missed rows)
    $good = @(for ($i = 0; $i -lt $keys.Count; $i++) { if (-not $keys[$i].StartsWith('!')) { $i } })
    if ($win -lt 0 -and $good.Count -ge 2) {
        foreach ($i in $good) { $si = @($keys[$i] -split ','); $ok = $true; foreach ($j in $good) { foreach ($r in @($keys[$j] -split ',')) { if ($si -notcontains $r) { $ok = $false } } }; if ($ok) { $win = $i; break } }
    }
    if ($win -lt 0) { if ($global:SlotDebug) { $keys | ForEach-Object { Write-Host (' key: ' + $_) } }; throw (New-EmrScreenError 'OCR passes disagree') }
    $scWin = $scs[$win]; $passes = @(, $passes[$win])
    # plausibility (OCR digit confusions such as 3/8 must not pass): ascending starts, 5-minute grid, sane hours, sane length
    $prev = [timespan]::Zero
    foreach ($p in $passes[0]) {
        $s = [timespan]$p.Start; $e = [timespan]$p.End
        if ($e -le $s) { throw (New-EmrScreenError 'unreadable time pair') }
        if ($s -lt $prev) { throw (New-EmrScreenError 'start times are not ascending (misread or unexpected sort)') }
        if (($s.Minutes % 5) -ne 0 -or ($e.Minutes % 5) -ne 0) { throw (New-EmrScreenError 'time not on the 5-minute grid (misread)') }
        if ($s.TotalHours -lt 6 -or $e.TotalHours -gt 22 -or ($e - $s).TotalHours -gt 16) { throw (New-EmrScreenError 'implausible time range (misread)') }
        $prev = $s
    }
    # row count cross-check: every dark text line in the time columns must have produced a pair (a dropped row would show as free)
    $yb = [int]($hs[0].Y + 2 * $hs[0].H + 2)
    $bandList = @(Get-TextBands $flat $x0 $x1 $yb)
    $pairYs = @($passes[0] | ForEach-Object { $y0 + ($_.Y + $_.H / 2) / $scWin })
    $cnt = Test-RowCountMatch $bandList $pairYs $Bmp.Height ([math]::Max(12, 2 * $hs[0].H)) $AllowPartialBottom
    $pairs = @($passes[0]).Count
    $flat.Dispose()
    if (-not $cnt.Ok) { throw (New-EmrScreenError "row count mismatch (text lines $($bandList.Count), times read $pairs)") }
    # Rows.Y = centre of the row text in bitmap coordinates (used to attach the other columns of the same row)
    [pscustomobject]@{ Rows = @($passes[0] | ForEach-Object { [pscustomobject]@{ Start = [timespan]$_.Start; End = [timespan]$_.End; Y = $y0 + ($_.Y + $_.H / 2) / $scWin } }); Header = $header; TimeX0 = $x0; TimeX1 = $x1; Y0 = $y0; HeaderH = $hs[0].H; LastBandBottom = $(if ($bandList.Count) { [double]$bandList[$bandList.Count - 1].Bottom } else { 0.0 }); BmpHeight = $Bmp.Height; RowH = [math]::Max(12, 2 * $hs[0].H) }
}

# --- Extra text columns of the doctor-screen grid (patient name / number / treatment plan / memo). Memory only. ---
# Pure: header words of the title line -> x-ranges @{ Name; PtNo; Plan; Memo; Phone } (each @(x0, x1) or $null).
# Plan/Memo are only read when the phone/guardian columns were found and lie to their right (phone numbers are never read).
function Get-GridColumnRanges($HeaderWords, [double]$TimeX0, [double]$TimeX1, [double]$BmpWidth = 100000) {
    $hs = New-Object System.Collections.ArrayList
    foreach ($w in @($HeaderWords | Where-Object { $_ } | Sort-Object X)) {
        $last = if ($hs.Count) { $hs[$hs.Count - 1] } else { $null }
        if ($last -and ($w.X - $last.R) -lt 8) { $last.Text += $w.Text; $last.R = [math]::Max($last.R, $w.X + $w.W) }
        else { [void]$hs.Add([pscustomobject]@{ Text = [string]$w.Text; X = [double]$w.X; R = [double]($w.X + $w.W) }) }
    }
    $out = @{ Name = $null; PtNo = $null; Dept = $null; Plan = $null; Memo = $null; Phone = $null; Titles = @{} }
    $phone = @(); $phoneR = $null
    for ($i = 0; $i -lt $hs.Count; $i++) {
        $h = $hs[$i]; $tx = $h.Text -replace '\s', ''
        $x0 = if ($i -eq 0) { [int][math]::Max(0, $h.X - 40) } else { [int][math]::Round(($hs[$i - 1].R + $h.X) / 2) }
        # first/last column: stop near its title (unread titles further out must not leak in)
        $x1 = if ($i -eq $hs.Count - 1) { [int][math]::Min([math]::Round($BmpWidth), $h.R + 300) } else { [int][math]::Round(($h.R + $hs[$i + 1].X) / 2) }
        $h | Add-Member -NotePropertyName Range -NotePropertyValue @($x0, $x1) -Force
        # '^전': 전화번호 misread at small sizes (e.g. 전하련호)
        if ($tx -match '전화|보호자|연락처|휴대|^전') { $phone += , @($x0, $x1); if ($null -eq $phoneR -or $h.R -gt $phoneR) { $phoneR = $h.R } }
    }
    if ($phone.Count) { $out.Phone = @(($phone | ForEach-Object { $_[0] } | Measure-Object -Minimum).Minimum, ($phone | ForEach-Object { $_[1] } | Measure-Object -Maximum).Maximum) }
    foreach ($h in $hs) {
        $tx = $h.Text -replace '\s', ''; $r = $h.Range
        $pt = ($tx -match '^환자') -and $tx.Length -le 5   # 환자명 / 환자번호, also when the last syllables are misread (환자텸, 환자련호)
        if ((($tx -match '^환자명') -or ($pt -and $tx.Length -eq 3)) -and -not $out.Name) { $out.Name = @($r[0], [int][math]::Min($r[1], $TimeX0)); $out.Titles.Name = @($h.X, $h.R) }
        elseif ((($tx -match '^환자번호') -or ($pt -and $tx.Length -eq 4)) -and -not $out.PtNo) { $out.PtNo = @($r[0], [int][math]::Min($r[1], $TimeX0)); $out.Titles.PtNo = @($h.X, $h.R) }
        elseif (($tx -match '^[진친]?[료로][과괘파]') -and -not $out.Dept) { $out.Dept = $r; $out.Titles.Dept = @($h.X, $h.R) }
        elseif ($tx -match '^([치지]료계|참고)') {
            $k = if ($tx -match '^[치지]료계') { 'Plan' } else { 'Memo' }
            if ($out[$k] -or -not $out.Phone) { continue }
            if ($r[0] -lt $phoneR -or $r[0] -lt $TimeX1 -or ($r[0] -lt $out.Phone[1] -and $r[1] -gt $out.Phone[0])) { continue }
            $out[$k] = $r; $out.Titles[$k] = @($h.X, $h.R)
        }
    }
    $out
}

# Pure: only the Korean OCR engine is installed, and it misreads capitals of English plan words (U -> 'i'/'|', D -> 'O', l -> 'I').
# Fixes the misreadings seen on the live EMR (2026-12-08); anything else is left as read.
$script:PlanOcrFixes = @(
    @('(?<![A-Za-z])(?:[|Il1i!]\s*){1,2}pper\b', 'Upper'), @('(?<![A-Za-z])pper\b', 'Upper'),
    @('(?<![A-Za-z])[|Il1]\s*ower\b', 'Lower'),
    @('(?<![A-Za-z])(?:[|Il1i!]\s*)?mpress(?:\s*(?:ion|[A-Za-z|]{2,4}))?(?![A-Za-z])', 'Impression'),
    @('(?<![A-Za-z])[O0D]e\s*[Il1|]\s*ivery\b', 'Delivery'),
    @('(?i)\bCheck-?\s*(?:[Il1|]JP|u\s*p)(?![A-Za-z])', 'Check-up'),
    @('(?<![A-Za-z])[0O]enture\b', 'Denture'), @('(?i)\bSett\s?[il1]?\s?ng\b', 'Setting'), @('\bP[Il1]an\b', 'Plan'), @('(?i)\bSp[lI1]\s?int\b', 'Splint'), @('\bMo[Il1]ding\b', 'Molding'), @('(?<![A-Za-z])Wa\S{0,2}\s+(?=Denture)', 'Wax '), @('(?i)\brepai\s?r\b', 'repair'),
    @('\bF[Il1|](?=\s*(?:Upper|Lower)\b)', 'Fl'), @('임풀란트', '임플란트'), @('임시\s?치마', '임시치아')
)
function Repair-PlanOcrText([string]$Text) {
    $t = $Text; foreach ($f in $script:PlanOcrFixes) { $t = [regex]::Replace($t, $f[0], $f[1]) }
    ($t -replace '\s{2,}', ' ').Trim()
}

# Pure: OCR words (bitmap coordinates) -> per row @{ Name; PtNo; Plan; Memo }, same order as $Rows.
function ConvertFrom-OcrRowText($Words, $Rows, $Ranges, [double]$RowH, $Ink = $null) {
    $rows = @($Rows); $cells = @{}
    $cols = @('Name', 'PtNo', 'Dept', 'Plan', 'Memo')
    foreach ($w in @($Words | Sort-Object X)) {
        if (-not "$($w.Text)".Trim() -or "$($w.Text)" -match '^[|│¦]+$') { continue }   # a lone bar is a grid line, never text
        $cx = $w.X + $w.W / 2; $cy = $w.Y + $w.H / 2
        $col = $null; foreach ($c in $cols) { $r = $Ranges[$c]; if ($r -and $cx -ge $r[0] -and $cx -lt $r[1]) { $col = $c; break } }
        if (-not $col) { continue }
        $best = -1; $bd = [double]::MaxValue
        for ($i = 0; $i -lt $rows.Count; $i++) { $d = [math]::Abs($cy - $rows[$i].Y); if ($d -lt $bd) { $bd = $d; $best = $i } }
        if ($best -lt 0 -or $bd -gt $RowH / 2) { continue }
        $k = "$best|$col"; if ($cells.ContainsKey($k)) { $cells[$k] += ' ' + $w.Text } else { $cells[$k] = [string]$w.Text }
    }
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $o = [ordered]@{}
        foreach ($c in $cols) {
            $v = if ($cells.ContainsKey("$i|$c")) { $cells["$i|$c"].Trim() } else { '' }
            if ($c -notin 'PtNo', 'Dept') { $v = ($v -replace '0\d{1,2}[-.\s]?\d{3,4}[-.\s]?\d{4}', '').Trim() }   # phone-like text is never shown
            if ($c -in 'Plan', 'Memo') { $v = Repair-PlanOcrText $v }
            if (-not $Ranges[$c]) { $v = $(if ($c -eq 'Dept') { '' } else { '(판독 불가)' }) }
            elseif ($c -eq 'PtNo') { $dg = $v -replace '\D', ''; $v = if ($dg -match '^\d{6,10}$') { $dg } else { '(판독 불가)' } }
            elseif ($c -eq 'Name' -and -not $v) { $v = '(판독 불가)' }
            elseif ($c -eq 'Dept') {   # the Korean OCR reads "PR" but never the Latin "IM" cell (live 2026-12-17): PR if read as PR; any other mark in the cell (read text or bare ink) is IM; an empty cell stays unknown
                $dl = ($v -replace '[^A-Za-z]', '').ToUpper(); $mark = [bool]($v -or ($Ink -and $i -lt @($Ink).Count -and @($Ink)[$i]))
                $v = if ($dl -eq 'PR') { 'PR' } elseif ($mark -and $cells.ContainsKey("$i|Name")) { 'IM' } else { '' }
            }
            $o[$c] = $v
        }
        [pscustomobject]$o
    }
}

# Reads the extra columns from the bitmap Read-DailyTimes already read. Never throws: on any problem every field is '(판독 불가)'.
function Read-DailyRowText([System.Drawing.Bitmap]$Bmp, $Res) {
    $rows = @($Res.Rows); $un = '(판독 불가)'
    try {
        $g = Get-GridColumnRanges $Res.Header $Res.TimeX0 $Res.TimeX1 $Bmp.Width
        $ys = @($rows | ForEach-Object { $_.Y }); $ds = @(for ($i = 1; $i -lt $ys.Count; $i++) { $ys[$i] - $ys[$i - 1] }) | Sort-Object
        $rowH = if ($ds.Count) { $ds[[int][math]::Floor($ds.Count / 2)] } else { $Res.HeaderH * 1.6 }
        $yEnd = [int][math]::Min($Bmp.Height, $ys[-1] + $rowH)   # rows only: grid lines stop under the last row
        $g = Set-GridColumnEdges $g $Bmp ([int]$Res.Y0) $yEnd $Res.TimeX0
        $words = @(); $pad = 10
        foreach ($pair in @(@('Name', 'PtNo'), @('Dept'), @('Plan', 'Memo'))) {
            $rs = @(); foreach ($k in $pair) { if ($g[$k]) { $rs += , $g[$k] } }   # keep each @(x0,x1) pair intact (a pipeline would flatten them)
            if (-not $rs.Count) { continue }
            $cx0 = [int](($rs | ForEach-Object { $_[0] } | Measure-Object -Minimum).Minimum); $cx1 = [int][math]::Min($Bmp.Width, ($rs | ForEach-Object { $_[1] } | Measure-Object -Maximum).Maximum)
            if ($g.Phone -and $pair[0] -eq 'Dept' -and $cx0 -lt $g.Phone[1] -and $cx0 -ge $g.Phone[0]) { $cx0 = [int]$g.Phone[1]; $g.Dept = @($cx0, $cx1) }   # a grid line snapped a few px into the phone column: keep clear of it
            if ($cx1 - $cx0 -lt 8) { continue }
            if ($g.Phone -and $cx0 -lt $g.Phone[1] -and $cx1 -gt $g.Phone[0]) { continue }
            $hh = $yEnd - [int]$Res.Y0; if ($hh -lt 8) { continue }
            try {   # one column failing must not cost the others
                $crop = [GridImg]::CropPadClean($Bmp, $cx0, [int]$Res.Y0, ($cx1 - $cx0), $hh, $pad, 3)
                try { $words += @(Invoke-OcrBitmap $crop | ForEach-Object { [pscustomobject]@{ Text = $_.Text; X = $cx0 + $_.X / 3 - $pad; Y = $Res.Y0 + $_.Y / 3 - $pad; W = $_.W / 3; H = $_.H / 3 } }) } finally { $crop.Dispose() }
            } catch {}
        }
        $ink = $null   # per row: is there anything in the clinic cell (the OCR cannot read the Latin "IM")
        if ($g.Dept) {
            try { $hw = [int][math]::Max(3, [math]::Min($rowH / 2 - 3, 9)); $ink = @($rows | ForEach-Object { [GridImg]::DarkCount($Bmp, [int]$g.Dept[0], [int]($_.Y - $hw), [int]$g.Dept[1], [int]($_.Y + $hw)) -ge 6 }) } catch { $ink = $null }
        }
        $out = @(ConvertFrom-OcrRowText $words $rows $g $rowH $ink)
    } catch {
        $out = @($rows | ForEach-Object { [pscustomobject]@{ Name = $un; PtNo = $un; Dept = ''; Plan = $un; Memo = $un } })
    }
    [pscustomobject]@{ Rows = $out; Unread = @($out | Where-Object { $_.Name -eq $un -or $_.PtNo -eq $un }).Count }
}

# Counts only (for the log): appointment rows and rows whose name or number could not be read.
function Get-TextReadStats($Blocks) {
    $a = @($Blocks | Where-Object { $_.Kind -eq 'appt' })
    @{ Rows = $a.Count; Unread = @($a | Where-Object { $_.Name -eq '(판독 불가)' -or $_.PtNo -eq '(판독 불가)' }).Count }
}
# ---- Pure helpers for reading the grid (WP2a). Tested with synthetic bitmaps in tests\GridRead.Tests.ps1. ----

# Dark text: the old rule (all channels < 100) plus dark saturated colours (red / blue text): brightness < 150 and max-min > 80.
function Test-InkPixel($Color) {
    $r = [int]$Color.R; $g = [int]$Color.G; $b = [int]$Color.B
    if ($r -lt 100 -and $g -lt 100 -and $b -lt 100) { return $true }
    $mx = [math]::Max($r, [math]::Max($g, $b)); $mn = [math]::Min($r, [math]::Min($g, $b))
    (($r + $g + $b) / 3 -lt 150) -and (($mx - $mn) -gt 80)
}

# Text lines of the columns X0..X1 below YStart: @{ Top; Bottom } for every run of at least 3 pixel rows that contain ink.
function Get-TextBands([System.Drawing.Bitmap]$Bmp, [int]$X0, [int]$X1, [int]$YStart) {
    $out = @(); $run = 0; $top = 0
    for ($yy = [math]::Max(0, $YStart); $yy -lt $Bmp.Height; $yy++) {
        $dark = $false
        for ($xx = $X0; $xx -lt [math]::Min($X1, $Bmp.Width); $xx++) { if (Test-InkPixel $Bmp.GetPixel($xx, $yy)) { $dark = $true; break } }
        if ($dark) { if ($run -eq 0) { $top = $yy }; $run++ }
        else { if ($run -ge 3) { $out += @{ Top = $top; Bottom = $yy - 1 } }; $run = 0 }
    }
    if ($run -ge 3) { $out += @{ Top = $top; Bottom = $Bmp.Height - 1 } }
    $out
}

# A copy where a selected row (half or more of the width in one saturated colour) is white with black text, so OCR and the band count read it like any row.
function ConvertTo-FlatGridBitmap([System.Drawing.Bitmap]$Bmp, [int]$X0, [int]$X1) {
    $copy = New-Object System.Drawing.Bitmap $Bmp
    $x1 = [math]::Min($X1, $Bmp.Width); $w = $x1 - $X0; if ($w -le 0) { return $copy }
    for ($yy = 0; $yy -lt $Bmp.Height; $yy++) {
        $s3 = $false; foreach ($sx in ($X0 + 3), [int](($X0 + $x1) / 2), ($x1 - 4)) { $q3 = $Bmp.GetPixel([math]::Max(0, [math]::Min($Bmp.Width - 1, $sx)), $yy); if (([math]::Max($q3.R, [math]::Max($q3.G, $q3.B)) - [math]::Min($q3.R, [math]::Min($q3.G, $q3.B))) -ge 60) { $s3 = $true } }
        if (-not $s3) { continue }
        $cnt = @{}; $best = $null; $bestN = 0
        for ($xx = $X0; $xx -lt $x1; $xx += 2) {
            $c = $Bmp.GetPixel($xx, $yy); if (([math]::Max($c.R, [math]::Max($c.G, $c.B)) - [math]::Min($c.R, [math]::Min($c.G, $c.B))) -lt 60) { continue }
            $k = '{0}.{1}.{2}' -f ($c.R -shr 4), ($c.G -shr 4), ($c.B -shr 4); $cnt[$k] = 1 + [int]$cnt[$k]
            if ($cnt[$k] -gt $bestN) { $bestN = $cnt[$k]; $best = $c }
        }
        if ($bestN * 2 -lt $w * 0.5) { continue }
        for ($xx = $X0; $xx -lt $x1; $xx++) {
            $c = $Bmp.GetPixel($xx, $yy)
            $near = ([math]::Abs($c.R - $best.R) -lt 48 -and [math]::Abs($c.G - $best.G) -lt 48 -and [math]::Abs($c.B - $best.B) -lt 48)
            $copy.SetPixel($xx, $yy, $(if ($near) { [System.Drawing.Color]::White } else { [System.Drawing.Color]::Black }))
        }
    }
    , $copy
}

# Does every text band have a time pair? Pairs sit at PairCenterYs. A band without a pair is only allowed when it is the last band, touches the
# bottom of the picture (within RowH) and the caller allows a cut-off last row; a missing middle band always fails.
function Test-RowCountMatch($Bands, $PairCenterYs, [int]$BmpHeight, [double]$RowH, [bool]$AllowPartialBottom) {
    $missing = @(); $ys = @($PairCenterYs)
    foreach ($bd in @($Bands)) { if (-not @($ys | Where-Object { $_ -ge $bd.Top - 3 -and $_ -le $bd.Bottom + 3 }).Count) { $missing += , $bd } }
    if ($missing.Count -eq 0) { return @{ Ok = $true; Missing = @() } }
    $all = @($Bands); $last = $all[$all.Count - 1]
    if ($AllowPartialBottom -and $missing.Count -eq 1 -and $missing[0].Top -eq $last.Top -and ($BmpHeight - $last.Bottom) -le $RowH) { return @{ Ok = $true; Missing = $missing } }
    @{ Ok = $false; Missing = $missing }
}

# Same page after a page-down? 'moved' = the rows changed; 'end' = the same and the list stops short of the grid bottom; 'stuck' = the same but the last line touches the bottom (the scroll did not take).
function Get-ScrollVerdict([string]$PrevKey, [string]$CurKey, [double]$LastBandBottom, [double]$GridBottom, [double]$RowH) {
    if ($PrevKey -ne $CurKey) { return 'moved' }
    if ($GridBottom - $LastBandBottom -le $RowH) { return 'stuck' }
    'end'
}

# First three rows (time, number, name) as one string: tells whether the grid still shows the previous day.
function Get-GridSignature($Rows) { (@($Rows) | Select-Object -First 3 | ForEach-Object { '{0}|{1}|{2}' -f $_.Start, $_.PtNo, $_.Name }) -join ';' }
function Test-GridChanged([string]$Prev, [string]$Cur) { $Prev -ne $Cur }

# Header word of one doctor: an exact match first. A partial match (the name plus OCR noise) counts only when it is the single candidate
# and has a different length (a same-length partial match is another doctor's name). $null otherwise.
function Select-DoctorHeaderWord($Words, [string]$Doctor) {
    $ws = @($Words | Where-Object { $_.Y -gt 55 })
    $exact = @($ws | Where-Object { $_.Text -eq $Doctor } | Sort-Object X -Descending | Select-Object -First 1)
    if ($exact.Count -eq 1) { return $exact[0] }
    if ($Doctor.Length -lt 3) { return $null }
    $part = @($ws | Where-Object { $_.Text -like ('*' + $Doctor.Substring(1) + '*') })
    if ($part.Count -eq 1 -and $part[0].Text.Length -ne $Doctor.Length) { return $part[0] }
    $null
}

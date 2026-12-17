# TimetableView.ps1 - weekly timetable result view (Mon-Fri x work hours).
# Pure part: geometry and the item list (no controls). Patient text stays in memory only.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Get-TtMonday([datetime]$d) { $d.Date.AddDays(-(([int]$d.DayOfWeek + 6) % 7)) }

function Get-TtWeekBounds([datetime]$Start, [datetime]$End) { @{ First = (Get-TtMonday $Start); Last = (Get-TtMonday $End) } }

function Test-TtWorkday([datetime]$d, $Cfg) { ($Cfg.Weekdays -contains [int]$d.DayOfWeek) -and -not (Test-Holiday $d $Cfg) }

# Week to show while reading: the week of the first working day not read yet (else the first week).
function Get-TtFollowMonday([datetime]$Start, [datetime]$End, $Done, $Cfg) {
    if ($null -ne $Done) {
        for ($d = $Start.Date; $d -le $End.Date; $d = $d.AddDays(1)) {
            if ((Test-TtWorkday $d $Cfg) -and -not $Done.ContainsKey($d.ToString('yyyy-MM-dd'))) { return (Get-TtMonday $d) }
        }
    }
    Get-TtMonday $Start
}

function Get-TtColumns([datetime]$Monday, $Cfg) {
    $n = if ($Cfg.Weekdays -contains 6) { 6 } else { 5 }
    @(for ($i = 0; $i -lt $n; $i++) { $Monday.Date.AddDays($i) })
}

# '2027년 1월 4일 ~ 8일' (month and year only repeated when they change). Built from parts: ko-KR 'M/d' would print '1-5'.
function Format-TtWeekTitle([datetime]$Monday, $Cfg) {
    $cols = @(Get-TtColumns $Monday $Cfg); $a = $cols[0]; $b = $cols[-1]
    $left = '{0}년 {1}월 {2}일' -f $a.Year, $a.Month, $a.Day
    $right = if ($b.Year -ne $a.Year) { '{0}년 {1}월 {2}일' -f $b.Year, $b.Month, $b.Day } elseif ($b.Month -ne $a.Month) { '{0}월 {1}일' -f $b.Month, $b.Day } else { '{0}일' -f $b.Day }
    "$left ~ $right"
}

# Geometry. $S = DpiX/96 scales pixel constants only. Px per minute fills the height, at least 1.0*S (then the canvas scrolls).
function Get-TtLayout($Cfg, [double]$S, [int]$HostW, [int]$HostH, [int]$NCols, [int]$ScrollW = 17) {
    $axisW = 48 * $S; $headH = 34 * $S; $lunchH = 18 * $S
    $segMins = @($Cfg.Work | ForEach-Object { , @(([timespan]$_[0]).TotalMinutes, ([timespan]$_[1]).TotalMinutes) })
    $workMin = 0; foreach ($sm in $segMins) { $workMin += $sm[1] - $sm[0] }
    $nSeg = $segMins.Count
    $ppm = [math]::Max(1.0 * $S, ($HostH - $headH - ($nSeg - 1) * $lunchH - 1) / $workMin)   # -1: Ceiling of the canvas height must not overflow by 1px
    $canvasH = $headH + $workMin * $ppm + ($nSeg - 1) * $lunchH
    $canvasW = $HostW - $(if ($canvasH -gt $HostH + 0.5) { $ScrollW } else { 0 })
    $segs = @(); $y = $headH
    foreach ($sm in $segMins) { $y1 = $y + ($sm[1] - $sm[0]) * $ppm; $segs += [pscustomobject]@{ StartMin = $sm[0]; EndMin = $sm[1]; Y0 = $y; Y1 = $y1 }; $y = $y1 + $lunchH }   # never name a variable $s here: PS names are case-insensitive and [double]$S would capture it
    [pscustomobject]@{ S = $S; AxisW = $axisW; HeadH = $headH; LunchH = $lunchH; Gap = 0; M = 2 * $S; Pad = 3 * $S; PadY = 3 * $S; PadX = 8 * $S; PadXLane = 4 * $S; Bar = 4 * $S; WorkMin = $workMin; Ppm = $ppm
        CanvasW = $canvasW; CanvasH = $canvasH; ColW = ($canvasW - $axisW) / $NCols; NCols = $NCols; Segs = $segs }
}

# Time of day -> y. A time inside the lunch gap sticks to the end of the morning.
function ConvertTo-TtY($Layout, [timespan]$t) {
    $m = $t.TotalMinutes; $prev = $null
    foreach ($s in $Layout.Segs) {
        if ($m -lt $s.StartMin) { if ($prev) { return $prev.Y1 } else { return $s.Y0 } }
        if ($m -le $s.EndMin) { return $s.Y0 + ($m - $s.StartMin) * $Layout.Ppm }
        $prev = $s
    }
    $prev.Y1
}

function Get-TtColRect($Layout, [int]$i) { New-Object System.Drawing.RectangleF ([single]($Layout.AxisW + $i * $Layout.ColW)), ([single]0), ([single]$Layout.ColW), ([single]$Layout.CanvasH) }

function New-TtItem($Kind, [double]$X, [double]$Y, [double]$W, [double]$H, [datetime]$Day, $Ref, [string]$Key, [int]$Lanes = 1) {
    [pscustomobject]@{ Kind = $Kind; Rect = (New-Object System.Drawing.RectangleF ([single]$X), ([single]$Y), ([single][math]::Max(0.0, $W)), ([single][math]::Max(0.0, $H))); Day = $Day; Ref = $Ref; Key = $Key; Lanes = $Lanes }
}

# Card inside a cell: margin M on every side, never thinner than 4*S.
function Get-TtCardRect($L, [double]$x, [double]$y0, [double]$w, [double]$y1) { @(($x + $L.M), ($y0 + $L.M), ($w - 2 * $L.M), [math]::Max(4 * $L.S, $y1 - $y0 - 2 * $L.M)) }

# Text of a free block: the empty stretch itself ("09:00~12:30 가능"). Only stretches long enough for the visit become free blocks.
function Format-TtFreeLabel($Free) {
    if (-not $Free) { return '' }
    '{0}~{1} 가능' -f $Free.Start.ToString('HH:mm'), $Free.End.ToString('HH:mm')
}

# Item list for one week. Kinds: head, out, dayoff, pending, excl, free, short, appt, shade (drawn in that order per column; shade last).
# Free-time decisions come from Find-Slots only; patient text is just carried along in Ref.
function Build-TimetableItems($Slots, $Blocks, $Done, [datetime]$Monday, [int]$Half, $Layout, $Cfg, [datetime]$RangeStart, [datetime]$RangeEnd, [int]$Minutes, [datetime]$Now) {
    $items = New-Object System.Collections.Generic.List[object]
    $byDay = @{}; foreach ($s in @($Slots)) { $byDay[$s.Date.ToString('yyyy-MM-dd')] = $s }
    $cols = @(Get-TtColumns $Monday $Cfg)
    $bodyY = $Layout.HeadH; $bodyH = $Layout.CanvasH - $Layout.HeadH
    $pm0 = (Get-PmStart $Cfg); $am1 = [timespan](Get-WorkHalf $Cfg 0)[1]
    for ($i = 0; $i -lt $cols.Count; $i++) {
        $d = $cols[$i]; $k = $d.ToString('yyyy-MM-dd')
        $x = $Layout.AxisW + $i * $Layout.ColW; $iw = $Layout.ColW
        $headRef = [pscustomobject]@{ FreeCount = -1 }
        $items.Add((New-TtItem 'head' $x 0 $Layout.ColW $Layout.HeadH $d $headRef "head|$($d.Ticks)"))
        $slot = $byDay[$k]
        if ($d -lt $RangeStart.Date -or $d -gt $RangeEnd.Date) { $items.Add((New-TtItem 'out' $x $bodyY $Layout.ColW $bodyH $d $null "out|$($d.Ticks)")); continue }
        if ($slot -and $slot.Reason -in 'weekend', 'holiday') { $items.Add((New-TtItem 'dayoff' $x $bodyY $Layout.ColW $bodyH $d ([pscustomobject]@{ Text = $(if ($slot.Reason -eq 'weekend') { '주말' } else { '공휴일' }) }) "dayoff|$($d.Ticks)")); continue }
        if ($null -ne $Done -and -not $Done.ContainsKey($k)) { $items.Add((New-TtItem 'pending' $x $bodyY $Layout.ColW $bodyH $d $null "pending|$($d.Ticks)")); continue }
        if ($slot -and $slot.Reason -eq 'closed') { $items.Add((New-TtItem 'dayoff' $x $bodyY $Layout.ColW $bodyH $d ([pscustomobject]@{ Text = '휴진' }) "dayoff|$($d.Ticks)")); continue }
        $dayBlocks = @($Blocks | Where-Object { $_.Start.Date -eq $d })
        foreach ($b in @($dayBlocks | Where-Object { $_.Kind -eq 'session' })) {
            $y0 = ConvertTo-TtY $Layout $b.Start.TimeOfDay; $y1 = ConvertTo-TtY $Layout $b.End.TimeOfDay
            $cr = Get-TtCardRect $Layout $x $y0 $iw $y1
            $items.Add((New-TtItem 'excl' $cr[0] $cr[1] $cr[2] $cr[3] $d $b "excl|$($d.Ticks)|$($b.Start.Ticks)"))
        }
        if ($slot) {
            $nFree = 0
            foreach ($f in @($slot.Free | Where-Object { $_ })) {
                $cands = @($slot.Candidates | Where-Object { $_.Start -ge $f.Start -and $_.Start -lt $f.End })
                $out = ($Half -eq 1 -and $f.Start.TimeOfDay -ge $pm0) -or ($Half -eq 2 -and $f.End.TimeOfDay -le $am1)
                $kind = if ($cands.Count -ge 1 -and -not $out) { 'free' } else { 'short' }
                $y0 = ConvertTo-TtY $Layout $f.Start.TimeOfDay; $y1 = ConvertTo-TtY $Layout $f.End.TimeOfDay
                $ref = [pscustomobject]@{ Free = $f; Cands = $cands; Past = ($f.End -le $Now); OutOfHalf = [bool]$out; Minutes = $Minutes; Label = $(if ($cands.Count) { Format-TtFreeLabel $f } else { '' }) }
                if ($kind -eq 'free') { $nFree++; $cr = Get-TtCardRect $Layout $x $y0 $iw $y1; $items.Add((New-TtItem $kind $cr[0] $cr[1] $cr[2] $cr[3] $d $ref "$kind|$($f.Start.Ticks)")) }
                else { $items.Add((New-TtItem $kind $x $y0 $iw ($y1 - $y0) $d $ref "$kind|$($f.Start.Ticks)")) }   # short: not drawn as a card; the whole gap stays clickable
            }
            $headRef.FreeCount = $nFree
        }
        # appointments: overlapping ones share the column side by side (lanes)
        $appts = @($dayBlocks | Where-Object { $_.Kind -notin 'session', 'closed' } | Sort-Object Start, End)
        $g = 0
        while ($g -lt $appts.Count) {
            $grpEnd = $appts[$g].End; $h = $g + 1
            while ($h -lt $appts.Count -and $appts[$h].Start -lt $grpEnd) { if ($appts[$h].End -gt $grpEnd) { $grpEnd = $appts[$h].End }; $h++ }
            $laneEnd = @(); $lane = @{}
            for ($j = $g; $j -lt $h; $j++) {
                $l = -1; for ($q = 0; $q -lt $laneEnd.Count; $q++) { if ($laneEnd[$q] -le $appts[$j].Start) { $l = $q; break } }
                if ($l -lt 0) { $laneEnd += $appts[$j].End; $l = $laneEnd.Count - 1 } else { $laneEnd[$l] = $appts[$j].End }
                $lane[$j] = $l
            }
            $nl = $laneEnd.Count
            # 3 or more side by side: the first two lanes are drawn, the rest become one '+N' card in the third lane
            $vis = if ($nl -ge 3) { 3 } else { $nl }; $lw = $iw / $vis
            $more = New-Object System.Collections.ArrayList
            for ($j = $g; $j -lt $h; $j++) {
                $b = $appts[$j]
                if ($nl -ge 3 -and $lane[$j] -ge 2) { [void]$more.Add($b); continue }
                $y0 = ConvertTo-TtY $Layout $b.Start.TimeOfDay; $y1 = ConvertTo-TtY $Layout $b.End.TimeOfDay
                $cr = Get-TtCardRect $Layout ($x + $lane[$j] * $lw) $y0 $lw $y1
                $items.Add((New-TtItem 'appt' $cr[0] $cr[1] $cr[2] $cr[3] $d $b "appt|$($b.Start.Ticks)|$($lane[$j])" $vis))
            }
            if ($more.Count) {
                $ms = @($more | ForEach-Object { $_.Start } | Sort-Object)[0]; $me = @($more | ForEach-Object { $_.End } | Sort-Object)[-1]   # Measure-Object cannot take dates in PS 5.1
                $y0 = ConvertTo-TtY $Layout ([datetime]$ms).TimeOfDay; $y1 = ConvertTo-TtY $Layout ([datetime]$me).TimeOfDay
                $cr = Get-TtCardRect $Layout ($x + 2 * $lw) $y0 $lw $y1
                $items.Add((New-TtItem 'more' $cr[0] $cr[1] $cr[2] $cr[3] $d ([pscustomobject]@{ Blocks = @($more | Sort-Object Start, End) }) "more|$(([datetime]$ms).Ticks)" $vis))
            }
            $g = $h
        }
    }
    if ($Half -gt 0) {
        $seg = Get-WorkHalf $Cfg $(if ($Half -eq 1) { 1 } else { 0 })
        for ($i = 0; $i -lt $cols.Count; $i++) {
            $x = $Layout.AxisW + $i * $Layout.ColW; $y0 = ConvertTo-TtY $Layout ([timespan]$seg[0]); $y1 = ConvertTo-TtY $Layout ([timespan]$seg[1])
            $items.Add((New-TtItem 'shade' $x $y0 $Layout.ColW ($y1 - $y0) $cols[$i] $null "shade|$($cols[$i].Ticks)"))
        }
    }
    , $items.ToArray()   # plain array: @() on a List[object] throws 'Argument types do not match' in PS 5.1
}

# Per-column change detection for progressive redraw.
function Get-TtDaySignature([datetime]$Day, $Blocks, $Done, $Note, [int]$Minutes, [int]$Half, [datetime]$Monday) {
    $db = @($Blocks | Where-Object { $_.Start.Date -eq $Day.Date }); $ticks = [long]0; foreach ($b in $db) { $ticks += $b.Start.Ticks + $b.End.Ticks }
    $isDone = [bool]($null -ne $Done -and $Done.ContainsKey($Day.ToString('yyyy-MM-dd')))
    '{0}|{1}|{2}|{3}|{4}|{5}|{6}' -f $db.Count, $ticks, $isDone, $Note, $Minutes, $Half, $Monday.Ticks
}

function Get-TtDirtyColumns([string[]]$Old, [string[]]$New) {
    if ($null -eq $Old -or $Old.Count -ne $New.Count) { return @(0..($New.Count - 1)) }
    @(for ($i = 0; $i -lt $New.Count; $i++) { if ($Old[$i] -ne $New[$i]) { $i } })
}

# ---------------------------------------------------------------- drawing / interaction ----------------------------------------------------------------
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -ErrorAction SilentlyContinue @"
public class TtCanvas : System.Windows.Forms.Panel {
    public TtCanvas() {
        SetStyle(System.Windows.Forms.ControlStyles.OptimizedDoubleBuffer | System.Windows.Forms.ControlStyles.AllPaintingInWmPaint | System.Windows.Forms.ControlStyles.UserPaint, true);
        DoubleBuffered = true;
    }
}
// 3px progress line under the top bar. Value is clamped to [Minimum, Maximum].
public class TtProgressLine : System.Windows.Forms.Panel {
    int _min = 0, _max = 100, _val = 0;
    public TtProgressLine() {
        SetStyle(System.Windows.Forms.ControlStyles.OptimizedDoubleBuffer | System.Windows.Forms.ControlStyles.AllPaintingInWmPaint | System.Windows.Forms.ControlStyles.UserPaint | System.Windows.Forms.ControlStyles.ResizeRedraw, true);
        DoubleBuffered = true;
    }
    public int Minimum { get { return _min; } set { _min = value; if (_max < _min) _max = _min; Value = _val; } }
    public int Maximum { get { return _max; } set { _max = value; if (_min > _max) _min = _max; Value = _val; } }
    public int Value { get { return _val; } set { int v = value; if (v < _min) v = _min; if (v > _max) v = _max; _val = v; Invalidate(); } }
    protected override void OnPaint(System.Windows.Forms.PaintEventArgs e) {
        System.Drawing.Graphics g = e.Graphics;
        g.Clear(System.Drawing.Color.FromArgb(244, 246, 244));
        using (System.Drawing.Pen p = new System.Drawing.Pen(System.Drawing.Color.FromArgb(220, 226, 221))) { g.DrawLine(p, 0, 0, Width, 0); }
        if (_max > _min && _max > 0) {
            int w = (int)((long)Width * (_val - _min) / (_max - _min));
            if (w > 0) { using (System.Drawing.SolidBrush b = new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(22, 163, 74))) { g.FillRectangle(b, 0, 0, w, Height); } }
        }
    }
}
"@

function Get-TtNoFontSize([double]$NameSize) { $NameSize - 2 }   # patient number: name size minus 2 pt

# All GDI objects are made once and reused by every paint (no per-paint allocation: avoids GDI handle leaks).
# One green family; Malgun Gothic; no shadow, gradient or rounded corners.
function New-TtGdi([double]$NameSize = 10) {
    $C = { param($h) [System.Drawing.ColorTranslator]::FromHtml($h) }
    $B = { param($h) New-Object System.Drawing.SolidBrush (& $C $h) }
    $P = { param($h, $w) New-Object System.Drawing.Pen ((& $C $h)), $w }
    $f = 'Malgun Gothic'; $bold = [System.Drawing.FontStyle]::Bold
    @{
        NameFont = New-Object System.Drawing.Font($f, [single]$NameSize, $bold)
        NoFont = New-Object System.Drawing.Font($f, [single](Get-TtNoFontSize $NameSize), [System.Drawing.FontStyle]::Regular)
        TextFont = New-Object System.Drawing.Font($f, 9)
        FreeFont = New-Object System.Drawing.Font($f, 9, $bold)
        SmallFont = New-Object System.Drawing.Font($f, 8)
        BadgeFont = New-Object System.Drawing.Font($f, 8, $bold)
        HeadFont = New-Object System.Drawing.Font($f, 11, $bold)
        AxisFont = New-Object System.Drawing.Font($f, 9)
        Bg = (& $C '#F4F6F4'); Ink1 = (& $C '#181D19'); Ink2 = (& $C '#3B433D'); Ink3 = (& $C '#6E7770'); Dim = (& $C '#9AA39C')
        FreeText = (& $C '#04290F'); BadgeText = (& $C '#15803D')
        NoColor = (& $C '#6E7770'); Dark = (& $C '#181D19'); Mid = (& $C '#3B433D'); Soft = (& $C '#6E7770'); Green = (& $C '#15803D')   # older key names, same palette
        White = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
        Excl = (& $B '#E6EAE7')
        ApptPen = (& $P '#D3D9D5' 1); ApptBar = (& $B '#8C968F')
        ApptFillPr = (& $B '#EEF1F4'); ApptBarPr = (& $B '#7A8CA3'); ApptFillIm = (& $B '#F4EEE4'); ApptBarIm = (& $B '#B59A6A')   # booked time stays quiet: prosthodontics = cool gray, implant center = warm beige
        FreeFill = (& $B '#2BD96B'); FreePen = (& $P '#0E9F46' 1)   # the only saturated color: free time that fits
        HoverFill = (& $B '#6BEA97'); HoverPen = (& $P '#0B7A36' 2)
        SelPen = (& $P '#15803D' 2); SelPen1 = (& $P '#15803D' 1); SelBar = (& $B '#15803D')
        BadgeFill = (& $B '#DCFCE7')
        GridPen = (& $P '#DCE2DD' 1); HalfPen = (& $P '#E6EAE7' 1)
        Shade = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(160, 244, 246, 244))
    }
}

function Remove-TtGdi($Gdi) { if ($Gdi) { foreach ($v in $Gdi.Values) { if ($v -is [System.IDisposable]) { $v.Dispose() } } } }

# Lines of an appointment block that fit ($Fit = number of text lines that fit in the block).
function Get-TtApptLines($Block, [int]$Fit, [switch]$Compact) {
    $hm = $Block.Start.ToString('HH:mm')
    if ($Compact) {   # side-by-side lanes: start time + name, then the plan; no number or note
        $main = if ($null -eq $Block.Name) { "$hm 예약" } else { "$hm $(Get-ApptDisplayName $Block)" }
        $plan = if ($Fit -ge 2) { if ($null -eq $Block.Plan) { '' } else { [string]$Block.Plan } } else { $null }
        return [pscustomobject]@{ Main = $main; No = ''; Plan = $plan; Memo = $null; More = ''; L1Ellipsis = [bool]($Fit -le 1 -and $Block.Plan) }
    }
    $main = if ($null -eq $Block.Name) { "$hm 예약" } else { "$hm $(Get-ApptDisplayName $Block)" }
    $plan = if ($Fit -ge 2) { if ($null -eq $Block.Plan) { '' } else { [string]$Block.Plan } } else { $null }
    $memo = if ($Fit -ge 3) { if ($null -eq $Block.Memo) { '' } else { [string]$Block.Memo } } else { $null }
    $more = if ($Fit -eq 2 -and $Block.Memo) { '…' } else { '' }
    [pscustomobject]@{ Main = $main; No = $(if ($null -eq $Block.PtNo) { '' } else { [string]$Block.PtNo }); Plan = $plan; Memo = $memo; More = $more
        L1Ellipsis = [bool]($Fit -le 1 -and ($Block.Plan -or $Block.Memo)) }
}

# Topmost clickable item under the point (shade / out / pending are not clickable; shade never hides what is under it).
function Find-TtHit($Items, [System.Drawing.PointF]$P) {
    $arr = @($Items)
    for ($i = $arr.Count - 1; $i -ge 0; $i--) { $it = $arr[$i]; if ($it.Kind -in 'shade', 'out', 'pending') { continue }; if ($it.Rect.Contains($P)) { return $it } }
    $null
}

# One appointment folded into a '+N' card: 'HH:mm~HH:mm 이름 · 계획' (memory only).
function Format-TtMoreLine($B) {
    $t = '{0}~{1}' -f $B.Start.ToString('HH:mm'), $B.End.ToString('HH:mm')
    if ($null -eq $B.Name) { return "$t 예약" }
    (@("$t $($B.Name)", $(if ($B.Plan) { [string]$B.Plan })) | Where-Object { $_ }) -join ' · '
}

function Format-TtDay([datetime]$d) { $ko = [System.Globalization.CultureInfo]::GetCultureInfo('ko-KR'); '{0} {1}/{2}' -f $d.ToString('ddd', $ko), $d.Month, $d.Day }

# Text for the detail bar: @{ Title; Sub; Lines; Bar } (Bar = one line for the bottom bar; memory only).
function Get-TtDetail($Item, [int]$Minutes, $Notes, $ViewSlots) {
    $d0 = Get-TtDetailCore $Item $Minutes $Notes $ViewSlots
    $k = $Item.Day.ToString('yyyy-MM-dd'); $note = if ($Notes) { $Notes[$k] } else { $null }
    $bar = switch ($Item.Kind) {
        'free' { "진료 $Minutes`분 · 시작 가능 " + ((@($Item.Ref.Cands) | ForEach-Object { $_.Start.ToString('HH:mm') }) -join ', ') }
        'short' { $d0.Sub }
        'appt' {
            $b = $Item.Ref
            if ($null -eq $b.Name) { '엑셀에서 읽은 예약(내용 없음)' }
            else { (@((Format-TtDay $Item.Day), ("$($b.Name) $($b.PtNo)".Trim()), $(if ($b.Plan) { [string]$b.Plan }), $(if ($b.Memo) { "비고 $($b.Memo)" })) | Where-Object { $_ }) -join ' · ' }
        }
        'excl' { (Format-TtDay $Item.Day) + $(if ($note) { " · ※ $note" } else { '' }) }
        'more' { (Format-TtDay $Item.Day) + ' · ' + ((@($Item.Ref.Blocks) | ForEach-Object { Format-TtMoreLine $_ }) -join ' / ') }
        'dayoff' { $d0.Sub }
        default {
            $s = @($ViewSlots | Where-Object { $_.Date.Date -eq $Item.Day.Date })[0]; $parts = @()
            if ($s -and @($s.Candidates).Count) { $parts += "진료 $Minutes`분 · 시작 가능 " + ((@($s.Candidates) | ForEach-Object { $_.Start.ToString('HH:mm') }) -join ', ') }
            elseif ($s) { $parts += '시작 가능 시각 없음' }
            if ($s) { $fr = (@($s.Free) | Where-Object { $_ } | ForEach-Object { $_.Start.ToString('HH:mm') + '-' + $_.End.ToString('HH:mm') }) -join ', '; if ($fr) { $parts += "빈 구간 $fr" } }
            if ($note) { $parts += "※ $note" }
            $parts -join ' · '
        }
    }
    $d0 | Add-Member -NotePropertyName Bar -NotePropertyValue ([string]$bar) -PassThru
}

function Get-TtDetailCore($Item, [int]$Minutes, $Notes, $ViewSlots) {
    $d = $Item.Day; $k = $d.ToString('yyyy-MM-dd'); $note = if ($Notes) { $Notes[$k] } else { $null }
    switch ($Item.Kind) {
        'free' {
            $f = $Item.Ref.Free
            return [pscustomobject]@{ Title = "$(Format-TtDay $d) 빈 시간 $($f.Start.ToString('HH:mm'))~$($f.End.ToString('HH:mm'))"; Sub = "진료 $Minutes`분 기준 시작 가능 시각"
                Lines = @($Item.Ref.Cands | ForEach-Object { '{0} 시작 (~{1} 종료)' -f $_.Start.ToString('HH:mm'), $_.Start.AddMinutes($Minutes).ToString('HH:mm') }) }
        }
        'short' {
            $f = $Item.Ref.Free; $len = [int]($f.End - $f.Start).TotalMinutes
            $sub = if ($Item.Ref.OutOfHalf) { '선택한 반나절 밖입니다' } elseif ($Item.Ref.Past) { '지난 시간입니다' } else { "진료 길이보다 짧습니다($len`분)" }
            return [pscustomobject]@{ Title = "$(Format-TtDay $d) 빈 시간 $($f.Start.ToString('HH:mm'))~$($f.End.ToString('HH:mm'))"; Sub = $sub; Lines = @() }
        }
        'appt' {
            $b = $Item.Ref; $title = '{0}~{1}' -f $b.Start.ToString('HH:mm'), $b.End.ToString('HH:mm')
            if ($null -eq $b.Name) { return [pscustomobject]@{ Title = $title; Sub = (Format-TtDay $d); Lines = @('엑셀에서 읽은 예약(내용 없음)') } }
            return [pscustomobject]@{ Title = $title; Sub = (Format-TtDay $d); Lines = @("환자명: $($b.Name)", "환자번호: $($b.PtNo)", "진료 내용: $($b.Plan)", "비고: $($b.Memo)") }
        }
        'more' { $bs = @($Item.Ref.Blocks); return [pscustomobject]@{ Title = "같은 시간대 예약 $($bs.Count)건 더"; Sub = (Format-TtDay $d); Lines = @($bs | ForEach-Object { Format-TtMoreLine $_ }) } }
        'excl' { return [pscustomobject]@{ Title = "$($Item.Ref.Label) (제외)"; Sub = (Format-TtDay $d); Lines = @($(if ($note) { "※ $note" })) | Where-Object { $_ } } }
        'dayoff' { return [pscustomobject]@{ Title = (Format-TtDay $d); Sub = $Item.Ref.Text; Lines = @() } }
        default {   # head: the whole day (start times after the half-day filter, free ranges, note)
            $s = @($ViewSlots | Where-Object { $_.Date.Date -eq $d.Date })[0]; $lines = @()
            if ($s -and @($s.Candidates).Count) { $lines += @($s.Candidates | ForEach-Object { '{0} 시작 (~{1} 종료)' -f $_.Start.ToString('HH:mm'), $_.Start.AddMinutes($Minutes).ToString('HH:mm') }) }
            elseif ($s) { $lines += '시작 가능 시각 없음' }
            if ($s) { $fr = (@($s.Free) | Where-Object { $_ } | ForEach-Object { $_.Start.ToString('HH:mm') + '-' + $_.End.ToString('HH:mm') }) -join ', '; if ($fr) { $lines += "빈 구간: $fr" } }
            if ($note) { $lines += "※ $note" }
            return [pscustomobject]@{ Title = "$(Format-TtDay $d) 하루 전체"; Sub = "진료 $Minutes`분 기준 시작 가능 시각"; Lines = $lines }
        }
    }
}

$script:TtFlags = [System.Windows.Forms.TextFormatFlags]'EndEllipsis, SingleLine, NoPrefix, NoPadding, PreserveGraphicsClipping'
$script:TtFlagsC = [System.Windows.Forms.TextFormatFlags]'EndEllipsis, SingleLine, NoPrefix, NoPadding, HorizontalCenter, VerticalCenter, PreserveGraphicsClipping'
$script:TtFlagsV = [System.Windows.Forms.TextFormatFlags]'EndEllipsis, SingleLine, NoPrefix, NoPadding, VerticalCenter, PreserveGraphicsClipping'
function Write-TtText($g, [string]$s, $font, $color, [double]$x, [double]$y, [double]$w, [double]$h, [switch]$Center, [switch]$VCenter) {
    if ($w -lt 4 -or $h -lt 4 -or -not $s) { return }
    $r = New-Object System.Drawing.Rectangle ([int]$x), ([int]$y), ([int]$w), ([int]$h)
    $fl = if ($Center) { $script:TtFlagsC } elseif ($VCenter) { $script:TtFlagsV } else { $script:TtFlags }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $s, $font, $r, $color, $fl)
}
function Measure-TtText($g, [string]$s, $font) { if (-not $s) { return 0 }; [System.Windows.Forms.TextRenderer]::MeasureText($g, $s, $font, (New-Object System.Drawing.Size 10000, 100), $script:TtFlags).Width }
function ConvertTo-TtRect($rf) { New-Object System.Drawing.Rectangle ([int][math]::Round($rf.X)), ([int][math]::Round($rf.Y)), ([int][math]::Round($rf.Width)), ([int][math]::Round($rf.Height)) }

function Invoke-TtPaint($g, $Items, $Layout, $Gdi, $SelKey, $Clip = $null, $HoverKey = $null) {
    if (-not $Layout -or -not $Gdi) { return }
    $g.Clear($Gdi.Bg)
    $L = $Layout; $sc = $L.S; $x1 = $L.AxisW + $L.NCols * $L.ColW
    # time axis, hour / half-hour lines, lunch band(s)
    for ($k = 0; $k -lt $L.Segs.Count; $k++) {
        $sg = $L.Segs[$k]
        for ($m = [math]::Ceiling($sg.StartMin / 30) * 30; $m -le $sg.EndMin; $m += 30) {
            $y = $sg.Y0 + ($m - $sg.StartMin) * $L.Ppm
            $g.DrawLine($(if ($m % 60 -eq 0) { $Gdi.GridPen } else { $Gdi.HalfPen }), [single]$L.AxisW, [single]$y, [single]$x1, [single]$y)
            if ($m % 60 -eq 0 -or $m -eq $sg.StartMin) { $ly = if ($k -gt 0 -and $m -eq $sg.StartMin) { $y + 1 } elseif ($k -eq $L.Segs.Count - 1 -and $m -eq $sg.EndMin) { $y - 16 * $sc } else { $y - 8 * $sc }; Write-TtText $g ('{0:00}:{1:00}' -f [math]::Floor($m / 60), ($m % 60)) $Gdi.AxisFont $Gdi.Ink2 2 $ly ($L.AxisW - 6) (16 * $sc) }   # a segment start after lunch is labelled below its line
        }
        if ($k -lt $L.Segs.Count - 1) {
            $g.FillRectangle($Gdi.Excl, [single]0, [single]$sg.Y1, [single]$x1, [single]$L.LunchH)
            Write-TtText $g '점심' $Gdi.SmallFont $Gdi.Ink3 2 $sg.Y1 ($L.AxisW - 6) $L.LunchH -Center
            $lt = '점심 {0:00}:{1:00}~{2:00}:{3:00}' -f [math]::Floor($sg.EndMin / 60), ($sg.EndMin % 60), [math]::Floor($L.Segs[$k + 1].StartMin / 60), ($L.Segs[$k + 1].StartMin % 60)
            Write-TtText $g $lt $Gdi.SmallFont $Gdi.Ink3 $L.AxisW $sg.Y1 ($x1 - $L.AxisW) $L.LunchH -Center
        }
    }
    $dimDay = @{}; foreach ($it in @($Items)) { if ($it.Kind -in 'out', 'dayoff') { $dimDay[$it.Day.Ticks] = $true } }
    foreach ($it in @($Items)) {
        $r = $it.Rect
        if ($Clip -and -not $Clip.IntersectsWith((ConvertTo-TtRect $r))) { continue }
        $sel = ($SelKey -and $it.Key -eq $SelKey)
        switch ($it.Kind) {
            'head' {
                $g.FillRectangle($Gdi.White, $r); $g.DrawLine($Gdi.GridPen, $r.X, $r.Bottom - 1, $r.Right, $r.Bottom - 1)
                $n = if ($it.Ref) { [int]$it.Ref.FreeCount } else { -1 }
                $col = if ($n -eq 0 -or $dimDay.ContainsKey($it.Day.Ticks)) { $Gdi.Dim } else { $Gdi.Ink1 }
                $day = Format-TtDay $it.Day; $tw = Measure-TtText $g $day $Gdi.HeadFont
                $badge = if ($n -ge 1) { "$n`구간" } else { $null }
                $bw = if ($badge) { (Measure-TtText $g $badge $Gdi.BadgeFont) + 12 * $sc } else { 0 }
                $gap = if ($badge) { 6 * $sc } else { 0 }
                if ($tw + $gap + $bw -gt $r.Width - 4) { $badge = $null; $bw = 0; $gap = 0 }
                if (-not $badge) { Write-TtText $g $day $Gdi.HeadFont $col $r.X $r.Y $r.Width $r.Height -Center }
                else {
                    $sx = $r.X + ($r.Width - ($tw + $gap + $bw)) / 2
                    Write-TtText $g $day $Gdi.HeadFont $col $sx $r.Y ($tw + 2) $r.Height -VCenter
                    $bh = $Gdi.BadgeFont.Height + 2 * $sc; $bx = $sx + $tw + $gap; $by = $r.Y + ($r.Height - $bh) / 2
                    $g.FillRectangle($Gdi.BadgeFill, [single]$bx, [single]$by, [single]$bw, [single]$bh)
                    Write-TtText $g $badge $Gdi.BadgeFont $Gdi.BadgeText $bx $by $bw $bh -Center
                }
                if ($sel) { $g.FillRectangle($Gdi.SelBar, $r.X, [single]($r.Bottom - 3 * $sc), $r.Width, [single](3 * $sc)) }
            }
            'out' { }
            'pending' { $g.FillRectangle($Gdi.Excl, $r); Write-TtText $g '읽는 중…' $Gdi.TextFont $Gdi.Ink3 $r.X ($r.Y + 40 * $sc) $r.Width (20 * $sc) -Center }
            'dayoff' { $g.FillRectangle($Gdi.Excl, $r); Write-TtText $g $it.Ref.Text $Gdi.TextFont $Gdi.Ink3 $r.X $r.Y $r.Width $r.Height -Center }
            'excl' { $g.FillRectangle($Gdi.Excl, $r); Write-TtText $g "$($it.Ref.Label) 제외" $Gdi.TextFont $Gdi.Ink3 $r.X $r.Y $r.Width $r.Height -Center; if ($sel) { $g.DrawRectangle($Gdi.SelPen, $r.X, $r.Y, $r.Width, $r.Height) } }
            { $_ -eq 'free' -and -not $it.Ref.Past } {
                $hov = ($HoverKey -and $it.Key -eq $HoverKey)
                $g.FillRectangle($(if ($hov) { $Gdi.HoverFill } else { $Gdi.FreeFill }), $r)
                $g.DrawRectangle($(if ($sel) { $Gdi.SelPen } elseif ($hov) { $Gdi.HoverPen } else { $Gdi.FreePen }), $r.X, $r.Y, $r.Width, $r.Height)
                $avail = $r.Width - 2 * $L.PadX; $txt = [string]$it.Ref.Label
                if ((Measure-TtText $g $txt $Gdi.FreeFont) -gt $avail) {
                    $fr = $it.Ref.Free; $txt = '{0}~{1}' -f $fr.Start.ToString('HH:mm'), $fr.End.ToString('HH:mm')
                    if ((Measure-TtText $g $txt $Gdi.FreeFont) -gt $avail) { $txt = '' }
                }
                Write-TtText $g $txt $Gdi.FreeFont $Gdi.FreeText $r.X $r.Y $r.Width $r.Height -Center
            }
            { $_ -eq 'short' -or ($_ -eq 'free' -and $it.Ref.Past) } {
                if ($r.Height -ge 12 * $sc) {
                    $len = [int]($it.Ref.Free.End - $it.Ref.Free.Start).TotalMinutes
                    $txt = if ($it.Ref.Past) { '지난 시간' } elseif ($it.Ref.OutOfHalf) { "$len`분 · 반나절 밖" } else { "$len`분" }
                    Write-TtText $g $txt $Gdi.SmallFont $Gdi.Dim ($r.X + $L.PadX) ($r.Y + 1) ($r.Width - 2 * $L.PadX) ([math]::Min($r.Height - 1, 16 * $sc))
                }
                if ($sel) { $g.DrawRectangle($Gdi.SelPen1, $r.X, $r.Y, $r.Width - 1, $r.Height - 1) }
            }
            'appt' {
                $im = ((Get-ApptClinic $it.Ref) -eq 'IM')
                $g.FillRectangle($(if ($im) { $Gdi.ApptFillIm } else { $Gdi.ApptFillPr }), $r); $g.DrawRectangle($(if ($sel) { $Gdi.SelPen } else { $Gdi.ApptPen }), $r.X, $r.Y, $r.Width, $r.Height)
                $g.FillRectangle($(if ($im) { $Gdi.ApptBarIm } else { $Gdi.ApptBarPr }), $r.X, $r.Y, [single]$L.Bar, $r.Height)
                $st = $g.Save(); $g.IntersectClip($r)
                $padX = if ($it.Lanes -gt 1) { $L.PadXLane } else { $L.PadX }; $padY = $L.PadY
                $lh = $Gdi.NameFont.Height; $th = $Gdi.TextFont.Height
                $fit = [int][math]::Max(1, [math]::Floor(($r.Height - 2 * $padY + 2) / $lh))
                $ln = if ($it.Lanes -gt 1) { Get-TtApptLines $it.Ref $fit -Compact } else { Get-TtApptLines $it.Ref $fit }
                $tx = $r.X + $L.Bar + $padX; $tw = $r.Width - $L.Bar - 2 * $padX; $ty = $r.Y + [math]::Max(1, [math]::Min($padY, ($r.Height - $lh) / 2))
                if ($r.Height -lt $lh - 4) { $g.Restore($st); continue }   # too thin for a readable line (e.g. 10 min): the bottom bar shows it on click
                $mw = Measure-TtText $g $ln.Main $Gdi.NameFont
                Write-TtText $g $ln.Main $Gdi.NameFont $Gdi.Ink1 $tx $ty $tw $lh
                $tail = (($ln.No, $(if ($ln.L1Ellipsis -or $ln.More) { '…' })) | Where-Object { $_ }) -join ' '
                if ($tail -and $mw + 6 * $sc -lt $tw) { Write-TtText $g $tail $Gdi.NoFont $Gdi.Ink3 ($tx + $mw + 6 * $sc) ($ty + ($lh - $Gdi.NoFont.Height) / 2 + 1) ($tw - $mw - 6 * $sc) $Gdi.NoFont.Height }
                if ($null -ne $ln.Plan) { Write-TtText $g $ln.Plan $Gdi.TextFont $Gdi.Ink2 $tx ($ty + $lh) $tw $th }
                if ($null -ne $ln.Memo) { Write-TtText $g $ln.Memo $Gdi.TextFont $Gdi.Ink3 $tx ($ty + $lh + $th) $tw $th }
                $g.Restore($st)
            }
            'more' {
                $g.FillRectangle($Gdi.White, $r); $g.DrawRectangle($(if ($sel) { $Gdi.SelPen } else { $Gdi.ApptPen }), $r.X, $r.Y, $r.Width, $r.Height)
                $g.FillRectangle($Gdi.ApptBar, $r.X, $r.Y, [single]$L.Bar, $r.Height)
                if ($r.Height -ge $Gdi.NameFont.Height - 4) { Write-TtText $g "+$(@($it.Ref.Blocks).Count)" $Gdi.NameFont $Gdi.Ink1 ($r.X + $L.Bar) $r.Y ($r.Width - $L.Bar) ([math]::Min($r.Height, $Gdi.NameFont.Height + 2 * $L.PadY)) -Center }
            }
            'shade' { $g.FillRectangle($Gdi.Shade, $r) }
        }
    }
    for ($i = 0; $i -le $L.NCols; $i++) { $x = $L.AxisW + $i * $L.ColW; $g.DrawLine($Gdi.GridPen, [single]$x, [single]0, [single]$x, [single]$L.CanvasH) }
}

# ---------------------------------------------------------------- view state ----------------------------------------------------------------
$script:TtItems = @(); $script:TtLayout = $null; $script:TtSelKey = $null; $script:TtHoverKey = $null; $script:TtWeekAuto = $true; $script:TtMonday = $null; $script:TtSigs = @()
$script:TtMinutes = 60; $script:TtHalf = 0; $script:TtView = $null; $script:TtGdi = $null; $script:TtCfg = $null; $script:TtWeekCtl = $null

function New-TimetableView($Form, $Cfg) {
    $g0 = $Form.CreateGraphics(); $script:TtS = if ($script:TtSOverride) { [double]$script:TtSOverride } else { $g0.DpiX / 96 }; $g0.Dispose()
    $script:TtCfg = $Cfg; $script:TtGdi = New-TtGdi 10; $S = $script:TtS
    $bg = $script:TtGdi.Bg
    $hostP = New-Object System.Windows.Forms.Panel; $hostP.AutoScroll = $true; $hostP.BackColor = $bg
    $canvas = New-Object TtCanvas; $canvas.Location = New-Object System.Drawing.Point(0, 0); $canvas.BackColor = $bg
    $hostP.Controls.Add($canvas)
    # bottom slim bar: bold title on the left, one-line body (ellipsis; full text in a tooltip, memory only)
    $detail = New-Object System.Windows.Forms.Panel; $detail.BackColor = [System.Drawing.Color]::White
    $detail.Padding = New-Object System.Windows.Forms.Padding([int](8 * $S), 0, [int](8 * $S), 0)
    $detail.Add_Paint({ param($s, $e) $e.Graphics.DrawLine($script:TtGdi.GridPen, 0, 0, $s.Width, 0) })
    $body = New-Object System.Windows.Forms.Label; $body.Dock = 'Fill'; $body.Font = New-Object System.Drawing.Font('Malgun Gothic', 9); $body.ForeColor = $script:TtGdi.Ink2
    $body.AutoEllipsis = $true; $body.TextAlign = 'MiddleLeft'; $body.UseMnemonic = $false
    $title = New-Object System.Windows.Forms.Label; $title.Dock = 'Left'; $title.AutoSize = $true; $title.Font = New-Object System.Drawing.Font('Malgun Gothic', 10, [System.Drawing.FontStyle]::Bold)
    $title.ForeColor = $script:TtGdi.Ink1; $title.TextAlign = 'MiddleLeft'; $title.UseMnemonic = $false; $title.Padding = New-Object System.Windows.Forms.Padding(0, 0, [int](10 * $S), 0)
    $detail.Controls.Add($body); $detail.Controls.Add($title)   # docking order: title on the left, then body fills
    $script:TtTip = New-Object System.Windows.Forms.ToolTip
    $Form.Controls.Add($hostP); $Form.Controls.Add($detail)
    $canvas.Add_Paint({ param($s, $e) Invoke-TtPaint $e.Graphics $script:TtItems $script:TtLayout $script:TtGdi $script:TtSelKey $e.ClipRectangle $script:TtHoverKey })
    $canvas.Add_MouseClick({ param($s, $e)
        $hit = Find-TtHit $script:TtItems (New-Object System.Drawing.PointF ([single]$e.X), ([single]$e.Y))
        if ($hit) { $script:TtSelKey = $hit.Key; Show-TtDetail $hit; $script:TtView.Canvas.Invalidate(); if ($hit.Kind -eq 'free' -and $script:OnTimetableFreeSelected) { & $script:OnTimetableFreeSelected $hit } } })
    $canvas.Add_MouseMove({ param($s, $e)
        $hit = Find-TtHit $script:TtItems (New-Object System.Drawing.PointF ([single]$e.X), ([single]$e.Y))
        $want = if ($hit) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
        if ($s.Cursor -ne $want) { $s.Cursor = $want }
        Set-TtHover $(if ($hit -and $hit.Kind -eq 'free' -and -not $hit.Ref.Past) { $hit.Key } else { $null }) })
    $canvas.Add_MouseLeave({ Set-TtHover $null })
    $hostP.Add_Resize({ if ($script:Last) { Update-Timetable -Full } })
    $script:TtView = [pscustomobject]@{ Host = $hostP; Canvas = $canvas; Detail = $detail; Title = $title; Sub = $null; Body = $body }
    $script:TtView
}

# Hover over a free block: repaint only the old and the new block.
function Set-TtHover($Key) {
    if ($Key -eq $script:TtHoverKey) { return }
    $old = $script:TtHoverKey; $script:TtHoverKey = $Key
    $v = $script:TtView; if (-not $v) { return }
    foreach ($k in @($old, $Key)) {
        if (-not $k) { continue }
        $it = @($script:TtItems | Where-Object { $_.Key -eq $k })[0]
        if ($it) { $v.Canvas.Invalidate([System.Drawing.Rectangle]::Inflate([System.Drawing.Rectangle]::Ceiling($it.Rect), 2, 2)) }
    }
}

function Set-TtWeekControls($Prev, $Label, $Next) { $script:TtWeekCtl = [pscustomobject]@{ Prev = $Prev; Label = $Label; Next = $Next } }

function Reset-TtState { $script:TtWeekAuto = $true; $script:TtSelKey = $null; $script:TtHoverKey = $null; $script:TtSigs = @(); $script:TtMonday = $null }

function Show-TtDetail($Item) {
    $v = $script:TtView; if (-not $v) { return }
    if (-not $Item) { $v.Title.Text = '예약 가능 시간'; $v.Body.Text = '칸을 누르면 자세한 내용이 여기에 나옵니다.'; if ($script:TtTip) { $script:TtTip.SetToolTip($v.Body, '') }; return }
    $L = $script:Last; $d = Get-TtDetail $Item $script:TtMinutes $(if ($L) { $L.Notes } else { $null }) $script:ViewSlots
    $v.Title.Text = $d.Title; $v.Body.Text = $d.Bar
    if ($script:TtTip) { $script:TtTip.SetToolTip($v.Body, ((@($d.Sub) + @($d.Lines)) | Where-Object { $_ }) -join "`r`n") }
}

# Selects the free block that starts at $Start (switching to its week) like a click would. $false when there is no such block.
$script:OnTimetableFreeSelected = $null
function Select-TimetableFree([datetime]$Start) {
    $v = $script:TtView; if (-not $v -or -not $script:Last) { return $false }
    $mon = $Start.Date.AddDays(-(([int]$Start.DayOfWeek + 6) % 7))
    if ($mon -ne $script:TtMonday) { $script:TtWeekAuto = $false; $script:TtMonday = $mon; Update-Timetable -Full }
    $it = @($script:TtItems | Where-Object { $_.Kind -eq 'free' -and $_.Ref.Free.Start -eq $Start })[0]
    if (-not $it) { return $false }
    $script:TtSelKey = $it.Key; Show-TtDetail $it; $v.Canvas.Invalidate()
    $true
}
function Clear-Timetable {
    $script:TtItems = @(); $script:TtSelKey = $null; $script:TtHoverKey = $null; $script:TtSigs = @()
    if ($script:TtView) { $script:TtView.Canvas.Invalidate(); Show-TtDetail $null }
    if (Get-Command Clear-AvailList -ErrorAction SilentlyContinue) { Clear-AvailList }
    if ($script:TtWeekCtl) { $script:TtWeekCtl.Label.Text = ''; $script:TtWeekCtl.Prev.Enabled = $false; $script:TtWeekCtl.Next.Enabled = $false }
}

function Step-TtWeek([int]$Delta) {
    $L = $script:Last; if (-not $L -or -not $script:TtMonday) { return }
    $b = Get-TtWeekBounds $L.Start $L.End; $m = $script:TtMonday.AddDays(7 * $Delta)
    if ($m -lt $b.First) { $m = $b.First }; if ($m -gt $b.Last) { $m = $b.Last }
    $script:TtWeekAuto = $false; $script:TtMonday = $m; Update-Timetable -Full
}

# Rebuilds the item list from $script:Last (all blocks, unfiltered free time) and repaints what changed.
function Update-Timetable([int]$Minutes = -1, [int]$Half = -1, [switch]$Full) {
    if ($Minutes -ge 0) { $script:TtMinutes = $Minutes }; if ($Half -ge 0) { $script:TtHalf = $Half }
    $L = $script:Last; $v = $script:TtView
    if (-not $L -or -not $v) { Clear-Timetable; return }
    $cfg = $script:TtCfg
    $b = Get-TtWeekBounds $L.Start $L.End
    $mon = if ($script:TtWeekAuto -or -not $script:TtMonday) { Get-TtFollowMonday $L.Start $L.End $L.Done $cfg } else { $script:TtMonday }
    if ($mon -lt $b.First) { $mon = $b.First }; if ($mon -gt $b.Last) { $mon = $b.Last }
    $weekChanged = ($mon -ne $script:TtMonday); $script:TtMonday = $mon
    $cols = @(Get-TtColumns $mon $cfg)
    $lay = Get-TtLayout $cfg $script:TtS $v.Host.Width $v.Host.Height $cols.Count
    $old = $script:TtLayout
    $layChanged = (-not $old) -or $old.CanvasW -ne $lay.CanvasW -or $old.CanvasH -ne $lay.CanvasH -or $old.Ppm -ne $lay.Ppm
    $script:TtLayout = $lay
    $sz = New-Object System.Drawing.Size ([int][math]::Floor($lay.CanvasW)), ([int][math]::Ceiling($lay.CanvasH))
    if ($v.Canvas.Size -ne $sz) { $v.Canvas.Size = $sz }
    $nDays = ($L.End.Date - $L.Start.Date).Days + 1
    $slots = @(Find-Slots $L.Start.Date $nDays ([timespan]::FromMinutes($script:TtMinutes)) @($L.Blocks) $cfg)
    $script:TtItems = Build-TimetableItems $slots @($L.Blocks) $L.Done $mon $script:TtHalf $lay $cfg $L.Start $L.End $script:TtMinutes (Get-Date)
    $sigs = @($cols | ForEach-Object { Get-TtDaySignature $_ @($L.Blocks) $L.Done $(if ($L.Notes) { $L.Notes[$_.ToString('yyyy-MM-dd')] }) $script:TtMinutes $script:TtHalf $mon })
    if ($Full -or $weekChanged -or $layChanged) { $v.Canvas.Invalidate() }
    else { foreach ($i in @(Get-TtDirtyColumns $script:TtSigs $sigs)) { $v.Canvas.Invalidate([System.Drawing.Rectangle]::Ceiling((Get-TtColRect $lay $i))) } }
    $script:TtSigs = $sigs
    # selection: keep it if the item still exists, else pick the first read day that has a free start time
    $sel = if ($script:TtSelKey) { @($script:TtItems | Where-Object { $_.Key -eq $script:TtSelKey })[0] } else { $null }
    if (-not $sel) {
        $ff = @($script:TtItems | Where-Object { $_.Kind -eq 'free' } | Sort-Object { $_.Day } | Select-Object -First 1)
        if ($ff.Count) { $sel = @($script:TtItems | Where-Object { $_.Kind -eq 'head' -and $_.Day -eq $ff[0].Day })[0] }
        $script:TtSelKey = if ($sel) { $sel.Key } else { $null }
        if ($sel) { $v.Canvas.Invalidate() }
    }
    Show-TtDetail $sel
    if ($script:TtWeekCtl) { $script:TtWeekCtl.Label.Text = Format-TtWeekTitle $mon $cfg; $script:TtWeekCtl.Prev.Enabled = ($mon -gt $b.First); $script:TtWeekCtl.Next.Enabled = ($mon -lt $b.Last) }
}
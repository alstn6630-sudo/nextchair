# Timetable geometry / item tests (synthetic; no EMR access, no window shown).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'ui\TimetableView.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
$cfg = Import-SlotConfig $root
function D([string]$s) { [datetime]::ParseExact($s, 'yyyy-MM-dd HH:mm', $null) }
$mon = [datetime]'2027-01-04'
$cfgH = $cfg.PSObject.Copy(); $cfgH.HolidayAdd = @('2027-01-06')
$blocks = @((New-Busy (D '2027-01-04 09:00') (D '2027-01-04 09:30') 'appt' -Name 'A' -PtNo '11111111'), (New-Busy (D '2027-01-04 09:00') (D '2027-01-04 09:30') 'appt' -Name 'B' -PtNo '22222222'),
    (New-Busy (D '2027-01-04 09:30') (D '2027-01-04 09:40') 'appt' -Name 'C'), (New-Busy (D '2027-01-04 13:30') (D '2027-01-04 18:00') 'session' -Label '오후 Assist'),
    (New-Busy (D '2027-01-05 09:00') (D '2027-01-05 12:30') 'appt'), (New-Busy (D '2027-01-07 09:00') (D '2027-01-07 10:00') 'appt'), (New-Busy (D '2027-01-07 10:30') (D '2027-01-07 12:30') 'appt'))
$done = @{ '2027-01-04' = $true; '2027-01-05' = $true; '2027-01-06' = $true; '2027-01-07' = $true }
$slots = @(Find-Slots $mon 5 ([timespan]::FromMinutes(60)) $blocks $cfgH)
function Cnt($items, $k) { @($items | Where-Object Kind -eq $k).Count }
foreach ($S in 1, 1.25, 1.5) {
    $L = Get-TtLayout $cfg $S 900 400 5
    T "ppm-min $S" ([math]::Round($L.Ppm, 3)) ([math]::Round(1.0 * $S, 3))
    T "lunch-band $S" ([math]::Round((ConvertTo-TtY $L ([timespan]'13:30')) - (ConvertTo-TtY $L ([timespan]'12:30')), 2)) ([math]::Round(18 * $S, 2))
    T "canvas-h $S" ([math]::Round($L.CanvasH, 2)) ([math]::Round(34 * $S + 480 * 1.0 * $S + 18 * $S, 2))
    T "lunch-inner-clamps $S" (ConvertTo-TtY $L ([timespan]'12:45')) (ConvertTo-TtY $L ([timespan]'12:30'))
    $Lf = Get-TtLayout $cfg $S 900 2000 5
    T "ppm-fill $S" ([math]::Round($Lf.Ppm, 4)) ([math]::Round((2000 - 52 * $S - 1) / 480, 4))
    $it = Build-TimetableItems $slots $blocks $done $mon 0 $L $cfgH $mon ([datetime]'2027-01-08') 60 ([datetime]'2026-12-07')
    T "kinds $S" @((Cnt $it head), (Cnt $it appt), (Cnt $it excl), (Cnt $it dayoff), (Cnt $it pending), (Cnt $it free), (Cnt $it short), (Cnt $it out), (Cnt $it shade)) @(5, 6, 1, 1, 1, 3, 1, 0, 0)
    $wa = @($it | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -eq 'A' })[0].Rect.Width; $wc = @($it | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -eq 'C' })[0].Rect.Width
    T "lane-half $S" (($wa / $wc) -ge 0.45 -and ($wa / $wc) -le 0.5) $true
    T "ten-min-height $S" ([math]::Round(@($it | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -eq 'C' })[0].Rect.Height, 1)) ([math]::Round(10 * 1.0 * $S - 4 * $S, 1))
    $ra0 = @($it | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -eq 'A' })[0]
    T "appt-margin $S" @([math]::Round($ra0.Rect.Y, 1), [math]::Round($ra0.Rect.Height, 1)) @([math]::Round((ConvertTo-TtY $L ([timespan]'09:00')) + 2 * $S, 1), [math]::Round(30 * $L.Ppm - 4 * $S, 1))
    T "lanes $S" @(@($it | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -in 'A', 'B', 'C' } | Sort-Object { $_.Ref.Name } | ForEach-Object { $_.Lanes })) @(2, 2, 1)
    T "head-badge $S" @(@($it | Where-Object Kind -eq 'head' | ForEach-Object { $_.Ref.FreeCount })) @(1, 1, -1, 1, -1)
}
$L = Get-TtLayout $cfg 1 900 400 5
$it2 = Build-TimetableItems @(Find-Slots ([datetime]'2027-01-06') 7 ([timespan]::FromMinutes(60)) @() $cfg) @() $null $mon 0 $L $cfg ([datetime]'2027-01-06') ([datetime]'2027-01-12') 60 ([datetime]'2026-12-07')
T 'two-week-out-1' (Cnt $it2 out) 2
$it3 = Build-TimetableItems @(Find-Slots ([datetime]'2027-01-06') 7 ([timespan]::FromMinutes(60)) @() $cfg) @() $null ([datetime]'2027-01-11') 0 $L $cfg ([datetime]'2027-01-06') ([datetime]'2027-01-12') 60 ([datetime]'2026-12-07')
T 'two-week-out-2' (Cnt $it3 out) 3
$b = Get-TtWeekBounds ([datetime]'2027-01-06') ([datetime]'2027-01-12'); T 'bounds' @($b.First.ToString('MM-dd'), $b.Last.ToString('MM-dd')) @('01-04', '01-11')
T 'follow' (Get-TtFollowMonday ([datetime]'2027-01-06') ([datetime]'2027-01-12') @{ '2027-01-06' = 1; '2027-01-07' = 1; '2027-01-08' = 1 } $cfg).ToString('MM-dd') '01-11'
T 'follow-none' (Get-TtFollowMonday ([datetime]'2027-01-06') ([datetime]'2027-01-12') @{} $cfg).ToString('MM-dd') '01-04'
T 'title' @((Format-TtWeekTitle $mon $cfg), (Format-TtWeekTitle ([datetime]'2027-03-29') $cfg), (Format-TtWeekTitle ([datetime]'2029-12-31') $cfg)) @('2027년 1월 4일 ~ 8일', '2027년 3월 29일 ~ 4월 2일', '2029년 12월 31일 ~ 2030년 1월 4일')
$ih = Build-TimetableItems $slots $blocks $done $mon 1 $L $cfgH $mon ([datetime]'2027-01-08') 60 ([datetime]'2026-12-07')
$tuePm = @($ih | Where-Object { $_.Day -eq [datetime]'2027-01-05' -and $_.Kind -in 'free', 'short' })[0]
T 'half-am-only' @($tuePm.Kind, $tuePm.Ref.OutOfHalf, (Cnt $ih shade)) @('short', $true, 5)
$sig = { param($d, $dn, $nt, $m) Get-TtDaySignature $d $blocks $dn $nt $m 0 $mon }
$old = @($mon, $mon.AddDays(1), $mon.AddDays(2), $mon.AddDays(3), $mon.AddDays(4) | ForEach-Object { & $sig $_ @{} $null 60 })
$new = @($old); $new[2] = & $sig $mon.AddDays(2) @{ '2027-01-06' = $true } $null 60
T 'dirty-done-flip' (Get-TtDirtyColumns $old $new) @(2)
$new2 = @($old); $new2[1] = & $sig $mon.AddDays(1) @{} '오전 신환 제외' 60
T 'dirty-note' (Get-TtDirtyColumns $old $new2) @(1)
T 'dirty-minutes' (Get-TtDirtyColumns $old @($mon, $mon.AddDays(1), $mon.AddDays(2), $mon.AddDays(3), $mon.AddDays(4) | ForEach-Object { & $sig $_ @{} $null 30 })) @(0, 1, 2, 3, 4)
# 3+ appointments at the same time: two lanes drawn, the rest folded into one '+N' card (third lane) with every folded line in its detail
$b4 = @('P', 'Q', 'R', 'S' | ForEach-Object { New-Busy (D '2027-01-04 10:00') (D '2027-01-04 10:30') 'appt' -Name $_ -Plan "plan$_" })
$L = Get-TtLayout $cfg 1 900 400 5
$i4 = Build-TimetableItems @(Find-Slots $mon 5 ([timespan]::FromMinutes(60)) $b4 $cfg) $b4 $done $mon 0 $L $cfg $mon ([datetime]'2027-01-08') 60 ([datetime]'2026-12-07')
$mo = @($i4 | Where-Object Kind -eq 'more')
T 'more-count' @((Cnt $i4 appt), $mo.Count, @($mo[0].Ref.Blocks).Count, $mo[0].Lanes) @(2, 1, 2, 3)
$ap = @($i4 | Where-Object Kind -eq 'appt' | Sort-Object { $_.Rect.X })
T 'more-third-lane' ([math]::Round($mo[0].Rect.X - $ap[1].Rect.X, 1)) ([math]::Round($ap[1].Rect.X - $ap[0].Rect.X, 1))
$dm = Get-TtDetail $mo[0] 60 @{} @()
$shown = @($i4 | Where-Object Kind -eq 'appt' | ForEach-Object { $_.Ref.Name }); $folded = @($mo[0].Ref.Blocks | ForEach-Object { $_.Name })
T 'more-detail' @($dm.Title, @($dm.Lines).Count, ($dm.Lines[0] -match '^10:00~10:30 [PQRS] · plan[PQRS]$'), (@($shown + $folded | Sort-Object -Unique) -join '')) @('같은 시간대 예약 2건 더', 2, $true, 'PQRS')
T 'more-hit' (Find-TtHit $i4 (New-Object System.Drawing.PointF ([single]($mo[0].Rect.X + 3)), ([single]($mo[0].Rect.Y + 3)))).Kind 'more'
$b3 = @($b4[0..1]); $i3 = Build-TimetableItems @(Find-Slots $mon 5 ([timespan]::FromMinutes(60)) $b3 $cfg) $b3 $done $mon 0 $L $cfg $mon ([datetime]'2027-01-08') 60 ([datetime]'2026-12-07')
T 'two-no-more' @((Cnt $i3 appt), (Cnt $i3 more)) @(2, 0)
# --- Task 4: drawing helpers, hit-test, detail, offscreen render, GDI leak ---
$L = Get-TtLayout $cfg 1 900 400 5
$it = Build-TimetableItems $slots $blocks $done $mon 0 $L $cfgH $mon ([datetime]'2027-01-08') 60 ([datetime]'2026-12-07')
T 'no-font' @((Get-TtNoFontSize 10), (Get-TtNoFontSize 10.5), (Get-TtNoFontSize 9.5)) @(8, 8.5, 7.5)
$gd = New-TtGdi 10.5; T 'gdi-fonts' @($gd.NameFont.Size, $gd.NameFont.Bold, $gd.NoFont.Size, $gd.NoFont.Bold, $gd.NoColor.R) @(10.5, $true, 8.5, $false, 110)
$bk = New-Busy (D '2027-01-04 09:00') (D '2027-01-04 09:30') 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan 'P' -Memo 'M'
$l3 = Get-TtApptLines $bk 3; T 'lines-3' @($l3.Main, $l3.No, $l3.Plan, $l3.Memo, $l3.More) @('09:00 ZZ테스트', '99887766', 'P', 'M', '')
$l2 = Get-TtApptLines $bk 2; T 'lines-2' @(($null -eq $l2.Memo), $l2.More) @($true, '…')
$l1 = Get-TtApptLines $bk 1; T 'lines-1' @(($null -eq $l1.Plan), $l1.L1Ellipsis) @($true, $true)
$lx = Get-TtApptLines (New-Busy (D '2027-01-04 09:00') (D '2027-01-04 09:30') 'appt') 3; $lc = Get-TtApptLines $bk 3 -Compact; T 'lines-compact' @($lc.Main, $lc.No, $lc.Plan, ($null -eq $lc.Memo)) @('09:00 ZZ테스트', '', 'P', $true)
T 'free-label' @((Format-TtFreeLabel $null), (Format-TtFreeLabel ([pscustomobject]@{ Start = (D '2027-01-05 09:00'); End = (D '2027-01-05 12:30') }))) @('', '09:00~12:30 가능')
T 'free-label-items' @(@($it | Where-Object { $_.Kind -eq 'free' -and $_.Day -in [datetime]'2027-01-04', [datetime]'2027-01-05' } | Sort-Object Day | ForEach-Object { $_.Ref.Label })) @('09:40~12:30 가능', '13:30~18:00 가능')
T 'lines-excel' @($lx.Main, $lx.No, $lx.Plan) @('09:00 예약', '', '')
$ra = @($it | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -eq 'A' })[0].Rect
T 'hit-appt' (Find-TtHit $it (New-Object System.Drawing.PointF ([single]($ra.X + 2)), ([single]($ra.Y + 2)))).Ref.Name 'A'
T 'hit-head' (Find-TtHit $it (New-Object System.Drawing.PointF ([single]($L.AxisW + 5)), ([single]5))).Kind 'head'
$rp = @($it | Where-Object Kind -eq 'pending')[0].Rect
T 'hit-pending-none' ($null -eq (Find-TtHit $it (New-Object System.Drawing.PointF ([single]($rp.X + 5)), ([single]($rp.Y + 5))))) $true
$fr = @($it | Where-Object { $_.Kind -eq 'free' -and $_.Day -eq [datetime]'2027-01-05' })[0]
$dt = Get-TtDetail $fr 60 @{} $slots
T 'detail-free' @($dt.Title, $dt.Sub, $dt.Lines[0]) @('화 1/5 빈 시간 13:30~18:00', '진료 60분 기준 시작 가능 시각', '13:30 시작 (~14:30 종료)')
T 'detail-bar-free' $dt.Bar '진료 60분 · 시작 가능 13:30, 14:30, 15:30, 16:30'
T 'detail-short' (Get-TtDetail @($it | Where-Object Kind -eq 'short')[0] 60 @{} $slots).Sub '진료 길이보다 짧습니다(30분)'
$da = Get-TtDetail @($it | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -eq 'A' })[0] 60 @{} $slots
T 'detail-appt' @($da.Title, $da.Lines[0], $da.Lines[1]) @('09:00~09:30', '환자명: A', '환자번호: 11111111')
T 'detail-bar-appt' ($da.Bar -match 'A 11111111') $true
$pl = New-Object TtProgressLine; $pl.Maximum = 10; $pl.Value = 15; $pv1 = $pl.Value; $pl.Value = -3; T 'progress-line' @($pv1, $pl.Value) @(10, 0); $pl.Dispose()
$ih = Build-TimetableItems $slots $blocks $done $mon 1 $L $cfgH $mon ([datetime]'2027-01-08') 60 ([datetime]'2026-12-07')
T 'hit-under-shade' (Find-TtHit $ih (New-Object System.Drawing.PointF ([single]($L.AxisW + $L.ColW + 10)), ([single](ConvertTo-TtY $L ([timespan]'15:00'))))).Kind 'short'
T 'detail-out-of-half' (Get-TtDetail $tuePm 60 @{} $slots).Sub '선택한 반나절 밖입니다'
# offscreen render + GDI leak (Review Focus 5); window is shown without activation far off screen
Add-Type -ErrorAction SilentlyContinue 'using System; using System.Runtime.InteropServices; public class TtWin { [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c); [DllImport("user32.dll")] public static extern uint GetGuiResources(IntPtr p, uint f); }'
$f = New-Object System.Windows.Forms.Form; $f.StartPosition = 'Manual'; $f.Location = New-Object System.Drawing.Point(-4000, -4000); $f.ShowInTaskbar = $false; $f.Size = New-Object System.Drawing.Size(1180, 780)
$script:TtSOverride = 1; $v = New-TimetableView $f $cfgH; $v.Host.Bounds = New-Object System.Drawing.Rectangle(0, 0, 1130, 670); $v.Detail.Bounds = New-Object System.Drawing.Rectangle(0, 676, 1130, 24)
$wp = New-Object System.Windows.Forms.Button; $wl = New-Object System.Windows.Forms.Label; $wn = New-Object System.Windows.Forms.Button; Set-TtWeekControls $wp $wl $wn
$script:Last = [pscustomobject]@{ Start = $mon; End = [datetime]'2027-01-08'; Blocks = $blocks; Notes = @{}; Done = $done; At = $null }; $script:ViewSlots = $slots; Reset-TtState
[void][TtWin]::ShowWindow($f.Handle, 4); Update-Timetable 60 0 -Full
T 'week-title' @($wl.Text, $wp.Enabled, $wn.Enabled) @('2027년 1월 4일 ~ 8일', $false, $false)
$bm = New-Object System.Drawing.Bitmap $v.Canvas.Width, $v.Canvas.Height; $v.Canvas.DrawToBitmap($bm, (New-Object System.Drawing.Rectangle(0, 0, $bm.Width, $bm.Height)))
$fc = @($script:TtItems | Where-Object { $_.Kind -eq 'free' -and $_.Day -eq [datetime]'2027-01-05' })[0].Rect; $px = $bm.GetPixel([int]($fc.X + $fc.Width / 2), [int]($fc.Y + $fc.Height - 6)); T 'px-free-green' @($px.R, $px.G, $px.B) @(43, 217, 107)
$xr = @($script:TtItems | Where-Object Kind -eq 'excl')[0].Rect; $px = $bm.GetPixel([int]($xr.X + $xr.Width / 2), [int]($xr.Y + $xr.Height - 6)); T 'px-excl' @($px.R, $px.G, $px.B) @(230, 234, 231)
$cr = @($script:TtItems | Where-Object { $_.Kind -eq 'appt' -and $_.Ref.Name -eq 'C' })[0].Rect; $px = $bm.GetPixel([int]($cr.X + 1), [int]($cr.Y + $cr.Height / 2)); T 'px-appt-bar' @($px.R, $px.G, $px.B) @(122, 140, 163)
$px = $bm.GetPixel(5, [int]($script:TtLayout.HeadH + 40)); T 'px-bg' @($px.R, $px.G, $px.B) @(244, 246, 244)
$script:TtHoverKey = @($script:TtItems | Where-Object Kind -eq 'free')[0].Key
$gdi0 = [TtWin]::GetGuiResources([Diagnostics.Process]::GetCurrentProcess().Handle, 0)
for ($k = 0; $k -lt 200; $k++) { Update-Timetable $(if ($k % 2) { 30 } else { 60 }) 0; $v.Canvas.DrawToBitmap($bm, (New-Object System.Drawing.Rectangle(0, 0, $bm.Width, $bm.Height))) }
T 'gdi-leak' (([TtWin]::GetGuiResources([Diagnostics.Process]::GetCurrentProcess().Handle, 0) - $gdi0) -le 20) $true
$bm.Dispose(); $f.Dispose(); $script:Last = $null
if ($script:fail -eq 0) { Write-Host "ALL $($script:n) TIMETABLE CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

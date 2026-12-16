# Timetable demo with SYNTHETIC data only (fake names). Not shipped in the zip.
#   powershell -STA -File tools\Show-TimetableDemo.ps1                      -> window, fills one day per second
#   powershell -STA -File tools\Show-TimetableDemo.ps1 -OutDir <dir> -Scale 1.25 -> renders PNGs off screen (no focus change)
param([string]$OutDir, [double]$Scale = 0)
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'ui\Format.ps1'); . (Join-Path $root 'ui\TimetableView.ps1')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
if ($Scale -gt 0) { $script:TtSOverride = $Scale }
$cfg = Import-SlotConfig $root; $cfg.HolidayAdd = @(@($cfg.HolidayAdd) + '2027-01-08')
function D([string]$s) { [datetime]::ParseExact($s, 'yyyy-MM-dd HH:mm', $null) }
function A($d, $s, $e, $n, $no, $p, $m) { New-Busy (D "$d $s") (D "$d $e") 'appt' -Name $n -PtNo $no -Plan $p -Memo $m }
$blocks = @(
    (A '2027-01-06' '09:00' '10:30' 'ZZ테스트' '99887766' '#26,27 크라운 셋팅 및 교합 조정, 임시치아 재부착 후 최종 인상 채득 예정(긴 치료계획 예시 문장)' '임시치아 탈락 이력'),
    (A '2027-01-06' '11:00' '11:10' 'ZZ민수' '55667788' '체크' ''),
    (A '2027-01-06' '11:30' '12:30' 'ZZ지영' '11223344' '상악 총의치 인상' ''),
    (A '2027-01-06' '11:30' '12:00' 'ZZ하나' '22334455' '검진' '보호자 동행'),
    (New-Busy (D '2027-01-06 13:30') (D '2027-01-06 18:00') 'session' -Label '오후 신환'),
    (New-Busy (D '2027-01-07 09:00') (D '2027-01-07 12:30') 'session' -Label '오전 Assist'),
    (A '2027-01-07' '14:00' '15:00' 'ZZ테스트' '99887766' '#36 임플란트 인상' '지대주 확인'),
    (A '2027-01-11' '09:00' '09:30' '(판독 불가)' '(판독 불가)' '' ''),
    (A '2027-01-11' '10:00' '12:00' 'ZZ민수' '55667788' '전악 보철 지대치 형성' '긴 진료, 마취 필요'),
    (A '2027-01-12' '13:30' '17:00' 'ZZ지영' '11223344' '부분의치 프레임 시적' ''))
$notes = @{ '2027-01-06' = '오후 신환 제외'; '2027-01-07' = '오전 Assist 제외' }
$start = [datetime]'2027-01-06'; $end = [datetime]'2027-01-12'
$days = @($start, $start.AddDays(1), $start.AddDays(2), [datetime]'2027-01-11', [datetime]'2027-01-12')

$form = New-Object System.Windows.Forms.Form; $form.Text = '시간표 데모 (가짜 데이터)'; $form.Size = New-Object System.Drawing.Size(1180, 780); $form.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)
$tt = New-TimetableView $form $cfg; $form.BackColor = $script:TtGdi.Bg
function Px([double]$v) { [int][math]::Round($v * $script:TtS) }
$cw = $form.ClientSize.Width; $ch = $form.ClientSize.Height
# same top bar as the app (week part only) and the same bottom bar
$prev = New-Object System.Windows.Forms.Button; $prev.Text = '◀'; $prev.Bounds = New-Object System.Drawing.Rectangle((Px 12), (Px 8), (Px 28), (Px 28)); $prev.FlatStyle = 'Flat'; $prev.BackColor = [System.Drawing.Color]::White; $prev.FlatAppearance.BorderColor = [System.Drawing.ColorTranslator]::FromHtml('#C5CEC7')
$lbl = New-Object System.Windows.Forms.Label; $lbl.Bounds = New-Object System.Drawing.Rectangle((Px 44), (Px 10), (Px 190), (Px 24)); $lbl.Font = New-Object System.Drawing.Font('Malgun Gothic', 11, [System.Drawing.FontStyle]::Bold); $lbl.TextAlign = 'MiddleCenter'; $lbl.BackColor = [System.Drawing.Color]::White
$next = New-Object System.Windows.Forms.Button; $next.Text = '▶'; $next.Bounds = New-Object System.Drawing.Rectangle((Px 238), (Px 8), (Px 28), (Px 28)); $next.FlatStyle = 'Flat'; $next.BackColor = [System.Drawing.Color]::White; $next.FlatAppearance.BorderColor = [System.Drawing.ColorTranslator]::FromHtml('#C5CEC7')
$bar = New-Object System.Windows.Forms.Panel; $bar.Bounds = New-Object System.Drawing.Rectangle(0, 0, $cw, (Px 44)); $bar.BackColor = [System.Drawing.Color]::White; $bar.Anchor = 'Top, Left, Right'
$bar.Controls.AddRange(@($prev, $lbl, $next)); $form.Controls.Add($bar); Set-TtWeekControls $prev $lbl $next
$tt.Host.Bounds = New-Object System.Drawing.Rectangle((Px 12), (Px 53), ($cw - (Px 24)), ($ch - (Px 103))); $tt.Host.Anchor = 'Top, Bottom, Left, Right'
$tt.Detail.Bounds = New-Object System.Drawing.Rectangle((Px 12), ($ch - (Px 48)), ($cw - (Px 24)), (Px 24)); $tt.Detail.Anchor = 'Bottom, Left, Right'
$prev.Add_Click({ Step-TtWeek -1 }); $next.Add_Click({ Step-TtWeek 1 })
$script:Last = [pscustomobject]@{ Start = $start; End = $end; Blocks = @(); Notes = $notes; Done = @{}; At = (Get-Date) }
$script:ViewSlots = @(); Reset-TtState
function Add-DemoDay([datetime]$d) {
    $k = $d.ToString('yyyy-MM-dd'); $script:Last.Blocks = @($script:Last.Blocks) + @($blocks | Where-Object { $_.Start.Date -eq $d }); $script:Last.Done[$k] = $true
    $script:ViewSlots = @(Find-Slots $start (($end - $start).Days + 1) ([timespan]::FromMinutes(60)) @($script:Last.Blocks) $cfg)
    Update-Timetable 60 0
}
if ($OutDir) {
    New-Item -ItemType Directory -Force $OutDir | Out-Null
    Add-Type -ErrorAction SilentlyContinue 'using System; using System.Runtime.InteropServices; public class TtDemoWin { [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c); }'
    $form.StartPosition = 'Manual'; $form.Location = New-Object System.Drawing.Point(-4000, -4000); $form.ShowInTaskbar = $false
    [void][TtDemoWin]::ShowWindow($form.Handle, 4)   # SW_SHOWNOACTIVATE: no focus change
    $sTag = if ($Scale -gt 0) { $Scale } else { $script:TtS }
    $save = { param($name) [System.Windows.Forms.Application]::DoEvents(); $bm = New-Object System.Drawing.Bitmap $form.ClientSize.Width, $form.ClientSize.Height
        $form.DrawToBitmap($bm, (New-Object System.Drawing.Rectangle 0, 0, $bm.Width, $bm.Height)); $bm.Save((Join-Path $OutDir "$name`_s$sTag.png")); $bm.Dispose() }
    Update-Timetable 60 0 -Full; & $save 'tt_step0'
    $n = 1; foreach ($d in $days) { Add-DemoDay $d; & $save "tt_step$n"; $n++ }
    Step-TtWeek -1; & $save 'tt_prev'
    Step-TtWeek 1; & $save 'tt_next'
    $form.Dispose(); Remove-TtGdi $script:TtGdi; $script:Last = $null
} else {
    $script:DemoI = 0
    $timer = New-Object System.Windows.Forms.Timer; $timer.Interval = 1000
    $timer.Add_Tick({ if ($script:DemoI -lt $days.Count) { Add-DemoDay $days[$script:DemoI]; $script:DemoI++ } else { $timer.Stop() } })
    $form.Add_Shown({ Update-Timetable 60 0 -Full; $timer.Start() })
    $form.Add_FormClosed({ $timer.Dispose(); $script:Last = $null; Remove-TtGdi $script:TtGdi })
    [void]$form.ShowDialog()
}

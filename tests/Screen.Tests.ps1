# Screen/range logic tests (synthetic; no EMR access).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\ScreenReader.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }
$cfg = Import-SlotConfig $root
T 'default-offset-28' $cfg.OffsetDays 28
T 'workdays-5' $cfg.Workdays 5
T 'mon-to-fri' (Get-RangeEnd ([datetime]'2026-12-07') $cfg).ToString('MM-dd') '12-11'
T 'thu-to-wed' (Get-RangeEnd ([datetime]'2026-12-10') $cfg).ToString('MM-dd') '12-16'
T 'sat-start' (Get-RangeEnd ([datetime]'2026-12-12') $cfg).ToString('MM-dd') '12-18'
function W($t, $x, $y) { [pscustomobject]@{ Text = $t; X = $x; Y = $y; H = 12; W = 30 } }
$w = @((W '13:30' 5 10), (W '14:00' 45 10), (W '14:' 5 40), (W '00' 30 40), (W '15:' 45 40), (W '00' 70 40), (W '16;00' 5 70), (W '17:00' 45 70))
$r = @(ConvertFrom-OcrTimeWords $w)
T 'ocr-rows' ($r | ForEach-Object { "$($_.Start)-$($_.End)" }) @('13:30-14:00', '14:00-15:00', '16:00-17:00')
function TP($s, $e) { [pscustomobject]@{ Start = $s; End = $e } }
T 'pass-plausible' @((Test-OcrPassPlausible @((TP '09:30' '10:00'))), (Test-OcrPassPlausible @((TP '09:30' '00:00'))), (Test-OcrPassPlausible @()), (Test-OcrPassPlausible @((TP '10:00' '10:30'), (TP '09:00' '09:30'))), (Test-OcrPassPlausible @((TP '09:32' '10:00')))) @($true, $false, $false, $false, $false)
T 'ocr-ignores-noise' @(ConvertFrom-OcrTimeWords @((W '010-1234-5678' 5 10), (W '70세' 5 40))).Count 0
# --- extra columns (patient name / number / plan / memo); phone columns must never be read ---
function HW($t, $x, $w) { [pscustomobject]@{ Text = $t; X = $x; Y = 78; W = $w; H = 14 } }
$hdr = @((HW '환자명' 50 36), (HW '환자번호' 114 48), (HW '시작' 186 24), (HW '종료' 224 24), (HW '전화번호' 280 48), (HW '보호자' 360 36), (HW '보호자' 402 36), (HW '치료계획' 730 48), (HW '참고사항' 850 48), (HW '접수' 984 24))
$g = Get-GridColumnRanges $hdr 174 260 1200
T 'col-name' $g.Name @(10, 100); T 'col-ptno' $g.PtNo @(100, 174); T 'col-plan' $g.Plan @(584, 814); T 'col-memo' $g.Memo @(814, 941); T 'col-phone' $g.Phone @(264, 584)
T 'col-left-of-time' ($g.PtNo[1] -lt 186) $true; T 'col-plan-right-of-guardian' ($g.Plan[0] -ge 438) $true
$g2 = Get-GridColumnRanges @($hdr | Where-Object { $_.Text -ne '참고사항' }) 174 260 1200
T 'col-missing-memo' @(($null -eq $g2.Memo), ($g2.Plan -join '-')) @($true, '584-881')
$g3 = Get-GridColumnRanges @($hdr | Where-Object { $_.Text -notmatch '전화|보호자' }) 174 260 1200
T 'col-nophone' @(($null -eq $g3.Plan), ($null -eq $g3.Memo), ($null -ne $g3.Name)) @($true, $true, $true)
$g4 = Get-GridColumnRanges @(@($hdr | Where-Object { $_.Text -ne '치료계획' }) + (HW '치료' 730 24) + (HW '계획' 756 22)) 174 260 1200
T 'col-split-header' $g4.Plan @(584, 814)
$g5 = Get-GridColumnRanges @(@($hdr | Where-Object { $_.Text -ne '치료계획' }) + (HW '치료계획' 300 48)) 174 260 1200
T 'col-plan-misorder' ($null -eq $g5.Plan) $true
# header words exactly as the live EMR title line was misread at 1x (2026-12-07): column titles only, no patient data
$live = @((HW '환자텸' 51 36), (HW '환자련호' 115 48), (HW '시작' 187 22), (HW '종료' 225 22), (HW '전' 281 10), (HW '하련' 294 20), (HW '호' 318 10), (HW '보호자' 360 34), (HW '전하련' 403 30), (HW '호' 440 10), (HW '진료과' 467 34), (HW '만나대' 527 34), (HW '진' 587 10), (HW '료므」' 600 30), (HW '보' 647 10), (HW '조모」' 660 30), (HW '치료계횣' 731 48), (HW '참고' 851 22), (HW '사할' 876 22))
$g6 = Get-GridColumnRanges $live 175 259 3186
T 'col-live-name-ptno' @(($null -ne $g6.Name), ($null -ne $g6.PtNo)) @($true, $true)
T 'col-live-phone-covers-tel' @(($g6.Phone[0] -le 281), ($g6.Phone[1] -ge 450)) @($true, $true)
T 'col-live-plan-memo' @(($null -ne $g6.Plan), ($null -ne $g6.Memo), ($g6.Plan[0] -ge $g6.Phone[1])) @($true, $true, $true)
T 'col-live-memo-bounded' ($g6.Memo[1] -le 1200) $true   # last column stops near its title, not at the window edge
function OW($t, $x, $y) { [pscustomobject]@{ Text = $t; X = $x; Y = $y; W = 30; H = 14 } }
$rr = @([pscustomobject]@{ Start = [timespan]'09:00'; End = [timespan]'09:30'; Y = 110 })
$rg = @{ Name = @(0, 100); PtNo = @(100, 174); Plan = @(584, 814); Memo = @(814, 941) }
$tx = @(ConvertFrom-OcrRowText @((OW 'ZZ테스트' 20 103), (OW '99887766' 110 103), (OW '연락' 600 103), (OW '010-1234-5678' 620 103), (OW '01012345678' 830 103)) $rr $rg 22)
T 'row-phone-scrubbed' @($tx[0].Plan, $tx[0].Memo) @('연락', '')
function OW($t, $x, $y) { [pscustomobject]@{ Text = $t; X = $x; Y = $y; W = 30; H = 14 } }
$rows = @(110, 132, 154 | ForEach-Object { [pscustomobject]@{ Start = [timespan]'09:00'; End = [timespan]'09:30'; Y = $_ } })
$ow = @((OW 'ZZ테스트' 52 103), (OW '99887766' 116 103), (OW '크라운' 600 103), (OW '셋팅' 640 103), (OW 'A2' 820 103),
        (OW 'ZZ둘째' 52 125), (OW '12a4' 116 125), (OW '1234567' 116 147), (OW '검진' 600 147), (OW '010-1111-2222' 290 147), (OW '주의' 820 138))
$rt = @(ConvertFrom-OcrRowText $ow $rows $g 22)
T 'row-1' @($rt[0].Name, $rt[0].PtNo, $rt[0].Plan, $rt[0].Memo) @('ZZ테스트', '99887766', '크라운 셋팅', 'A2')
T 'row-2' @($rt[1].Name, $rt[1].PtNo, $rt[1].Plan, $rt[1].Memo) @('ZZ둘째', '(판독 불가)', '', '')
T 'row-3' @($rt[2].Name, $rt[2].PtNo, $rt[2].Plan, $rt[2].Memo) @('(판독 불가)', '1234567', '검진', '주의')
T 'row-no-phone' (($rt | ForEach-Object { "$($_.Name)$($_.PtNo)$($_.Plan)$($_.Memo)" }) -join '' -match '010') $false
T 'row-missing-col' (@(ConvertFrom-OcrRowText $ow $rows $g2 22) | ForEach-Object Memo) @('(판독 불가)', '(판독 불가)', '(판독 불가)')
# real OCR on a synthetic grid bitmap (fake names only)
function New-FakeGrid {
    $bmp = New-Object System.Drawing.Bitmap 1100, 400; $gr = [System.Drawing.Graphics]::FromImage($bmp); $gr.Clear([System.Drawing.Color]::White)
    $f = New-Object System.Drawing.Font('Malgun Gothic', 10); $br = [System.Drawing.Brushes]::Black
    foreach ($h in @(@('환자명', 50), @('환자번호', 114), @('시작', 186), @('종료', 236), @('전화번호', 290), @('보호자', 360), @('보호자', 402), @('치료계획', 730), @('참고사항', 850), @('접수', 984))) { $gr.DrawString($h[0], $f, $br, $h[1], 78) }
    $data = @(@('ZZ테스트', '99887766', '09:00', '09:30', '010-1111-2222', '크라운 셋팅', 'A2'), @('ZZ민수', '55667788', '10:00', '10:40', '010-3333-4444', '검진', ''), @('ZZ지영', '11223344', '10:00', '11:00', '010-5555-6666', '임플란트 상담', '주의'))
    $xs = 50, 114, 186, 236, 290, 730, 850
    $ft = New-Object System.Drawing.Font('Tahoma', 10)   # times: a font whose colon OCR reads reliably (Malgun 10pt colon is read as a dot or dropped)
    for ($i = 0; $i -lt 3; $i++) { for ($c = 0; $c -lt 7; $c++) { $gr.DrawString($data[$i][$c], $(if ($c -in 2, 3) { $ft } else { $f }), $br, $xs[$c], 104 + 26 * $i) } }; $ft.Dispose()
    $gr.Dispose(); $f.Dispose(); , $bmp
}
$bmp = New-FakeGrid
try { $res = Read-DailyTimes $bmp; $tx = Read-DailyRowText $bmp $res } finally { $bmp.Dispose() }
T 'grid-times' ($res.Rows | ForEach-Object { "$($_.Start)-$($_.End)" }) @('09:00:00-09:30:00', '10:00:00-10:40:00', '10:00:00-11:00:00')
T 'grid-names' ($tx.Rows | ForEach-Object { $_.Name -like 'ZZ*' }) @($true, $true, $true); T 'grid-name-row1' $tx.Rows[0].Name 'ZZ테스트'
T 'grid-ptno' ($tx.Rows | ForEach-Object PtNo) @('99887766', '55667788', '11223344')
T 'grid-plan-row3' $tx.Rows[2].Plan '임플란트 상담'
T 'grid-no-phone' ((($tx.Rows | ForEach-Object { "$($_.Name)$($_.PtNo)$($_.Plan)$($_.Memo)" }) -join '') -match '010|1111|3333|5555') $false
$tiny = New-Object System.Drawing.Bitmap 300, 200
$bad = [pscustomobject]@{ Rows = @($res.Rows); Header = @(); TimeX0 = 174; TimeX1 = 260; Y0 = 96; HeaderH = 14 }
try { $bt = Read-DailyRowText $tiny $bad; $thrown = $false } catch { $thrown = $true } finally { $tiny.Dispose() }
T 'rowtext-never-throws' @($thrown, $bt.Unread, ($bt.Rows | ForEach-Object Name | Select-Object -Unique)) @($false, 3, '(판독 불가)')
# grid lines: a text column's crop starts at the line left of its title, not at the midpoint between titles (live 2026-12-08: first letter was cut)
$lb = New-Object System.Drawing.Bitmap 1200, 300; $lg = [System.Drawing.Graphics]::FromImage($lb); $lg.Clear([System.Drawing.Color]::White)
foreach ($lx in 170, 262, 460, 700, 820, 960) { $lg.DrawLine([System.Drawing.Pens]::Gray, $lx, 90, $lx, 250) }; $lg.Dispose()
$gl = Get-GridColumnRanges $hdr 174 260 1200; $gl.Titles.Plan = @(730, 778); $gl.Titles.Memo = @(850, 898)
$gl = Set-GridColumnEdges $gl $lb 96 250 174
T 'edge-plan-from-line' $gl.Plan @(701, 820); T 'edge-memo-from-line' $gl.Memo @(821, 960)
$gp = Get-GridColumnRanges $hdr 174 260 1200; $gp.Titles.Plan = @(730, 778); $gp.Phone = @(264, 710)
$gp = Set-GridColumnEdges $gp $lb 96 250 174; T 'edge-never-into-phone' $gp.Plan[0] 584
$lb.Dispose()
T 'row-lone-bar-dropped' (@(ConvertFrom-OcrRowText @((OW '|' 590 103), (OW '인상채득' 620 103)) $rr $rg 22)[0].Plan) '인상채득'
# plan words as the live EMR showed them misread (2026-12-08); correct text must stay as it is
T 'plan-fix-live' @(@('FI ipper OeI ivery', '| i pper i mpress ion', 'I i pper Check- IJP', 'I ipper Oel ivery', '| | pper | mpress lCjn', 'Permanent Setting', 'Upper Impression', 'Lower Delivery', '6개월 체크', 'lower') | ForEach-Object { Repair-PlanOcrText $_ }) @('Fl Upper Delivery', 'Upper Impression', 'Upper Check-up', 'Upper Delivery', 'Upper Impression', 'Permanent Setting', 'Upper Impression', 'Lower Delivery', '6개월 체크', 'Lower')
T 'plan-fix-live2' @(@('0enture Check-up', 'Temporary Sett ng', 'Treatment PIan 출정', 'SpI int Check & 조정', 'Border MoIding & Fu', 'Wa〉〈 Denture Try-in', 'Wax Denture Try-in', 'Spl int Delivery', 'Oenture repai r', '임풀란트제거', '임시 치마 제작', 'Setting', 'FI Upper Check-up', 'Border Molding & FI') | ForEach-Object { Repair-PlanOcrText $_ }) @('Denture Check-up', 'Temporary Setting', 'Treatment Plan 출정', 'Splint Check & 조정', 'Border Molding & Fu', 'Wax Denture Try-in', 'Wax Denture Try-in', 'Splint Delivery', 'Denture repair', '임플란트제거', '임시치아 제작', 'Setting', 'Fl Upper Check-up', 'Border Molding & FI')
$sb = @((New-Busy ([datetime]'2027-01-04 09:00') ([datetime]'2027-01-04 09:30') 'appt' -Name 'A' -PtNo '(판독 불가)'), (New-Busy ([datetime]'2027-01-04 10:00') ([datetime]'2027-01-04 10:30') 'appt' -Name 'B' -PtNo '12345678'), (New-Busy ([datetime]'2027-01-04 13:30') ([datetime]'2027-01-04 18:00') 'session'))
T 'text-stats' @((Get-TextReadStats $sb).Rows, (Get-TextReadStats $sb).Unread) @(2, 1)
# 진료과 column (IM / PR) is read as its own column
T 'col-live-dept' @(($null -ne $g6.Dept), ($g6.Dept[0] -ge $g6.Phone[1] - 5), ($g6.Dept[1] -le 527)) @($true, $true, $true)
$gd = @{ Name = @(0, 100); PtNo = @(100, 174); Dept = @(450, 520); Plan = @(584, 814); Memo = @(814, 941) }
$dr = @(ConvertFrom-OcrRowText @((OW 'ZZ테스트' 20 103), (OW '99887766' 110 103), (OW 'IM' 470 103), (OW '크라운' 600 103), (OW 'ZZ둘째' 20 125), (OW '12345678' 110 125), (OW 'PR' 470 125)) @($rows[0], $rows[1]) $gd 22)
T 'row-dept' @($dr[0].Dept, $dr[1].Dept) @('IM', 'PR')
T 'row-dept-others-intact' @($dr[0].Name, $dr[0].PtNo, $dr[0].Plan) @('ZZ테스트', '99887766', '크라운')
T 'row-dept-missing-col' (@(ConvertFrom-OcrRowText @((OW 'ZZ테스트' 20 103)) @($rows[0]) @{ Name = @(0, 100); PtNo = @(100, 174) } 22)[0].Dept) ''
# the Korean OCR reads "PR" but never the Latin "IM" cell: judged by ink in the cell (Ink = one bool per row), not by an empty name/cell alone
$de = @(ConvertFrom-OcrRowText @((OW 'ZZ테스트' 20 103), (OW '99887766' 110 103), (OW 'ZZ둘째' 20 125), (OW '12345678' 110 125), (OW 'PR' 470 125)) @($rows[0], $rows[1], $rows[2]) $gd 22 @($true, $true, $true))
T 'row-dept-ink-is-im' @($de[0].Dept, $de[1].Dept) @('IM', 'PR')
T 'row-dept-ink-unread-row' $de[2].Dept ''
$dn = @(ConvertFrom-OcrRowText @((OW 'ZZ테스트' 20 103), (OW '99887766' 110 103)) @($rows[0]) $gd 22 @($false))
T 'row-dept-no-ink-unknown' $dn[0].Dept ''
$dn2 = @(ConvertFrom-OcrRowText @((OW 'ZZ테스트' 20 103), (OW '99887766' 110 103)) @($rows[0]) $gd 22)
T 'row-dept-no-ink-info-unknown' $dn2[0].Dept ''
$dj = @(ConvertFrom-OcrRowText @((OW 'ZZ테스트' 20 103), (OW 'IN' 470 103), (OW 'ZZ둘째' 20 125), (OW 'P R.' 470 125), (OW 'ZZ셋째' 20 147), (OW '가' 470 147)) @($rows[0], $rows[1], $rows[2]) $gd 22 @($false, $false, $false))
T 'row-dept-junk-is-im-pr-punct' @($dj[0].Dept, $dj[1].Dept, $dj[2].Dept) @('IM', 'PR', 'IM')
# header title misreads of 진료과 still give a Dept column
$hd = @(@($live | Where-Object { $_.Text -ne '진료과' }) + (HW '친료과' 467 34))
T 'col-dept-misread-title' ($null -ne (Get-GridColumnRanges $hd 175 259 3186).Dept) $true
T 'col-plan-not-dept' @(($g6.Dept[1] -le 527), ($g6.Plan[0] -ge $g6.Phone[1])) @($true, $true)
if ($script:fail -eq 0) { Write-Host "ALL $($script:n) SCREEN CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }
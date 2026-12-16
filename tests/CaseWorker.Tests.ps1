# Case tally worker tests: runspace OCR, queue, EMR lock (synthetic; no EMR access). Run with -STA.
$root = Split-Path $PSScriptRoot -Parent
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1'); . (Join-Path $root 'io\EmrAutomation.ps1'); . (Join-Path $root 'io\ScreenReader.ps1'); . (Join-Path $root 'io\EmrLock.ps1')
$ErrorActionPreference = 'Stop'
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) { $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ','); if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red } }

# copy of Screen.Tests.ps1 New-FakeGrid (fake names only)
function New-FakeGrid {
    $bmp = New-Object System.Drawing.Bitmap 1100, 400; $gr = [System.Drawing.Graphics]::FromImage($bmp); $gr.Clear([System.Drawing.Color]::White)
    $f = New-Object System.Drawing.Font('Malgun Gothic', 10); $br = [System.Drawing.Brushes]::Black
    foreach ($h in @(@('환자명', 50), @('환자번호', 114), @('시작', 186), @('종료', 236), @('전화번호', 290), @('보호자', 360), @('보호자', 402), @('치료계획', 730), @('참고사항', 850), @('접수', 984))) { $gr.DrawString($h[0], $f, $br, $h[1], 78) }
    $data = @(@('ZZ테스트', '99887766', '09:00', '09:30', '010-1111-2222', '크라운 셋팅', 'A2'), @('ZZ민수', '55667788', '10:00', '10:40', '010-3333-4444', '검진', ''), @('ZZ지영', '11223344', '10:00', '11:00', '010-5555-6666', '임플란트 상담', '주의'))
    $xs = 50, 114, 186, 236, 290, 730, 850
    $ft = New-Object System.Drawing.Font('Tahoma', 10)
    for ($i = 0; $i -lt 3; $i++) { for ($c = 0; $c -lt 7; $c++) { $gr.DrawString($data[$i][$c], $(if ($c -in 2, 3) { $ft } else { $f }), $br, $xs[$c], 104 + 26 * $i) } }; $ft.Dispose()
    $gr.Dispose(); $f.Dispose(); , $bmp
}

$bmp = New-FakeGrid; try { $ui = Read-DailyTimes $bmp; $uiTx = Read-DailyRowText $bmp $ui } finally { $bmp.Dispose() }
$rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
$ps = [powershell]::Create(); $ps.Runspace = $rs
[void]$ps.AddScript({ param($root, $gridSrc) Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
  foreach ($f in 'core\Core.ps1','io\Config.ps1','io\EmrAutomation.ps1','io\ScreenReader.ps1') { . (Join-Path $root $f) }
  . ([scriptblock]::Create($gridSrc)); $b = New-FakeGrid; try { $r = Read-DailyTimes $b; $x = Read-DailyRowText $b $r } finally { $b.Dispose() }
  [pscustomobject]@{ Times = @($r.Rows | ForEach-Object { "$($_.Start)-$($_.End)" }); PtNo = @($x.Rows | ForEach-Object PtNo); Apt = [Threading.Thread]::CurrentThread.ApartmentState.ToString() } }).AddArgument($root).AddArgument("function New-FakeGrid {${function:New-FakeGrid}}")
$out = $ps.Invoke(); if ($ps.Streams.Error.Count) { Write-Host "runspace error: $($ps.Streams.Error[0])" -ForegroundColor Red }; $ps.Dispose()
T 'rs-sta' $out[0].Apt 'STA'
T 'rs-ocr-times' $out[0].Times @($ui.Rows | ForEach-Object { "$($_.Start)-$($_.End)" })
T 'rs-ocr-ptno' $out[0].PtNo @('99887766', '55667788', '11223344')
$sync = [hashtable]::Synchronized(@{ Events = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]' })
$ps2 = [powershell]::Create(); $ps2.Runspace = $rs; [void]$ps2.AddScript({ param($s) $s.Events.Enqueue(@{ Type = 'day'; Rows = 2 }) }).AddArgument($sync); [void]$ps2.Invoke(); $ps2.Dispose()
$ev = $null; T 'rs-queue' @($sync.Events.TryDequeue([ref]$ev), $ev.Type, $ev.Rows) @($true, 'day', 2)
$nm = 'Local\nextchair-test-' + [guid]::NewGuid().ToString('N')
$ps3 = [powershell]::Create(); $ps3.Runspace = $rs; [void]$ps3.AddScript({ param($root, $nm) . (Join-Path $root 'io\EmrLock.ps1'); Enter-EmrLock 0 $nm }).AddArgument($root).AddArgument($nm)
T 'lock-other-thread-holds' $ps3.Invoke()[0] $true; $ps3.Dispose()
T 'lock-blocked' (Enter-EmrLock 200 $nm) $false
$ps4 = [powershell]::Create(); $ps4.Runspace = $rs; [void]$ps4.AddScript({ param($nm) Exit-EmrLock $nm }).AddArgument($nm); [void]$ps4.Invoke(); $ps4.Dispose()
T 'lock-after-release' (Enter-EmrLock 200 $nm) $true; T 'lock-no-reentry' (Enter-EmrLock 0 $nm) $false; Exit-EmrLock $nm
$ps5 = [powershell]::Create(); $ps5.Runspace = $rs; [void]$ps5.AddScript({ param($root, $nm) . (Join-Path $root 'io\EmrLock.ps1'); [void](Enter-EmrLock 0 $nm) }).AddArgument($root).AddArgument($nm); [void]$ps5.Invoke(); $ps5.Dispose(); $rs.Close(); $rs.Dispose()
T 'lock-abandoned-taken' (Enter-EmrLock 2000 $nm) $true; Exit-EmrLock $nm

# worker hosting: the real loop in a background runspace, with a fake day reader (no EMR)
. (Join-Path $root 'io\CaseWorker.ps1')
$tmpDir = Join-Path $env:TEMP ('caseworker_' + [guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory -Path $tmpDir)
$tmpData = Join-Path $tmpDir 'root'; $fakeFile = Join-Path $tmpDir 'fakes.ps1'
[IO.File]::WriteAllText($fakeFile, @'
function Read-CaseDay($Cfg, $Day, $Session) { Start-Sleep -Milliseconds 300; $Session.Captured = $true; $Sync.Seen = "$($Cfg.DoctorName)|$($Cfg.CaseTally.startDate)|$($Day.ToString('yyyy-MM-dd') -ge '2026-03-02')"
  [pscustomobject]@{ Blocks = @(New-Busy ($Day.AddHours(9)) ($Day.AddHours(9.5)) 'appt' -Name 'ZZ테스트' -PtNo '99887766' -Plan 'cr prep'); Empty = $false } }
function Restore-CaseSession($Cfg, $Session) { $Session.Captured = $false }
function Get-EmrProcess($Cfg) { [pscustomobject]@{ Id = 1 } }
function Test-EmrLocked($Cfg) { $false }
function Start-AgentCursor($Cfg, $Session, $EmrHwnd) { }
function Stop-AgentCursor { }
'@, (New-Object Text.UTF8Encoding $true))
$sync = New-CaseSync $tmpData 'ZZ의사' '2026-03-02'; $sync.PauseSeconds = 0
T 'sync-shape' @($sync.Stop, $sync.Yield, $sync.Running, $sync.Root, $sync.Doctor, ($sync.Events -is [System.Collections.Concurrent.ConcurrentQueue[object]])) @($false, $false, $false, $tmpData, 'ZZ의사', $true)
$w = Start-CaseWorker $root $sync @($fakeFile)
T 'worker-running' $sync.Running $true
$deadline = (Get-Date).AddSeconds(30); $days = 0; $kept = New-Object System.Collections.ArrayList
while ((Get-Date) -lt $deadline -and $days -lt 2) { $ev = $null; while ($sync.Events.TryDequeue([ref]$ev)) { [void]$kept.Add($ev); if ($ev.Type -eq 'day') { $days++ } }; Start-Sleep -Milliseconds 100 }
T 'worker-days' ($days -ge 2) $true
T 'worker-uses-chosen-resident' $sync.Seen 'ZZ의사|2026-03-02|True'   # the resident picked in the tab and that resident's start date
T 'worker-stop' (Stop-CaseWorker $w $sync 30000) $true
$last = $null; $ev = $null; while ($sync.Events.TryDequeue([ref]$ev)) { [void]$kept.Add($ev); $last = $ev }
T 'worker-ended' @($last.Type, $last.Reason, $sync.Running) @('ended', 'off', $false)
T 'worker-disposed' $w.Runspace.RunspaceStateInfo.State.ToString() 'Closed'
T 'worker-lock-released' (Enter-EmrLock 0) $true; Exit-EmrLock
T 'worker-ui-thread-free' ([Threading.Thread]::CurrentThread.ApartmentState.ToString()) 'STA'
T 'worker-no-error-events' @($kept | Where-Object { $_.Type -eq 'log' -and $_.Text -match 'error|crash' }).Count 0
$bad = [pscustomobject]@{ Handle = $null }; T 'stop-null-worker' (Stop-CaseWorker $null $sync 100) $true
Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

if ($script:fail -eq 0) { Write-Host "ALL $($script:n) CASE WORKER CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

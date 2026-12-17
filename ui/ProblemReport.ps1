# Problem report: what the user sends to the developer when something fails. Nothing is sent automatically.
function Get-LastProblemLines($LogLines, [int]$Max = 3) {
    $hits = @(@($LogLines) | Where-Object { $_ -and ("$_" -match '\b(emr-fail|file-error|parse-error|case-view-fail)\b|update[^\r\n]*fail') })
    if ($hits.Count -gt $Max) { $hits = @($hits | Select-Object -Last $Max) }
    $hits
}
function Format-ProblemSummary([string]$Version, [string]$Os, [datetime]$When, $LastLines, [string]$ZipName = '') {
    $l = @($LastLines)
    $err = if ($l.Count) { "최근 오류: " + ($l -join ' / ') } else { '최근 오류 기록 없음' }
    $t = "[넥스트체어 문제 보고] 버전 $Version / $Os / $($When.ToString('yyyy-MM-dd HH:mm'))`r`n$err"
    if ($ZipName) { $t += "`r`n진단 파일 $ZipName 을 따로 보냅니다." }
    $t
}
# Dialog: preview of what goes into the file, then [바탕화면에 저장] [요약 복사] [폴더 열기] [닫기].
# $OnSave returns the saved file path; $OnOpen opens the folder that holds it.
function Show-ProblemReportDialog($Owner, [string]$Preview, [scriptblock]$GetSummary, [scriptblock]$OnSave, [scriptblock]$OnOpen, [string]$SendJson = '', [scriptblock]$OnSend = $null) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = '문제 보고'; $dlg.StartPosition = 'CenterParent'; $dlg.ClientSize = New-Object System.Drawing.Size(640, 470)
    $dlg.Font = New-Object System.Drawing.Font('Malgun Gothic', 10); $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $lbl = New-Object System.Windows.Forms.Label; $lbl.SetBounds(12, 10, 616, 66)
    $lbl.Text = "아래 내용이 진단 파일에 들어갑니다. 화면 사진과 케이스 기록 파일은 들어가지 않습니다.`r`n프로그램은 누르기 전에는 아무것도 보내지 않습니다. [개발자에게 전송]은 오류 종류만 보내고, 파일은 [바탕화면에 저장] 후 직접 보내 주세요."
    $box = New-Object System.Windows.Forms.TextBox; $box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Vertical'; $box.SetBounds(12, 80, 616, 330)
    $box.Font = New-Object System.Drawing.Font('Consolas', 9); $box.Text = $Preview
    $msg = New-Object System.Windows.Forms.Label; $msg.SetBounds(12, 416, 616, 22); $msg.ForeColor = [System.Drawing.Color]::DarkGreen
    $mk = { param($text, $x) $b = New-Object System.Windows.Forms.Button; $b.Text = $text; $b.SetBounds($x, 436, 120, 28); $b }
    $bSave = & $mk '바탕화면에 저장' 12; $bCopy = & $mk '요약 복사' 136; $bOpen = & $mk '폴더 열기' 260; $bSend = & $mk '개발자에게 전송' 384; $bClose = & $mk '닫기' 508
    $bSend.Enabled = [bool]$OnSend
    $bOpen.Enabled = $false
    $dlg.Add_Shown({ $box.Select(0, 0) }.GetNewClosure())
    $state = @{ Zip = '' }
    $bSave.Add_Click({ try { $state.Zip = & $OnSave; $bOpen.Enabled = $true; $msg.ForeColor = [System.Drawing.Color]::DarkGreen; $msg.Text = "저장했습니다: $(Split-Path $state.Zip -Leaf)" } catch { $msg.ForeColor = [System.Drawing.Color]::Firebrick; $msg.Text = "저장 실패: $($_.Exception.Message)" } }.GetNewClosure())
    $bCopy.Add_Click({ try { [System.Windows.Forms.Clipboard]::SetText((& $GetSummary $(if ($state.Zip) { Split-Path $state.Zip -Leaf } else { '' }))); $msg.ForeColor = [System.Drawing.Color]::DarkGreen; $msg.Text = '요약을 복사했습니다. 메신저나 메일에 붙여 넣으세요.' } catch { $msg.ForeColor = [System.Drawing.Color]::Firebrick; $msg.Text = '복사하지 못했습니다.' } }.GetNewClosure())
    $bOpen.Add_Click({ try { & $OnOpen $state.Zip } catch {} }.GetNewClosure())
    $bSend.Add_Click({
        $ask = [System.Windows.Forms.MessageBox]::Show($dlg, "아래 내용만 개발자에게 전송합니다. 환자 정보·화면·오류 메시지는 들어가지 않습니다.`r`n`r`n$SendJson`r`n`r`n전송할까요?", '개발자에게 전송', 'YesNo', 'Question')
        if ($ask -ne 'Yes') { return }
        try { [void](& $OnSend $SendJson); $bSend.Enabled = $false; $msg.ForeColor = [System.Drawing.Color]::DarkGreen; $msg.Text = '전송했습니다. 감사합니다.' }
        catch { $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch {}; $msg.ForeColor = [System.Drawing.Color]::Firebrick; $msg.Text = (Get-ReportFailText $code) }
    }.GetNewClosure())
    if (-not $OnSend) { $tip = New-Object System.Windows.Forms.ToolTip; $tip.SetToolTip($bSend, '전송 주소가 설정되지 않았습니다. 파일 저장 방식을 쓰세요.') }
    $bClose.Add_Click({ $dlg.Close() }.GetNewClosure()); $dlg.CancelButton = $bClose
    foreach ($c in @($lbl, $box, $msg, $bSave, $bCopy, $bOpen, $bSend, $bClose)) { $dlg.Controls.Add($c) }
    [void]$dlg.ShowDialog($Owner); $dlg.Dispose()
}

# ---- optional automatic report (opt-in, program errors only) ----
# Only whitelisted fields leave the PC: time, kind, stage, exception TYPE name. Never an exception message, never screen text.
function ConvertTo-ReportItems($LogLines, [int]$Max = 5) {
    $items = New-Object System.Collections.ArrayList
    foreach ($l in @($LogLines)) {
        $m = [regex]::Match("$l", '^(?<t>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)\s+(?<k>emr-fail|file-error|parse-error|case-view-fail)\b(?<rest>.*)$')
        if (-not $m.Success) { continue }
        $rest = $m.Groups['rest'].Value
        $stage = ''; $sm = [regex]::Match($rest, '^\s+stage=([A-Za-z0-9_-]{1,30})(?=\s|$)'); if ($sm.Success) { $stage = $sm.Groups[1].Value }
        $type = ''; $tm = [regex]::Match($rest, '^\s+([A-Za-z]{3,40}(?:Exception|Error))\s*$'); if ($tm.Success) { $type = $tm.Groups[1].Value }
        [void]$items.Add([pscustomobject]@{ time = $m.Groups['t'].Value; kind = $m.Groups['k'].Value; stage = $stage; type = $type })
    }
    $a = @($items); if ($a.Count -gt $Max) { $a = @($a | Select-Object -Last $Max) }
    $a
}
function New-ErrorReportJson([string]$Version, [string]$Os, [datetime]$When, $Items) {
    $v = if ($Version -match '^[0-9][0-9A-Za-z.\-]{0,15}$') { $Version } else { 'unknown' }
    $o = if ($Os -match '^[A-Za-z0-9 ._()\-]{1,60}$') { $Os } else { 'unknown' }
    $arr = @(@($Items) | Where-Object { $_ } | ForEach-Object { [ordered]@{ time = "$($_.time)"; kind = "$($_.kind)"; stage = "$($_.stage)"; type = "$($_.type)" } })
    ConvertTo-Json -InputObject ([ordered]@{ v = $v; os = $o; t = $When.ToString('s'); items = $arr }) -Depth 4 -Compress
}
function Test-ReportEndpoint([string]$Url) { [bool]($Url -match '^https://[A-Za-z0-9.\-]+(:\d+)?(/[A-Za-z0-9._~/\-]*)?$') }
function Send-ErrorReport([string]$Endpoint, [string]$Json) {
    if (-not (Test-ReportEndpoint $Endpoint)) { throw 'no endpoint' }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    [void](Invoke-RestMethod -Uri $Endpoint -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($Json)) -ContentType 'application/json; charset=utf-8' -TimeoutSec 10 -UseBasicParsing)
    $true
}

# one safe line per item (used for the copy-to-messenger summary: never the raw log line, which may carry an exception message)
function Format-ReportItemLine($Item) {
    $s = "$($Item.time) $($Item.kind)"
    if ("$($Item.stage)") { $s += " stage=$($Item.stage)" }
    if ("$($Item.type)") { $s += " $($Item.type)" }
    $s
}
function Get-ReportFailText([int]$Code) {
    if ($Code -ge 400 -and $Code -lt 500) { return '서버가 보고를 거부했습니다(형식 또는 횟수 제한). [바탕화면에 저장]으로 파일을 보내 주세요.' }
    '전송하지 못했습니다. 인터넷이나 병원 방화벽 때문일 수 있습니다. [바탕화면에 저장]으로 파일을 보내 주세요.'
}

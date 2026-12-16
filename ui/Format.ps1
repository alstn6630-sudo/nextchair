# Format.ps1 - turns Find-Slots output into display text.
# $Blocks: the day's busy blocks ($script:Last.Blocks). Appointments (Kind appt) are listed under each day with name and number: this text goes to the clipboard only, never to a log or file.
function Format-SlotApptLine($DayBlocks) {
    $unread = '(판독 불가)'
    $parts = @(@($DayBlocks | Where-Object { $_.Kind -eq 'appt' } | Sort-Object Start, End) | ForEach-Object {
        $nm = if ($_.PSObject.Properties['Name'] -and $_.Name) { [string]$_.Name } else { '' }
        $no = if ($_.PSObject.Properties['PtNo'] -and $_.PtNo -and $_.PtNo -ne $unread) { '(' + $_.PtNo + ')' } else { '' }
        $pl = if ($_.PSObject.Properties['Plan'] -and $_.Plan -and $_.Plan -ne $unread) { [string]$_.Plan } else { '' }
        $who = ($nm + $no); if (-not $who) { $who = '예약' }
        (($_.Start.ToString('HH:mm'), $who, $pl) | Where-Object { $_ }) -join ' '
    })
    if ($parts.Count) { return ('               예약: ' + ($parts -join ' / ')) }
    $null
}

function Format-SlotResult($Result, [int]$Minutes, $Notes = @{}, $Blocks = @()) {
    $ko = [System.Globalization.CultureInfo]::GetCultureInfo('ko-KR')
    $why = @{ weekend = '주말'; holiday = '공휴일'; closed = '휴진'; full = '빈 시간 없음'; filtered = '선택한 반나절에 빈 시간 없음' }
    $lines = New-Object System.Collections.ArrayList
    foreach ($d in @($Result)) {
        $dow = $d.Date.ToString('ddd', $ko); $label = ('{0:yyyy-MM-dd} ({1})' -f $d.Date, $dow)
        $nt = $Notes[$d.Date.ToString('yyyy-MM-dd')]
        if (@($d.Candidates).Count -gt 0) {
            $times = (@($d.Candidates) | ForEach-Object { $_.Start.ToString('HH:mm') }) -join ', '
            $fr = (@($d.Free) | ForEach-Object { $_.Start.ToString('HH:mm') + '-' + $_.End.ToString('HH:mm') }) -join ' / '
            [void]$lines.Add("$label   $times")
            [void]$lines.Add("               (빈 구간 $fr)")
        } else {
            [void]$lines.Add("$label   - $($why[[string]$d.Reason])")
        }
        $ap = Format-SlotApptLine @($Blocks | Where-Object { $_ -and $_.Start.Date -eq $d.Date })
        if ($ap) { [void]$lines.Add($ap) }
        if ($nt) { [void]$lines.Add("               ※ $nt") }
    }
    $hdr = if ($Minutes -ge 60 -and $Minutes % 60 -eq 0) { "$($Minutes / 60)시간" } elseif ($Minutes -gt 60) { "$([math]::Floor($Minutes / 60))시간 $($Minutes % 60)분" } else { "$Minutes`분" }
    "진료 $hdr 기준 시작 가능 시각`r`n" + ('-' * 44) + "`r`n" + ($lines -join "`r`n")
}

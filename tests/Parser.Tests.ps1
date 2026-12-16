# Parser tests with ANONYMIZED, synthetic data (name column holds dummy values; parser must never read it).
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\ExcelParser.ps1')
$ErrorActionPreference = 'Stop'
$map = Import-ColumnMap $root
$script:fail = 0; $script:n = 0
function T([string]$Name, $Actual, $Expected) {
    $script:n++; $a = ($Actual -join ','); $e = ($Expected -join ',')
    if ($a -ne $e) { $script:fail++; Write-Host "FAIL $Name`n  expected: [$e]`n  actual:   [$a]" -ForegroundColor Red }
}
function Show($res) { @($res.Blocks | ForEach-Object { '{0:MM-dd HH:mm}~{1:MM-dd HH:mm}:{2}' -f $_.Start, $_.End, $_.Kind }) }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('slottest_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $tmp | Out-Null
try {
    # 1) HTML-as-xls (common HIS export)
    $html = '<html><body><table><tr><th>예약일</th><th>예약시간</th><th>성명</th><th>구분</th></tr>' +
            '<tr><td>2027-01-04</td><td>09:00~10:00</td><td>DUMMY1</td><td>예약</td></tr>' +
            '<tr><td>2027-01-04</td><td>14:00</td><td>DUMMY2</td><td>예약</td></tr>' +
            '<tr><td>2027-01-05</td><td></td><td>-</td><td>학회</td></tr>' +
            '<tr><td>2027-01-06</td><td>xx</td><td>DUMMY3</td><td>예약</td></tr></table></body></html>'
    $p = Join-Path $tmp 'a.xls'; [IO.File]::WriteAllText($p, $html, [Text.Encoding]::UTF8)
    $res = Read-ScheduleFile $p $map
    T 'html blocks' (Show $res) @('01-04 09:00~01-04 10:00:appt', '01-04 14:00~01-04 14:30:appt', '01-05 00:00~01-06 00:00:closed')
    T 'html skipped' $res.Skipped 1
    # 2) CSV (cp949-free utf8) with separate end column
    $csv = "예약일,시작,종료,이름,구분`n2027-01-07,10:00,11:30,DUMMY,예약`n2027-01-07,오후 3:00,오후 4:00,DUMMY,예약"
    $p = Join-Path $tmp 'b.csv'; [IO.File]::WriteAllText($p, $csv, (New-Object Text.UTF8Encoding($true)))
    $res = Read-ScheduleFile $p $map
    T 'csv blocks' (Show $res) @('01-07 10:00~01-07 11:30:appt', '01-07 15:00~01-07 16:00:appt')
    # 3) real xlsx through Excel COM (skipped if Excel missing)
    $hasExcel = $false; try { $t = New-Object -ComObject Excel.Application; $t.Quit(); $hasExcel = $true } catch {}
    if ($hasExcel) {
        $xl = New-Object -ComObject Excel.Application; $xl.Visible = $false; $xl.DisplayAlerts = $false
        try {
            $wb = $xl.Workbooks.Add(); $ws = $wb.Worksheets.Item(1)
            $ws.Cells.Item(1,1).Value2 = '예약일'; $ws.Cells.Item(1,2).Value2 = '예약시간'; $ws.Cells.Item(1,3).Value2 = '성명'
            $ws.Cells.Item(2,1).Value2 = (Get-Date '2027-01-08').ToOADate(); $ws.Cells.Item(2,2).Value2 = 0.5; $ws.Cells.Item(2,3).Value2 = 'DUMMY'
            $ws.Cells.Item(3,1).Value2 = '2027-01-08'; $ws.Cells.Item(3,2).Value2 = '16:30~17:30'; $ws.Cells.Item(3,3).Value2 = 'DUMMY'
            $px = Join-Path $tmp 'c.xlsx'; $wb.SaveAs($px, 51); $wb.Close($false)
        } finally { $xl.Quit(); [void][Runtime.InteropServices.Marshal]::ReleaseComObject($xl) }
        $res = Read-ScheduleFile $px $map
        T 'xlsx blocks' (Show $res) @('01-08 12:00~01-08 12:30:appt', '01-08 16:30~01-08 17:30:appt')
    } else { Write-Host 'SKIP xlsx (Excel not installed)' -ForegroundColor Yellow }
    # 4) missing columns -> clear error
    $res = ConvertTo-BusyBlocks @(, @('a', 'b')) $map; T 'no-col error' ([bool]$res.Error) $true
    # 5) regression cases from code review
    $ref = [datetime]'2027-01-04'
    # 5a access-time column must not be mistaken for the appointment time; birth-date column ignored
    $rows = @(@('예약일', '접수시간', '예약시간', '생년월일', '성명'), @('2027-01-04', '08:10', '14:00~15:00', '1980-05-05', 'DUMMY'))
    $res = ConvertTo-BusyBlocks $rows $map $ref; T 'col-priority' (Show $res) @('01-04 14:00~01-04 15:00:appt')
    # 5b title row above the real header must not be taken as header
    $rows = @(@('예약 시간표'), @('예약일', '예약시간', '성명'), @('2027-01-05', '10:00~11:00', 'DUMMY'))
    $res = ConvertTo-BusyBlocks $rows $map $ref; T 'title-row' (Show $res) @('01-05 10:00~01-05 11:00:appt')
    # 5c year-less date with weekday
    $rows = @(@('예약일', '예약시간'), @('01/05(화)', '09:00~10:00'))
    $res = ConvertTo-BusyBlocks $rows $map $ref; T 'yearless' (Show $res) @('01-05 09:00~01-05 10:00:appt')
    # 5d pm propagates to the 2nd time
    $rows = @(@('예약일', '예약시간'), @('2027-01-06', '오후 2:00~6:00'), @('2027-01-06', '오후 12:30~1:30'))
    $res = ConvertTo-BusyBlocks $rows $map $ref; T 'pm-range' (Show $res) @('01-06 14:00~01-06 18:00:appt', '01-06 12:30~01-06 13:30:appt')
    # 5e cancelled rows do not block; unreadable majority -> error (never "all free")
    $rows = @(@('예약일', '예약시간', '구분'), @('2027-01-07', '10:00~11:00', '취소'), @('2027-01-07', '11:00~12:00', '예약'))
    $res = ConvertTo-BusyBlocks $rows $map $ref; T 'cancel' (Show $res) @('01-07 11:00~01-07 12:00:appt')
    $rows = @(@('예약일', '예약시간'), @('x', 'y'), @('x', 'y'), @('2027-01-07', '10:00~11:00'))
    $res = ConvertTo-BusyBlocks $rows $map $ref; T 'mostly-bad' ([bool]$res.Error) $true
    # 6) weekly grid export (real EMR format, synthetic content): only MY doctor's cells block, whole hour (longer if booked longer)
    $g = @(
        @('진료시간', '2027-01-04 (월)', '2027-01-05 (화)'),
        @('09시', "30분 (주)가상의사`n환자A ☞ x", "30분 (주)다른의사`n환자B ☞ y"),
        @('09시', '', "00분 (주)가상의사`n환자C ☞ z"),
        @('14시', "90분 (주)가상의사`n환자D ☞ w", ''),
        @('14시', "30분 (주)가상의사`n환자E ☞ 취소", '')
    )
    $gm = [pscustomobject]@{ doctorName = '가상의사'; closedKeywords = @('휴진'); cancelKeywords = @('취소') }
    $res = ConvertTo-BusyBlocks $g $gm $ref
    T 'grid-blocks' (Show $res) @('01-04 09:00~01-04 10:00:appt', '01-04 14:00~01-04 15:30:appt', '01-05 09:00~01-05 10:00:appt')
    T 'grid-mode' $res.Mode 'hourblock'
    T 'grid-needs-doctor' ([bool](ConvertTo-BusyBlocks $g ([pscustomobject]@{ closedKeywords = @() }) $ref).Error) $true
    # 5f quoted CSV field with comma keeps columns aligned
    $q = Read-RowsFromDelimited ('예약일,성명,예약시간' + "`n" + '2027-01-08,"a,b",09:00~10:00')
    T 'csv-quote' ($q[1].Count) 3
} finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
if ($script:fail -eq 0) { Write-Host "ALL $($script:n) PARSER CHECKS PASSED" -ForegroundColor Green; exit 0 } else { Write-Host "$($script:fail) of $($script:n) FAILED" -ForegroundColor Red; exit 1 }

# ResidentDialog.ps1 - the one window that manages the resident list (names + training years), opened from both tabs.
# No patient data: names and years only. The list lives in config\doctors.json; the PC owner's year in settings.json caseTally.ownerYear.

# Saves one name + year: the owner's year goes to settings.json, anyone else to the shared list. $false for an empty name or a year outside 1-3.
function Set-ResidentEntry($Cfg, [string]$Name, [int]$Year) {
    $Name = ([string]$Name).Trim()
    if (-not $Name -or $Year -lt 1 -or $Year -gt 3) { return $false }
    if ($Name -eq ([string]$Cfg.DoctorName).Trim()) {
        $sp = Join-Path $Cfg.Root 'config\settings.json'
        $s = Get-Content $sp -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $s.caseTally) { $s | Add-Member -NotePropertyName caseTally -NotePropertyValue ([pscustomobject]@{ startDate = '2025-03-01'; autoStart = $false; pauseSeconds = 3; todayRefreshMinutes = 60 }) -Force }
        $s.caseTally | Add-Member -NotePropertyName ownerYear -NotePropertyValue $Year -Force
        if (Get-Command Get-CaseYearStart -ErrorAction SilentlyContinue) { $s.caseTally | Add-Member -NotePropertyName startDate -NotePropertyValue (ConvertTo-CaseDateText (Get-CaseYearStart $Cfg $Year)) -Force }   # kept for older code that reads startDate
        [IO.File]::WriteAllText($sp, ($s | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $true))
        if ($Cfg.CaseTally) {
            $Cfg.CaseTally | Add-Member -NotePropertyName ownerYear -NotePropertyValue $Year -Force
            if ($s.caseTally.PSObject.Properties['startDate']) { $Cfg.CaseTally | Add-Member -NotePropertyName startDate -NotePropertyValue $s.caseTally.startDate -Force }
        }
        return $true
    }
    $dl = Import-ResidentList $Cfg.Root
    if (@($dl.Doctors | Where-Object { $_.Name -eq $Name }).Count) { $docs = Set-ResidentYear $dl.Doctors $Name $Year }
    else { $docs = (Add-Resident $dl.Doctors $Name $Year $Cfg.DoctorName).Doctors }
    Save-ResidentList $Cfg.Root $docs $dl.Last
    $true
}

# Removes a name from the list (saved cases stay in the data folder). $false for the owner or an unknown name.
function Remove-ResidentEntry($Cfg, [string]$Name) {
    $Name = ([string]$Name).Trim()
    $dl = Import-ResidentList $Cfg.Root
    if (-not $Name -or $Name -eq ([string]$Cfg.DoctorName).Trim() -or -not @($dl.Doctors | Where-Object { $_.Name -eq $Name }).Count) { return $false }
    $r = Remove-Resident $dl.Doctors $Name $Cfg.DoctorName
    $last = $dl.Last; if ($last -eq $Name) { $last = '' }
    Save-ResidentList $Cfg.Root $r.Doctors $last
    $true
}

# Refills both tabs from the one list (whichever exist).
function Update-ResidentViews([string]$Select = '') {
    if (Get-Command Update-SlotDoctorList -ErrorAction SilentlyContinue) { try { Update-SlotDoctorList $Select } catch { } }
    if ($script:CaseView -and (Get-Command Update-CaseResidentCombo -ErrorAction SilentlyContinue)) { try { Update-CaseResidentCombo } catch { } }
}

# Window: list on the left, name + year on the right, [저장] adds or changes, [빼기] removes. Returns $true when something was saved or removed.
function Show-ResidentDialog($Cfg, $Owner = $null) {
    $f = New-Object Windows.Forms.Form; $f.Text = '전공의 관리'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.StartPosition = 'CenterParent'; $f.Font = New-Object System.Drawing.Font('Malgun Gothic', 10); $f.ClientSize = New-Object System.Drawing.Size(520, 300)
    $lst = New-Object Windows.Forms.ListBox; $lst.SetBounds(12, 12, 230, 276); $lst.IntegralHeight = $false; $f.Controls.Add($lst)
    $l = New-Object Windows.Forms.Label; $l.Text = 'EMR 진료의 이름 그대로 적고 연차를 고르세요. 연차마다 수련 시작일이 정해집니다.'; $l.SetBounds(256, 12, 252, 60); $f.Controls.Add($l)
    $ln = New-Object Windows.Forms.Label; $ln.Text = '이름'; $ln.SetBounds(256, 82, 40, 22); $f.Controls.Add($ln)
    $tb = New-Object Windows.Forms.TextBox; $tb.SetBounds(300, 79, 208, 26); $f.Controls.Add($tb)
    $ly = New-Object Windows.Forms.Label; $ly.Text = '연차'; $ly.SetBounds(256, 118, 40, 22); $f.Controls.Add($ly)
    $cb = New-Object Windows.Forms.ComboBox; $cb.DropDownStyle = 'DropDownList'; $cb.SetBounds(300, 115, 208, 26); $f.Controls.Add($cb)
    foreach ($k in 1..3) { [void]$cb.Items.Add("${k}년차") }; $cb.SelectedIndex = 0
    $msg = New-Object Windows.Forms.Label; $msg.SetBounds(256, 152, 252, 44); $msg.ForeColor = [System.Drawing.Color]::FromArgb(185, 28, 28); $f.Controls.Add($msg)
    $save = New-Object Windows.Forms.Button; $save.Text = '저장'; $save.SetBounds(256, 252, 76, 34); $f.Controls.Add($save)
    $del = New-Object Windows.Forms.Button; $del.Text = '빼기'; $del.SetBounds(338, 252, 76, 34); $f.Controls.Add($del)
    $close = New-Object Windows.Forms.Button; $close.Text = '닫기'; $close.DialogResult = 'Cancel'; $close.SetBounds(432, 252, 76, 34); $f.Controls.Add($close); $f.CancelButton = $close
    $state = @{ Changed = $false; Rows = @() }
    $fill = {
        $state.Rows = @(Get-ResidentRows $Cfg | Where-Object { $_.Name -ne '' })
        $lst.Items.Clear(); foreach ($r in $state.Rows) { [void]$lst.Items.Add(('{0} · {1}' -f $r.Name, $(if ($r.Year -gt 0) { "$($r.Year)년차" } else { '연차 모름' }))) }
    }.GetNewClosure()
    & $fill
    $lst.Add_SelectedIndexChanged({ $i = $lst.SelectedIndex; if ($i -ge 0 -and $i -lt $state.Rows.Count) { $tb.Text = $state.Rows[$i].Name; if ($state.Rows[$i].Year -ge 1) { $cb.SelectedIndex = $state.Rows[$i].Year - 1 } } }.GetNewClosure())
    $save.Add_Click({ if (Set-ResidentEntry $Cfg $tb.Text ($cb.SelectedIndex + 1)) { $state.Changed = $true; $msg.Text = ''; & $fill } else { $msg.Text = '이름을 적고 연차를 고르세요.' } }.GetNewClosure())
    $del.Add_Click({ if (Remove-ResidentEntry $Cfg $tb.Text.Trim()) { $state.Changed = $true; $msg.Text = ''; & $fill } else { $msg.Text = '뺄 수 없습니다. 내 이름이거나 목록에 없는 이름입니다.' } }.GetNewClosure())
    try { if ($Owner) { [void]$f.ShowDialog($Owner) } else { [void]$f.ShowDialog() } } finally { $f.Dispose() }
    [bool]$state.Changed
}

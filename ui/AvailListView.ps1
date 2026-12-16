# AvailListView.ps1 - the "가능한 시간" list on the right of the timetable (screen 3). Items come from core\AvailList.ps1; no EMR access here.
$script:AvUi = $null; $script:AvItems = @(); $script:AvSuppress = $false

function New-AvailListView($Parent, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $panel = New-Object System.Windows.Forms.Panel; $panel.SetBounds($X, $Y, $W, $H); $panel.BackColor = [System.Drawing.Color]::White; $panel.Anchor = 'Top, Bottom, Right'
    $panel.Add_Paint({ param($s, $e) $e.Graphics.DrawRectangle([System.Drawing.Pens]::Silver, 0, 0, $s.Width - 1, $s.Height - 1) })
    $title = New-Object System.Windows.Forms.Label; $title.Text = '가능한 시간'; $title.Font = New-Object System.Drawing.Font('Malgun Gothic', 10, [System.Drawing.FontStyle]::Bold)
    $title.SetBounds(6, 4, $W - 12, 24); $title.UseMnemonic = $false; $panel.Controls.Add($title)
    $lst = New-Object System.Windows.Forms.ListBox; $lst.SetBounds(4, 30, $W - 8, $H - 34); $lst.Anchor = 'Top, Bottom, Left, Right'; $lst.BorderStyle = 'None'
    $lst.Font = New-Object System.Drawing.Font('Malgun Gothic', 8.5); $lst.IntegralHeight = $false; $lst.HorizontalScrollbar = $true; $panel.Controls.Add($lst)
    $empty = New-Object System.Windows.Forms.Label; $empty.Text = (Get-AvailEmptyText); $empty.ForeColor = [System.Drawing.Color]::Gray; $empty.Font = New-Object System.Drawing.Font('Malgun Gothic', 9)
    $empty.SetBounds(6, 34, $W - 12, 44); $empty.Visible = $false; $empty.UseMnemonic = $false; $panel.Controls.Add($empty); $empty.BringToFront()
    $Parent.Controls.Add($panel)
    $lst.Add_SelectedIndexChanged({ if (-not $script:AvSuppress) { Invoke-AvailSelected } })
    $script:AvUi = [pscustomobject]@{ Panel = $panel; List = $lst; Empty = $empty; Title = $title }
    $script:AvUi
}

# Refills the list from the Find-Slots result already on screen ($Slots = $script:ViewSlots). Keeps the selection when the same gap is still there.
function Update-AvailList($Slots, [int]$Minutes, [int]$Half, $Pending, $Cfg, [datetime]$Now) {
    $u = $script:AvUi; if (-not $u) { return }
    $keep = $null; if ($u.List.SelectedIndex -ge 0 -and $u.List.SelectedIndex -lt @($script:AvItems).Count) { $keep = $script:AvItems[$u.List.SelectedIndex].Start }
    $script:AvItems = @(Get-AvailItems $Slots $Minutes $Now $Half $Cfg $Pending)
    $script:AvMinutes = $Minutes
    $script:AvSuppress = $true
    try {
        $u.List.BeginUpdate(); $u.List.Items.Clear()
        foreach ($it in $script:AvItems) { [void]$u.List.Items.Add((Format-AvailItem $it)) }
        $u.List.EndUpdate()
        $u.Empty.Visible = ($script:AvItems.Count -eq 0)
        if ($keep) { for ($i = 0; $i -lt $script:AvItems.Count; $i++) { if ($script:AvItems[$i].Start -eq $keep) { $u.List.SelectedIndex = $i; break } } }
    } finally { $script:AvSuppress = $false }
}

function Clear-AvailList {
    $u = $script:AvUi; if (-not $u) { return }
    $script:AvItems = @(); $script:AvSuppress = $true
    try { $u.List.Items.Clear(); $u.Empty.Visible = $true } finally { $script:AvSuppress = $false }
}

# A list row was chosen: select that gap on the timetable and show its start times in the detail bar.
function Invoke-AvailSelected {
    $u = $script:AvUi; $i = $u.List.SelectedIndex
    if ($i -lt 0 -or $i -ge @($script:AvItems).Count) { return }
    $it = $script:AvItems[$i]
    if (Get-Command Select-TimetableFree -ErrorAction SilentlyContinue) {
        if (Select-TimetableFree $it.Start) {
            $v = $script:TtView
            if ($v) { $v.Title.Text = Format-AvailItem $it; $v.Body.Text = Format-AvailStarts $it $script:AvMinutes }
        }
    }
}

# A free block was clicked on the timetable: select the same row in the list (without selecting the block again).
function Select-AvailItemByStart([datetime]$Start) {
    $u = $script:AvUi; if (-not $u) { return }
    for ($i = 0; $i -lt @($script:AvItems).Count; $i++) {
        if ($script:AvItems[$i].Start -eq $Start) {
            $script:AvSuppress = $true; try { $u.List.SelectedIndex = $i } finally { $script:AvSuppress = $false }
            return
        }
    }
    $script:AvSuppress = $true; try { $u.List.SelectedIndex = -1 } finally { $script:AvSuppress = $false }
}
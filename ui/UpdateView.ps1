# UpdateView.ps1 - the update check in the background and the "new version" window (F9). UI only; the logic is in io\Update.ps1.

# 'now' when the user chooses [지금 업데이트], else 'later'.
function Show-UpdateDialog($Offer, [string]$Current) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $f = New-Object System.Windows.Forms.Form; $f.Text = '새 버전이 있습니다'; $f.StartPosition = 'CenterParent'; $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.ClientSize = New-Object System.Drawing.Size(460, 330); $f.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)
    $l = New-Object System.Windows.Forms.Label; $l.Text = "지금 $Current → 새 $($Offer.Version)"; $l.Font = New-Object System.Drawing.Font('Malgun Gothic', 11, [System.Drawing.FontStyle]::Bold)
    $l.SetBounds(16, 14, 428, 26); $f.Controls.Add($l)
    $n = New-Object System.Windows.Forms.TextBox; $n.Multiline = $true; $n.ReadOnly = $true; $n.ScrollBars = 'Vertical'; $n.SetBounds(16, 48, 428, 218)
    $n.Text = $(if ("$($Offer.Notes)".Trim()) { ("$($Offer.Notes)" -replace '\r?\n', "`r`n") } else { '(바뀐 점 설명이 없습니다)' }); $f.Controls.Add($n)
    $b1 = New-Object System.Windows.Forms.Button; $b1.Text = '지금 업데이트'; $b1.SetBounds(212, 282, 130, 34); $b1.DialogResult = 'Yes'; $f.Controls.Add($b1)
    $b2 = New-Object System.Windows.Forms.Button; $b2.Text = '나중에'; $b2.SetBounds(350, 282, 94, 34); $b2.DialogResult = 'No'; $f.Controls.Add($b2)
    $f.AcceptButton = $b1; $f.CancelButton = $b2
    try { if ($f.ShowDialog([System.Windows.Forms.Form]::ActiveForm) -eq 'Yes') { 'now' } else { 'later' } } finally { $f.Dispose() }
}

# Asks GitHub in a background runspace (the window never waits). Calls $OnResult (UI thread) with the release or $null.
function Start-UpdateLookup([string]$Root, [string]$Repo, [scriptblock]$OnResult) {
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'MTA'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript({ param($root, $repo) . (Join-Path $root 'io\Update.ps1'); Get-LatestRelease $repo }).AddArgument($Root).AddArgument($Repo)
    $ar = $ps.BeginInvoke()
    $tm = New-Object System.Windows.Forms.Timer; $tm.Interval = 400
    $state = @{ Ps = $ps; Rs = $rs; Ar = $ar; Tm = $tm; Cb = $OnResult; Tick = 0 }
    $tm.Tag = $state
    $tm.Add_Tick({ param($s, $e)
        $st = $s.Tag; $st.Tick++
        if (-not $st.Ar.IsCompleted -and $st.Tick -lt 40) { return }   # 16 s at most (the request itself has a 5 s limit)
        $s.Stop(); $res = $null
        try { if ($st.Ar.IsCompleted) { $res = @($st.Ps.EndInvoke($st.Ar)) | Select-Object -First 1 } } catch {}
        try { $st.Ps.Dispose(); $st.Rs.Dispose() } catch {}
        $s.Dispose()
        & $st.Cb $res
    })
    $tm.Start()
}
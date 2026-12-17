# FirstRun.ps1 - '처음 설정' once per PC and Windows user: the PC owner's name, login department and (optionally) the EMR password.
# The password goes from the masked box straight into a SecureString and Save-EmrCredential (DPAPI, io\Credential.ps1); the box is
# emptied at once. It is never shown, written to settings.json, logged or copied.
# Needs io\Config.ps1 (Save-OwnerSetup), io\Credential.ps1, core\SlotPlan.ps1 (Get-EmrSignedInUser).

# A program folder inside OneDrive is synced to the cloud, including the case records in data\. Returns a Korean warning or ''.
function Get-InstallLocationWarning([string]$Root) {
    $od = [Environment]::GetEnvironmentVariable('OneDrive'); $under = $false
    if ($od -and $Root.TrimEnd('\').StartsWith($od.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { $under = $true }
    if (-not $under -and $Root -match '(?i)\\OneDrive( - [^\\]*)?\\') { $under = $true }
    if ($under) { return '이 폴더는 OneDrive로 동기화됩니다. 케이스 기록(data)이 클라우드로 올라갈 수 있으니 바탕화면 밖(예: C:\NextChair)으로 옮기세요.' }
    ''
}

# Needed when the owner name is empty, or setup was never finished. A PC that already has a name and a saved password counts as done.
function Test-FirstRunNeeded($Cfg, [string]$Root) {
    if ([string]::IsNullOrWhiteSpace([string]$Cfg.DoctorName)) { return $true }
    $done = $false
    if ($Cfg.PSObject.Properties['SetupDone']) { $done = [bool]$Cfg.SetupDone }
    -not ($done -or (Test-Path (Get-CredentialPath $Root)))
}

# Main-window titles of the running EMR (read only; nothing is clicked or focused). Kept in memory only.
function Get-EmrWindowTitles($Cfg) {
    $pn = if ($Cfg -and $Cfg.Emr -and $Cfg.Emr.processName) { [string]$Cfg.Emr.processName } else { 'FKHIS.Main' }
    @(Get-Process $pn -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.MainWindowTitle } | Where-Object { $_ })
}

# Builds the dialog without showing it. $EmrTitles = $null reads the running EMR; one signed-in name pre-fills the name box.
function New-FirstRunForm([string]$Root, $Cfg, [string[]]$EmrTitles = $null) {
    if ($null -eq $EmrTitles) { $EmrTitles = Get-EmrWindowTitles $Cfg }
    $who = @(@($EmrTitles) | ForEach-Object { Get-EmrSignedInUser $_ } | Where-Object { $_ } | Sort-Object -Unique)
    $dept = if ($Cfg -and $Cfg.Emr -and $Cfg.Emr.PSObject.Properties['loginDept'] -and "$($Cfg.Emr.loginDept)".Trim()) { "$($Cfg.Emr.loginDept)".Trim() } else { '보철과' }
    $sc = if ($script:TtS) { [double]$script:TtS } else { 1.0 }
    $P = { param($v) [int][math]::Round($v * $sc) }
    $f = New-Object System.Windows.Forms.Form; $f.Text = (Get-AppFirstRunTitle); $f.StartPosition = 'CenterParent'
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.ShowInTaskbar = $false
    $f.Font = New-Object System.Drawing.Font('Malgun Gothic', 10); $f.ClientSize = New-Object System.Drawing.Size((& $P 470), (& $P 324))
    $add = { param($c, $x, $y, $w, $h) $c.Location = New-Object System.Drawing.Point((& $P $x), (& $P $y)); $c.Size = New-Object System.Drawing.Size((& $P $w), (& $P $h)); $f.Controls.Add($c); $c }
    $head = & $add (New-Object System.Windows.Forms.Label) 16 14 440 26; $head.Text = '사용자를 선택해 주시고, 비밀번호를 입력해 주세요.'
    $head.Font = New-Object System.Drawing.Font('Malgun Gothic', 11, [System.Drawing.FontStyle]::Bold)
    $l1 = & $add (New-Object System.Windows.Forms.Label) 16 56 180 24; $l1.Text = '내 이름(EMR 표시 그대로)'
    $tName = & $add (New-Object System.Windows.Forms.TextBox) 206 53 246 26; $tName.ImeMode = 'Hangul'
    if ($who.Count -eq 1) { $tName.Text = $who[0] }
    $l2 = & $add (New-Object System.Windows.Forms.Label) 16 96 180 24; $l2.Text = '로그인 부서'
    $tDept = & $add (New-Object System.Windows.Forms.TextBox) 206 93 246 26; $tDept.Text = $dept
    $l3 = & $add (New-Object System.Windows.Forms.Label) 16 136 180 24; $l3.Text = 'EMR 비밀번호'
    $tPw = & $add (New-Object System.Windows.Forms.TextBox) 206 133 246 26; $tPw.UseSystemPasswordChar = $true
    $note = & $add (New-Object System.Windows.Forms.Label) 16 172 440 66; $note.ForeColor = [System.Drawing.ColorTranslator]::FromHtml('#6E7770')
    $note.Text = '이 PC의 지금 Windows 사용자만 풀 수 있게 암호화해 저장합니다. 비워 두면 EMR에 직접 로그인합니다. 여러 사람이 같은 Windows 계정을 쓰는 PC라면 비밀번호를 저장하지 마세요.'
    $msg = & $add (New-Object System.Windows.Forms.Label) 16 242 440 24; $msg.ForeColor = [System.Drawing.ColorTranslator]::FromHtml('#B91C1C'); $msg.UseMnemonic = $false
    $bSave = & $add (New-Object System.Windows.Forms.Button) 216 276 130 34; $bSave.Text = '저장하고 시작'
    $bLater = & $add (New-Object System.Windows.Forms.Button) 352 276 100 34; $bLater.Text = '나중에'; $bLater.DialogResult = 'Cancel'
    $f.AcceptButton = $bSave; $f.CancelButton = $bLater
    [pscustomobject]@{ Form = $f; TxtName = $tName; TxtDept = $tDept; TxtPw = $tPw; BtnSave = $bSave; BtnLater = $bLater; LblMsg = $msg }
}

# Saves name/department (settings.json) and, when typed, the password (DPAPI only). Updates $Cfg in memory on success.
function Invoke-FirstRunSave($Ui, [string]$Root, $Cfg) {
    $name = ([string]$Ui.TxtName.Text).Trim()
    $dept = ([string]$Ui.TxtDept.Text).Trim(); if ($dept -eq '') { $dept = '보철과' }
    if ($name -eq '') { return [pscustomobject]@{ Ok = $false; PasswordSaved = $false; Problem = '내 이름을 입력하세요.' } }
    $saved = $false
    if ($Ui.TxtPw.TextLength -gt 0) {
        $ss = New-Object System.Security.SecureString
        foreach ($k in $Ui.TxtPw.Text.ToCharArray()) { $ss.AppendChar($k) }
        $ss.MakeReadOnly(); $Ui.TxtPw.Text = ''
        try { Save-EmrCredential $Root $ss; $saved = $true }
        catch { return [pscustomobject]@{ Ok = $false; PasswordSaved = $false; Problem = '비밀번호를 저장하지 못했습니다. 다시 입력해 주세요.' } }
        finally { $ss.Dispose() }
    }
    try { Save-OwnerSetup $Root $name $dept }
    catch { return [pscustomobject]@{ Ok = $false; PasswordSaved = $saved; Problem = '설정 파일(config\settings.json)에 저장하지 못했습니다.' } }
    $Cfg.DoctorName = $name
    if ($Cfg.Emr) { $Cfg.Emr | Add-Member -NotePropertyName loginDept -NotePropertyValue $dept -Force }
    $Cfg | Add-Member -NotePropertyName SetupDone -NotePropertyValue $true -Force
    [pscustomobject]@{ Ok = $true; PasswordSaved = $saved; Problem = '' }
}

# Shows the dialog. True when the setup was saved; [나중에] or closing saves nothing (it comes back next time).
function Show-FirstRunDialog([string]$Root, $Cfg) {
    $ui = New-FirstRunForm $Root $Cfg
    $script:FirstRunOk = $false
    $ui.BtnSave.Add_Click({
        $ui.BtnSave.Enabled = $false
        try {
            $r = Invoke-FirstRunSave $ui $Root $Cfg
            if ($r.Ok) { $script:FirstRunOk = $true; $ui.Form.DialogResult = 'OK' } else { $ui.LblMsg.Text = $r.Problem }
        } finally { if (-not $script:FirstRunOk) { $ui.BtnSave.Enabled = $true } }
    })
    $owner = [System.Windows.Forms.Form]::ActiveForm
    try { [void]$(if ($owner) { $ui.Form.ShowDialog($owner) } else { $ui.Form.ShowDialog() }) }
    finally { $ui.TxtPw.Text = ''; $ui.Form.Dispose() }
    $script:FirstRunOk
}

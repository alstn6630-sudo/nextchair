# Credential.ps1 - EMR sign-in details, encrypted with Windows DPAPI (current Windows user, this PC only).
# The password is typed by the user in the program's own dialog; it is never written in plain text, logged, or packaged.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Get-CredentialPath([string]$Root) { Join-Path $Root 'config\credential.dat' }
# After a refused automatic sign-in nothing is typed again until the user saves the password again (no secret in this file).
function Get-LoginRefusedPath([string]$Root) { Join-Path $Root 'config\login_refused.flag' }
function Set-EmrLoginRefused([string]$Root) { [IO.File]::WriteAllText((Get-LoginRefusedPath $Root), (Get-Date -Format s)) }
function Test-EmrLoginRefused([string]$Root) { Test-Path (Get-LoginRefusedPath $Root) }

function Save-EmrCredential([string]$Root, [securestring]$Password) {
    Remove-Item (Get-LoginRefusedPath $Root) -Force -ErrorAction SilentlyContinue
    $enc = ConvertFrom-SecureString $Password   # DPAPI, CurrentUser scope
    $obj = [pscustomobject]@{ pw = $enc; saved = (Get-Date).ToString('yyyy-MM-dd') }
    [IO.File]::WriteAllText((Get-CredentialPath $Root), ($obj | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding $false))
}

# @{ Password (SecureString) } or $null (none saved, or saved by another Windows user / PC)
function Get-EmrCredential([string]$Root) {
    $p = Get-CredentialPath $Root
    if (-not (Test-Path $p)) { return $null }
    try {
        $o = [IO.File]::ReadAllText($p) | ConvertFrom-Json
        [pscustomobject]@{ Password = (ConvertTo-SecureString $o.pw) }
    } catch { $null }
}

function Remove-EmrCredential([string]$Root) { $p = Get-CredentialPath $Root; if (Test-Path $p) { Remove-Item $p -Force }; Remove-Item (Get-LoginRefusedPath $Root) -Force -ErrorAction SilentlyContinue }

# Dialog: password only (the login window already holds the user; the person is picked there, not typed). Returns $true when saved.
function Show-EmrCredentialDialog([string]$Root) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'EMR 로그인 정보'; $f.Size = New-Object System.Drawing.Size(360, 275); $f.StartPosition = 'CenterParent'
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.Font = New-Object System.Drawing.Font('Malgun Gothic', 10)
    $add = { param($c, $x, $y, $w, $h) $c.Location = New-Object System.Drawing.Point($x, $y); $c.Size = New-Object System.Drawing.Size($w, $h); $f.Controls.Add($c); $c }
    $l2 = & $add (New-Object System.Windows.Forms.Label) 16 22 80 24; $l2.Text = '비밀번호'
    $tPw = & $add (New-Object System.Windows.Forms.TextBox) 100 20 220 26; $tPw.UseSystemPasswordChar = $true
    $note = & $add (New-Object System.Windows.Forms.Label) 16 56 310 120; $note.Text = '이 PC의 현재 Windows 사용자만 풀 수 있게 암호화해 저장합니다. EMR이 꺼져 있을 때 자동 로그인에 씁니다. (사용자 선택은 로그인 창에 저장된 사람 그대로 씁니다) 여러 사람이 같은 Windows 계정을 쓰는 PC라면 비밀번호를 저장하지 마세요.'
    $ok = & $add (New-Object System.Windows.Forms.Button) 16 185 100 30; $ok.Text = '저장'
    $del = & $add (New-Object System.Windows.Forms.Button) 122 185 100 30; $del.Text = '저장 정보 삭제'
    $cancel = & $add (New-Object System.Windows.Forms.Button) 228 185 92 30; $cancel.Text = '닫기'; $cancel.DialogResult = 'Cancel'
    if (Get-EmrCredential $Root) { $note.Text = '저장된 비밀번호가 있습니다. 새로 입력하면 바뀝니다. ' + $note.Text }
    $ok.Add_Click({
        if (-not $tPw.Text) { [void][System.Windows.Forms.MessageBox]::Show('비밀번호를 입력하세요.'); return }
        $ss = New-Object System.Security.SecureString; foreach ($ch in $tPw.Text.ToCharArray()) { $ss.AppendChar($ch) }; $ss.MakeReadOnly()
        $tPw.Text = ''
        Save-EmrCredential $Root $ss
        $f.DialogResult = 'OK'; $f.Close()
    })
    $del.Add_Click({ Remove-EmrCredential $Root; $tPw.Text = ''; [void][System.Windows.Forms.MessageBox]::Show('저장된 로그인 정보를 삭제했습니다.') })
    $f.AcceptButton = $ok; $f.CancelButton = $cancel
    $own = [System.Windows.Forms.Form]::ActiveForm
    if ($own) { ($f.ShowDialog($own) -eq 'OK') } else { ($f.ShowDialog() -eq 'OK') }
}

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class EmrLogin {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, string l);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static void SetText(IntPtr h, string s) { SendMessage(h, 0x0C, IntPtr.Zero, s); }
  // password: decrypted into unmanaged memory only for the WM_SETTEXT call, then zeroed
  public static void SetSecret(IntPtr h, System.Security.SecureString s) {
    IntPtr b = Marshal.SecureStringToGlobalAllocUnicode(s);
    try { SendMessage(h, 0x0C, IntPtr.Zero, b); } finally { Marshal.ZeroFreeGlobalAllocUnicode(b); }
  }
  public static void Click(IntPtr h) { PostMessage(h, 0xF5, IntPtr.Zero, IntPtr.Zero); }
  [DllImport("user32.dll")] static extern IntPtr GetParent(IntPtr h);
  [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageW")] static extern IntPtr SendMsgStr(IntPtr h, uint m, IntPtr w, string l);
  // Select an item of a combo box by its exact text and notify the owner (CBN_SELCHANGE) as a user pick would. False if no such item.
  public static bool SelectCombo(IntPtr combo, string text) {
    int i = (int)SendMsgStr(combo, 0x158, (IntPtr)(-1), text);           // CB_FINDSTRINGEXACT
    if (i < 0) return false;
    SendMessage(combo, 0x14E, (IntPtr)i, IntPtr.Zero);                     // CB_SETCURSEL
    int id = GetDlgCtrlID(combo);
    SendMessage(GetParent(combo), 0x111, (IntPtr)((1 << 16) | (id & 0xFFFF)), combo);   // WM_COMMAND / CBN_SELCHANGE
    return true;
  }
}
'@

# Finds the login window controls by their labels (UI Automation, read-only). @{ Id; Password; Button } window handles.
function Get-EmrLoginHandles([IntPtr]$Hwnd) {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($Hwnd)
    $els = @($root.FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current })
    $edits = @($els | Where-Object { $_.ClassName -like '*EDIT*' -and $_.NativeWindowHandle })
    $right = { param($lab) if (-not $lab) { return $null }; $y = $lab.BoundingRectangle.Y + $lab.BoundingRectangle.Height / 2
        $edits | Where-Object { [math]::Abs(($_.BoundingRectangle.Y + $_.BoundingRectangle.Height / 2) - $y) -lt 14 -and $_.BoundingRectangle.X -gt $lab.BoundingRectangle.X } | Sort-Object { $_.BoundingRectangle.X } | Select-Object -First 1 }
    $idEd = & $right (@($els | Where-Object { $_.Name -eq '아이디' }) | Select-Object -First 1)
    $pwEd = & $right (@($els | Where-Object { $_.Name -eq '비밀번호' }) | Select-Object -First 1)
    $nameEd = if ($idEd) { $edits | Where-Object { [math]::Abs($_.BoundingRectangle.Y - $idEd.BoundingRectangle.Y) -lt 10 -and $_.BoundingRectangle.X -gt $idEd.BoundingRectangle.X + 10 } | Sort-Object { $_.BoundingRectangle.X } | Select-Object -First 1 }
    $deptLab = @($els | Where-Object { $_.Name -eq '부서선택' }) | Select-Object -First 1
    $dept = if ($deptLab) { $dy = $deptLab.BoundingRectangle.Y + $deptLab.BoundingRectangle.Height / 2; @($els | Where-Object { $_.ClassName -like '*COMBOBOX*' -and $_.NativeWindowHandle -and [math]::Abs(($_.BoundingRectangle.Y + $_.BoundingRectangle.Height / 2) - $dy) -lt 14 }) | Select-Object -First 1 }
    $btn = @($els | Where-Object { $_.ClassName -like '*BUTTON*' -and ($_.Name -replace '\s', '') -eq '로그인' -and $_.NativeWindowHandle }) | Select-Object -First 1
    if (-not $idEd -or -not $pwEd -or -not $btn) { return $null }
    [pscustomobject]@{ Name = $(if ($nameEd) { [IntPtr]$nameEd.NativeWindowHandle } else { [IntPtr]::Zero }); Dept = $(if ($dept) { [IntPtr]$dept.NativeWindowHandle } else { [IntPtr]::Zero }); Id = [IntPtr]$idEd.NativeWindowHandle; Password = [IntPtr]$pwEd.NativeWindowHandle; Button = [IntPtr]$btn.NativeWindowHandle }
}

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class EmrDbl2 { [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct RC { public int L, T, R, B; }
  [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out RC r);
  public static int ClientWidth(IntPtr h) { RC r; GetClientRect(h, out r); return r.R - r.L; }
  public static void Go(IntPtr h, int x, int y) { IntPtr l = (IntPtr)((y << 16) | (x & 0xFFFF));
    PostMessage(h, 0x201, (IntPtr)1, l); PostMessage(h, 0x202, IntPtr.Zero, l); PostMessage(h, 0x203, (IntPtr)1, l); PostMessage(h, 0x202, IntPtr.Zero, l); } }
'@

# The person is picked in the login window: person button -> '사용자 정보' list -> search by name -> double-click the row of the wanted department.
# Fills ID/name/department in the login window. Needs TabSwitch (TabClick, PwCap) and ScreenReader (capture, OCR) loaded.
function Select-EmrLoginUser([IntPtr]$LoginHwnd, $H, [string]$Doctor, [string]$Dept) {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($LoginHwnd)
    $all = { @($root.FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current }) }
    $nr = [System.Windows.Automation.AutomationElement]::FromHandle($H.Name).Current.BoundingRectangle
    $pick = @(& $all | Where-Object { $_.ClassName -like '*BUTTON*' -and -not $_.Name -and $_.NativeWindowHandle -and [math]::Abs($_.BoundingRectangle.Y - $nr.Y) -lt 12 -and $_.BoundingRectangle.X -gt $nr.X }) | Sort-Object { $_.BoundingRectangle.X } | Select-Object -First 1
    if (-not $pick) { throw (New-EmrError 'login' 'Person button not found in the login window.') }
    [EmrLogin]::Click([IntPtr]$pick.NativeWindowHandle)
    $form = $null
    for ($i = 0; $i -lt 20 -and -not $form; $i++) { Start-Sleep -Milliseconds 250; $form = @(& $all | Where-Object { $_.Name -like '*UserInfoForm*' }) | Select-Object -First 1 }
    if (-not $form) { throw (New-EmrError 'login' 'The user list did not open.') }
    $fh = [IntPtr]$form.NativeWindowHandle; $fe = [System.Windows.Automation.AutomationElement]::FromHandle($fh)
    $fc = @($fe.FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current })
    $nameEd = @($fc | Where-Object { $_.ClassName -like '*EDIT*' -and $_.NativeWindowHandle }) | Select-Object -First 1
    $search = @($fc | Where-Object { $_.ClassName -like '*BUTTON*' -and ($_.Name -replace '\s', '') -eq '조회' }) | Select-Object -First 1
    if (-not $nameEd -or -not $search) { throw (New-EmrError 'login' 'User list controls not found.') }
    [EmrLogin]::SetText([IntPtr]$nameEd.NativeWindowHandle, $Doctor); Start-Sleep -Milliseconds 200
    [EmrLogin]::Click([IntPtr]$search.NativeWindowHandle); Start-Sleep -Milliseconds 1500
    # find the row (name + department) by OCR of the grid window itself, and double-click it in the grid's own coordinates
    # (PrintWindow draws the EMR at its own, DPI-unaware size, so bitmap pixels = the grid's client units; no screen maths)
    $grid = @($fc | Where-Object { $_.ClassName -like '*Window.8*' -and $_.NativeWindowHandle -and [IntPtr]$_.NativeWindowHandle -ne $fh } | Sort-Object { $_.BoundingRectangle.Width * $_.BoundingRectangle.Height } -Descending) | Select-Object -First 1
    if (-not $grid) { throw (New-EmrError 'login' 'User list grid not found.') }
    $gh = [IntPtr]$grid.NativeWindowHandle
    $bmp = Get-WindowBitmap ([int]$gh)
    try {
        # the capture can be drawn larger than the grid's own client units (DPI scaling): measure the drawn width to convert
        $drawn = 0; $my = [int]($bmp.Height / 2); for ($x = $bmp.Width - 1; $x -gt 0; $x--) { $q = $bmp.GetPixel($x, $my); if (-not ($q.R -eq 255 -and $q.G -eq 255 -and $q.B -eq 254)) { $drawn = $x + 1; break } }
        $cw = [EmrDbl2]::ClientWidth($gh); $k = if ($drawn -gt 50 -and $cw -gt 50) { [double]$cw / $drawn } else { 1.0 }
        $crop0 = Get-CropScaled $bmp 0 0 $bmp.Width $bmp.Height 2; $crop = Get-HighContrast $crop0; $crop0.Dispose()   # the selected row is blue: flatten it
        try { $ws = @(Invoke-OcrBitmap $crop | ForEach-Object { [pscustomobject]@{ Text = ($_.Text -replace '\s', ''); X = $_.X / 2; Y = $_.Y / 2; W = $_.W / 2; H = $_.H / 2 } }) } finally { $crop.Dispose() }
    } finally { $bmp.Dispose() }
    $hdr = @($ws | Where-Object { $_.Text -match '부서명|부서코드|성명' } | Sort-Object Y | Select-Object -First 1)
    $minY = if ($hdr.Count) { $hdr[0].Y + $hdr[0].H + 2 } else { 18 }
    $hit = $null
    foreach ($d in @($ws | Where-Object { $_.Y -gt $minY -and (Test-NearText $_.Text $Dept) })) {
        if (@($ws | Where-Object { $_.Text -like "*$Doctor*" -and [math]::Abs($_.Y - $d.Y) -lt 8 }).Count -ge 1) { $hit = $d; break }
    }
    if ($global:SlotDebug) { Write-Host ('ocr: ' + (($ws | ForEach-Object { $_.Text + '@' + [int]$_.X + ',' + [int]$_.Y }) -join ' ') + ' | hit ' + $hit.Text + ' k ' + $k + ' drawn ' + $drawn + ' cw ' + $cw) }
    if (-not $hit) { throw (New-EmrError 'login' "No '$Doctor / $Dept' row in the EMR user list.") }
    $px = [int](($hit.X + $hit.W / 2) * $k); $py = [int](($hit.Y + $hit.H / 2) * $k)
    [TabClick]::Click($gh, $px, $py); Start-Sleep -Milliseconds 500   # select the row first, then double-click it
    [EmrDbl2]::Go($gh, $px, $py); Start-Sleep -Milliseconds 1200
    $who = ([EmrFast]::GetText($H.Name) -replace '\s', ''); $dp = [EmrFast]::GetText($H.Dept)
    if ($who -ne ($Doctor -replace '\s', '') -or $dp -ne $Dept) { throw (New-EmrError 'login' "Could not pick $Doctor / $Dept in the login window.") }
}
# Greyscale + strong contrast (light backgrounds incl. the blue selection -> white, text -> black). Returns a new bitmap.
function Get-HighContrast([System.Drawing.Bitmap]$Src) {
    $k = 3.0; $o = (1 - $k) / 2 + 0.25; $g = @(0.299, 0.587, 0.114)
    $m = New-Object System.Drawing.Imaging.ColorMatrix
    for ($c = 0; $c -lt 3; $c++) { for ($r = 0; $r -lt 3; $r++) { $m.Item($r, $c) = $g[$r] * $k } ; $m.Item(4, $c) = $o }
    $m.Item(3, 3) = 1; $m.Item(4, 4) = 1
    $ia = New-Object System.Drawing.Imaging.ImageAttributes; $ia.SetColorMatrix($m)
    $dst = New-Object System.Drawing.Bitmap($Src.Width, $Src.Height)
    $gr = [System.Drawing.Graphics]::FromImage($dst)
    try { $gr.DrawImage($Src, (New-Object System.Drawing.Rectangle(0, 0, $Src.Width, $Src.Height)), 0, 0, $Src.Width, $Src.Height, 'Pixel', $ia) } finally { $gr.Dispose(); $ia.Dispose() }
    $dst
}
# OCR-tolerant comparison: contains the word, or same length with at most one different character (임풀란트 ~ 임플란트).
function Test-NearText([string]$Got, [string]$Want) {
    if (-not $Got -or -not $Want) { return $false }
    if ($Got -like "*$Want*") { return $true }
    foreach ($g in @($Got, ($Got -replace '^\W|^\d', ''))) {
        if ($g.Length -eq $Want.Length) { $d = 0; for ($i = 0; $i -lt $g.Length; $i++) { if ($g[$i] -ne $Want[$i]) { $d++ } }; if ($d -le 1 -and $Want.Length -ge 3) { return $true } }
    }
    $false
}
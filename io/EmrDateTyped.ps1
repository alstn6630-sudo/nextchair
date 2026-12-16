# EmrDateTyped.ps1 - moves the EMR date picker by typing the date instead of pressing the day arrows hundreds of times.
# Measured on the real EMR (2026-12-07): keys posted straight to the picker are ignored; a posted left click on the picker
# (no real mouse, no foreground change) selects a field, then posted arrow / digit keys change it, and the EMR's own value
# follows (its next-day button continues from the typed date). Needs FastEmr.ps1 (Get-EmrFastDate, Wait-EmrPopup, Set-EmrDateFast).

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public class EmrDateKeys {
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out RC r);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [StructLayout(LayoutKind.Sequential)] public struct RC { public int L, T, R, B; }
  public static bool ClickAt(IntPtr h, int x) {
    RC r; if (!GetClientRect(h, out r)) return false;
    int y = (r.B - r.T) / 2; IntPtr lp = (IntPtr)((y << 16) | (x & 0xFFFF));
    return PostMessage(h, 0x201, (IntPtr)1, lp) && PostMessage(h, 0x202, IntPtr.Zero, lp);
  }
  public static bool Key(IntPtr h, int vk) {
    return PostMessage(h, 0x100, (IntPtr)vk, (IntPtr)1) && PostMessage(h, 0x101, (IntPtr)vk, unchecked((IntPtr)(int)0xC0000001));
  }
  public static uint ThreadOf(IntPtr h) { uint p; return GetWindowThreadProcessId(h, out p); }
  public static bool ForegroundSameThread(IntPtr form) {
    IntPtr f = GetForegroundWindow(); if (f == IntPtr.Zero || form == IntPtr.Zero) return false;
    return ThreadOf(f) == ThreadOf(form);
  }
}
'@

$script:EmrDateClickX = 12   # inside the first (year) field; measured at 100% scale on the 96 px picker

# 'yyyy-MM-dd'-like text -> field order, else $null (unknown format: caller uses the arrows).
function Get-EmrDateFieldOrder($Text) {
    if ("$Text" -match '^\s*\d{4}\D\d{1,2}\D\d{1,2}\s*$') { return @('year', 'month', 'day') }
    $null
}

function Get-EmrDigitKeys($Digits) { @("$Digits".ToCharArray() | ForEach-Object { [int][char]$_ }) }

# Steps from $From to $To that never pass through a date that does not exist: day 01 first, then year, month, real day.
function Get-EmrDateKeyPlan([datetime]$From, [datetime]$To, $Order) {
    $cur = $From.Date; $to = $To.Date
    if ($cur -eq $to) { return @() }
    $ix = @{}; for ($i = 0; $i -lt @($Order).Count; $i++) { $ix[$Order[$i]] = $i }
    $steps = New-Object System.Collections.ArrayList
    if ($cur.Day -ne 1) { $cur = [datetime]::new($cur.Year, $cur.Month, 1); [void]$steps.Add([pscustomobject]@{ Field = 'day'; Index = $ix['day']; Digits = '01'; Expect = $cur }) }
    if ($cur.Year -ne $to.Year) { $cur = [datetime]::new($to.Year, $cur.Month, 1); [void]$steps.Add([pscustomobject]@{ Field = 'year'; Index = $ix['year']; Digits = $to.ToString('yyyy'); Expect = $cur }) }
    if ($cur.Month -ne $to.Month) { $cur = [datetime]::new($cur.Year, $to.Month, 1); [void]$steps.Add([pscustomobject]@{ Field = 'month'; Index = $ix['month']; Digits = $to.ToString('MM'); Expect = $cur }) }
    if ($to.Day -ne 1) { [void]$steps.Add([pscustomobject]@{ Field = 'day'; Index = $ix['day']; Digits = $to.ToString('dd'); Expect = $to }) }
    $steps.ToArray()
}

function Test-EmrForegroundSameThread($H) { [EmrDateKeys]::ForegroundSameThread([IntPtr]$H.Form) }

function Get-EmrPickerText($H) { [EmrFast]::GetText($H.Picker) }

# Types the date field by field, checking the picker after each field. Always returns $false: a 'no data' box seen
# while typing may belong to an in-between date, so the caller always presses search for the target day.
# The same-thread guard is checked before every click: the user may switch to another EMR window mid-move.
function Set-EmrDateTyped($H, [datetime]$Target) {
    $from = Get-EmrFastDate $H
    $order = Get-EmrDateFieldOrder (Get-EmrPickerText $H)
    if (-not $order) { throw (New-EmrError 'date' 'Unknown date format in the EMR date box.') }
    foreach ($s in @(Get-EmrDateKeyPlan $from $Target $order)) {
        if (Test-EmrForegroundSameThread $H) { throw (New-EmrError 'date' 'The user is in an EMR window on the same thread; finishing with the arrows.') }
        if ($H.OnClick) { try { $null = & $H.OnClick $H.Picker } catch {} }
        [void][EmrDateKeys]::ClickAt($H.Picker, $script:EmrDateClickX); Start-Sleep -Milliseconds 120
        for ($k = 0; $k -lt $s.Index; $k++) { [void][EmrDateKeys]::Key($H.Picker, 0x27); Start-Sleep -Milliseconds 60 }   # VK_RIGHT to the field
        foreach ($vk in (Get-EmrDigitKeys $s.Digits)) { [void][EmrDateKeys]::Key($H.Picker, $vk); Start-Sleep -Milliseconds 60 }
        $now = $null
        for ($i = 0; $i -lt 4 -and -not $now; $i++) { Start-Sleep -Milliseconds 500; try { $now = Get-EmrFastDate $H } catch { $now = $null } }   # busy right after a change
        if (-not $now -or $now.Date -ne $s.Expect.Date) { throw (New-EmrError 'date' 'Typed date did not match.') }
        [void](Wait-EmrPopup $H 450)
    }
    $false
}

# Date move used by the case tally: arrows for 1-3 days (or when the user's front window shares the EMR thread,
# where a click could move focus), typing otherwise; if typing goes wrong (not a popup) the arrows finish the move.
function Set-EmrDate($H, [datetime]$Target) {
    $cur = Get-EmrFastDate $H
    if ($cur.Date -eq $Target.Date) { return $false }
    if ([math]::Abs(($Target.Date - $cur.Date).Days) -le 3 -or (Test-EmrForegroundSameThread $H)) { return (Set-EmrDateFast $H $Target) }
    try { return (Set-EmrDateTyped $H $Target) }
    catch {
        if ($_.Exception.Data['Stage'] -eq 'popup') { throw }
        return (Set-EmrDateFast $H $Target)
    }
}

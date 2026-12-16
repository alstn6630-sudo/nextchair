# Case tally only (loaded in the worker runspace, never by App.ps1): which EMR process the worker may drive.
# Each EMR window is its own process. The user's own window (환자진료, chart) is never picked; a bare login
# window is never picked; when more than one window could be the right one, none is picked and the worker waits.
# Get-EmrProcess in io\EmrAutomation.ps1 is shared with the free-slot lookup and is not changed here.

$script:CaseEmrPickReason = $null   # 'window' (none) | 'ambiguous' (2 or more) | $null (picked)
$script:CaseEmrPickPid = 0          # the last window picked: kept while it is still a candidate

# Pure: $Procs are objects with Id, MainWindowTitle, MainWindowHandle. Returns @{ Proc; Reason }.
function Select-CaseEmrProcess($Procs, [int]$PreferPid = 0) {
    $cands = @($Procs | Where-Object {
        $t = "$($_.MainWindowTitle)"
        $_.MainWindowHandle -and [int64]$_.MainWindowHandle -ne 0 -and
        $t -match '치과병원 - \[' -and
        [regex]::Match($t, '- \[([^\]]+)\]\s*$').Groups[1].Value -notmatch '환자진료|차트|진료'   # the tab name only: the user-name part may hold anything
    })
    if ($cands.Count -eq 0) { return @{ Proc = $null; Reason = 'window' } }
    if ($PreferPid) { $keep = @($cands | Where-Object { $_.Id -eq $PreferPid }); if ($keep.Count -eq 1) { return @{ Proc = $keep[0]; Reason = $null } } }
    if ($cands.Count -gt 1) { return @{ Proc = $null; Reason = 'ambiguous' } }   # the user may be using one of them: wait
    @{ Proc = $cands[0]; Reason = $null }
}

# Worker-only override of the shared picker (same name, so every io function the worker calls uses it).
function Get-EmrProcess($Cfg) {
    $r = Select-CaseEmrProcess @(Get-Process $Cfg.Emr.processName -ErrorAction SilentlyContinue) $script:CaseEmrPickPid
    $script:CaseEmrPickReason = $r.Reason
    if ($r.Proc) { $script:CaseEmrPickPid = $r.Proc.Id }
    $r.Proc
}

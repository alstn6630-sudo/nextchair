# CaseWorker.ps1 - hosts the case tally loop in one background runspace (STA, thread reused) so the window stays responsive
# and the EMR lock really separates the worker from a free-slot lookup on the UI thread. The UI and the worker share
# only the synchronized $Sync hashtable (Stop, Yield, Events queue, Root, Doctor, Running).

$script:CaseWorkerFiles = @('core\Core.ps1', 'io\Config.ps1', 'io\EmrAutomation.ps1', 'io\ScreenReader.ps1', 'io\SessionReader.ps1', 'io\FastEmr.ps1',
    'io\TabSwitch.ps1', 'io\Credential.ps1', 'io\Flow.ps1', 'core\CaseCore.ps1', 'io\CaseStore.ps1', 'io\EmrLock.ps1', 'io\EmrDateTyped.ps1',
    'io\AgentCursor.ps1', 'io\CaseFlow.ps1', 'io\CaseEmrPick.ps1')   # CaseEmrPick last: its Get-EmrProcess replaces the shared one in the worker only

# $Doctor: the resident whose cases are read (진료의 on the EMR doctor screen); $StartDate: that resident's training start.
function New-CaseSync([string]$Root, [string]$Doctor, [string]$StartDate = '') {
    [hashtable]::Synchronized(@{ Stop = $false; Yield = $false; Events = (New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]')
                                 Root = $Root; Doctor = $Doctor; StartDate = $StartDate; Running = $false; LockName = [string]$script:EmrLockName })
}

# Code is loaded from $CodeRoot (and its config), data goes to $Sync.Root. $ExtraFiles load last (tests: fakes).
function Start-CaseWorker([string]$CodeRoot, $Sync, [string[]]$ExtraFiles = @()) {
    $files = @($script:CaseWorkerFiles | ForEach-Object { Join-Path $CodeRoot $_ }) + @($ExtraFiles | Where-Object { $_ })
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'; $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript({
        param($CodeRoot, $Files, $Sync)
        try {
            Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient, UIAutomationTypes
            foreach ($f in $Files) { . $f }
            if ("$($Sync.LockName)") { $script:EmrLockName = "$($Sync.LockName)" }   # tests give the worker the same private lock name
            $cfg = Import-SlotConfig $CodeRoot
            $cfg | Add-Member -NotePropertyName CuaSession -NotePropertyValue '케이스 집계 중' -Force   # the cursor badge text
            # the resident chosen in the tab: the doctor screen shows that 진료의, reading starts at that resident's start date
            # (worker only: it never signs in, so the EMR login user is not affected)
            if ("$($Sync.Doctor)".Trim()) { $cfg.DoctorName = "$($Sync.Doctor)" }
            if ("$($Sync.StartDate)".Trim()) { $cfg.CaseTally | Add-Member -NotePropertyName startDate -NotePropertyValue "$($Sync.StartDate)" -Force }
            Invoke-CaseWorkerLoop $cfg $Sync
        } catch {
            $Sync.Events.Enqueue(@{ Type = 'log'; Text = ('case crash type=' + $_.Exception.GetType().Name) })   # never the message: it may quote screen text
            $Sync.Events.Enqueue(@{ Type = 'ended'; Reason = 'crash' })
        } finally {
            try { Exit-EmrLock } catch {}
            $Sync.Running = $false
        }
    }).AddArgument($CodeRoot).AddArgument($files).AddArgument($Sync)
    $Sync.Stop = $false; $Sync.Running = $true
    $h = $ps.BeginInvoke()
    [pscustomobject]@{ PowerShell = $ps; Runspace = $rs; Handle = $h }
}

# Asks the worker to stop (it finishes the day in hand, restores the EMR) and waits, keeping the window painted.
# $true when it ended; then the runspace is disposed. $false after $WaitMs (left running; call again later).
function Stop-CaseWorker($Worker, $Sync, [int]$WaitMs = 120000) {
    if (-not $Worker -or -not $Worker.Handle) { return $true }
    $Sync.Stop = $true
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $done = $Worker.Handle.IsCompleted
    while (-not $done -and $sw.ElapsedMilliseconds -lt $WaitMs) {
        $done = $Worker.Handle.AsyncWaitHandle.WaitOne(100)
        [Windows.Forms.Application]::DoEvents()
    }
    if ($done) { Close-CaseWorker $Worker }
    $done
}

# Frees a worker whose loop has ended (by itself or after Stop).
function Close-CaseWorker($Worker) {
    if (-not $Worker -or -not $Worker.Handle -or -not $Worker.Handle.IsCompleted) { return }
    try { [void]$Worker.PowerShell.EndInvoke($Worker.Handle) } catch {}
    try { $Worker.PowerShell.Dispose() } catch {}
    try { $Worker.Runspace.Dispose() } catch {}
}

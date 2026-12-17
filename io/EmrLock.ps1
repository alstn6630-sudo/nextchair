# EmrLock.ps1 - one EMR driver at a time (case tally worker vs. free-slot lookup, or two copies of the program).
# A named Mutex is owned by a thread: Enter and Exit must run on the same thread (runspace with ReuseThread).
# Lock name: tests set $script:EmrLockName before loading this file (a private name per test run).
if (-not $script:EmrLockName) { $script:EmrLockName = 'Local\nextchair-emr' }
if (-not $script:EmrLocks) { $script:EmrLocks = @{} }
if (-not $script:EmrLockHeld) { $script:EmrLockHeld = @{} }

# $true when this call took the lock. $false when it is held elsewhere (after $WaitMs) or already held here (no re-entry).
function Enter-EmrLock([int]$WaitMs = 0, [string]$Name = $script:EmrLockName) {
    if ($script:EmrLockHeld[$Name]) { return $false }
    $m = $script:EmrLocks[$Name]
    if (-not $m) { $m = New-Object System.Threading.Mutex($false, $Name); $script:EmrLocks[$Name] = $m }
    $got = $false
    try { $got = $m.WaitOne($WaitMs) }
    catch [System.Threading.AbandonedMutexException] { $got = $true }   # the last owner died without releasing: we own it now
    if ($got) { $script:EmrLockHeld[$Name] = [Threading.Thread]::CurrentThread.ManagedThreadId }   # owner thread id
    $got
}

# Releases only on the owner thread; the held mark is cleared only after a successful release.
function Exit-EmrLock([string]$Name = $script:EmrLockName) {
    $owner = $script:EmrLockHeld[$Name]
    if (-not $owner) { return }
    if ($owner -ne [Threading.Thread]::CurrentThread.ManagedThreadId) { return }
    try { $script:EmrLocks[$Name].ReleaseMutex() } catch {}   # a failed release means it is not ours (any more)
    $script:EmrLockHeld[$Name] = $null   # never left marked: a stale mark would refuse every later Enter
}

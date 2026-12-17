# Settings tests (WP3): atomic JSON writes, ANSI/broken settings, normalization, holidays, broken doctors.json. Temp roots only.
. (Join-Path $PSScriptRoot '_Harness.ps1')
$enc = New-Object Text.UTF8Encoding $true
function New-Root { New-TestRoot -UserConfig }

$root = New-Root; . (Join-Path $root 'core\Core.ps1'); . (Join-Path $root 'io\Config.ps1')
function Edit-Settings([string]$r, [scriptblock]$B) {
    $p = Join-Path $r 'config\settings.json'; $j = (Get-Content $p -Raw -Encoding UTF8) | ConvertFrom-Json; & $B $j
    [IO.File]::WriteAllText($p, ($j | ConvertTo-Json -Depth 8), $enc)
}
function Get-Kind($B) { try { & $B | Out-Null; '' } catch { [string]$_.Exception.Data['Kind'] } }

# --- atomic write ---
$d = Join-Path $root 'config'; $p = Join-Path $d 'x.json'
Write-JsonFileAtomic $p ([ordered]@{ v = 1 }); Write-JsonFileAtomic $p ([ordered]@{ v = 2 })
T 'atomic-write-keeps-bak' @((Read-JsonFile $p).Data.v, (Read-JsonFile "$p.bak").Data.v, (Test-Path "$p.tmp")) @(2, 1, $false)
New-Item -ItemType Directory "$p.tmp" -Force | Out-Null   # the temp name is taken by a folder: the write must fail and leave the file alone
$threw = $false; try { Write-JsonFileAtomic $p ([ordered]@{ v = 3 }) } catch { $threw = $true }
T 'atomic-write-crash-keeps-original' @($threw, (Read-JsonFile $p).Data.v) @($true, 2)
Remove-Item "$p.tmp" -Recurse -Force
T 'read-json-bad' @((Read-JsonFile (Join-Path $d 'nope.json')).Ok) @($false)
[IO.File]::WriteAllText((Join-Path $d 'bad.json'), '{broken', $enc)
T 'read-json-broken' @((Read-JsonFile (Join-Path $d 'bad.json')).Ok, [bool](Read-JsonFile (Join-Path $d 'bad.json')).Problem) @($false, $true)
# Update-SettingsJson keeps unknown keys and writes atomically
Edit-Settings $root { param($j) $j | Add-Member -NotePropertyName extraKey -NotePropertyValue 'keep' -Force }
Update-SettingsJson $root { param($s) $s.emr.doctorName = '가상원장' }
$s = (Read-JsonFile (Join-Path $d 'settings.json')).Data
T 'update-settings-json' @($s.extraKey, $s.emr.doctorName, (Test-Path (Join-Path $d 'settings.json.bak'))) @('keep', '가상원장', $true)

# --- ANSI / broken settings ---
$r2 = New-Root
$txt = (Get-Content (Join-Path $r2 'config\settings.json') -Raw -Encoding UTF8) -replace '"doctorName":\s*""', '"doctorName":  "가상이름"'
[IO.File]::WriteAllBytes((Join-Path $r2 'config\settings.json'), [Text.Encoding]::GetEncoding(949).GetBytes($txt))
T 'settings-ansi-read' (Import-SlotConfig $r2).DoctorName '가상이름'
$r3 = New-Root
[IO.File]::WriteAllText((Join-Path $r3 'config\settings.json'), '{ "work": [', $enc)
T 'settings-broken-kind' (Get-Kind { Import-SlotConfig $r3 }) 'settings-broken'
# restore from .bak
$r4 = New-Root
Update-SettingsJson $r4 { param($s) $s.emr.doctorName = '가상A' }; Update-SettingsJson $r4 { param($s) $s.emr.doctorName = '가상B' }
[IO.File]::WriteAllText((Join-Path $r4 'config\settings.json'), '{ garbage', $enc)
$ok = Restore-SettingsBackup $r4
T 'restore-settings-bak' @($ok, (Import-SlotConfig $r4).DoctorName, @(Get-ChildItem (Join-Path $r4 'config\backup') -Filter 'settings.broken.*.json').Count) @($true, '가상A', 1)
$r5 = New-Root
T 'restore-settings-no-bak' (Restore-SettingsBackup $r5) $false

# --- normalization ---
$r6 = New-Root
Edit-Settings $r6 { param($j) $j.weekdays = @(1, 7, 3, 3) }
$c = Import-SlotConfig $r6
T 'weekdays-7-to-0' @($c.Weekdays) @(0, 1, 3)
Edit-Settings $r6 { param($j) $j.weekdays = @() }
$c = Import-SlotConfig $r6
T 'weekdays-empty-default' @(@($c.Weekdays), [bool](@($c.Problems) -match '요일')) @(@(1, 2, 3, 4, 5), $true)
Edit-Settings $r6 { param($j) $j.weekdays = @(1, 2, 3, 4, 5); $j.work = @(, @('08:30', '17:00')) }
$c = Import-SlotConfig $r6
T 'work-one-block-pmstart' @($c.Work.Count, (Get-PmStart $c).ToString()) @(1, '12:00:00')
Edit-Settings $r6 { param($j) $j.work = @(@('09:00', '12:30'), @('12:00', '18:00')) }   # overlap
$c = Import-SlotConfig $r6
T 'work-invalid-default' @($c.Work.Count, $c.Work[0][0], $c.Work[1][1], [bool](@($c.Problems) -match '근무')) @(2, '09:00', '18:00', $true)
Edit-Settings $r6 { param($j) $j.work = @(@('13:30', '18:00'), @('09:00', '12:30')) }   # out of order -> sorted
T 'work-sorted' @((Import-SlotConfig $r6).Work[0][0]) @('09:00')
$c2 = Import-SlotConfig $r6
T 'pmstart-two-blocks' (Get-PmStart $c2).ToString() '13:30:00'
$bad = [pscustomobject]@{ Weekdays = @(); Workdays = 5 }
T 'rangeend-guard' (Get-Kind { Get-RangeEnd ([datetime]'2027-03-01') $bad }) ''
$threw = $false; try { [void](Get-RangeEnd ([datetime]'2027-03-01') $bad) } catch { $threw = $true }
T 'rangeend-guard-throws' $threw $true

# --- holidays: user file survives updates, coverage warning ---
$r7 = New-Root
[IO.File]::WriteAllText((Join-Path $r7 'config\holidays.local.json'), '{"add":["2027-05-05","2031-01-02"],"remove":["2027-03-01"]}', $enc)
$c = Import-SlotConfig $r7
T 'holiday-local-merge' @((Test-Holiday ([datetime]'2031-01-02') $c), (Test-Holiday ([datetime]'2027-03-01') $c)) @($true, $false)
$cv = Get-HolidayCoverage $c ([datetime]'2026-12-17') ([datetime]'2027-06-20')
T 'holiday-coverage-ok-far' @($cv.Warning, $cv.LastDate.Year) @('', 2031)
$r8 = New-Root; $c8 = Import-SlotConfig $r8
$lastD = $c8.Holidays | Sort-Object | Select-Object -Last 1
$cv8 = Get-HolidayCoverage $c8 ([datetime]$lastD).AddDays(-30) ([datetime]$lastD).AddDays(-60)
T 'holiday-coverage-warning-near-end' @([bool]$cv8.Warning, ($cv8.Warning -match 'holidays\.local\.json')) @($true, $true)

# --- doctors.json broken ---
$r9 = New-Root
[IO.File]::WriteAllText((Join-Path $r9 'config\doctors.json'), '{ not json', $enc)
$dl = Import-ResidentList $r9
T 'doctors-broken-backed-up' @(@($dl.Doctors).Count, [bool]$dl.Problem, @(Get-ChildItem (Join-Path $r9 'config\backup') -Filter 'doctors.broken.*.json').Count) @(0, $true, 1)
$bk = Join-Path $r9 'config\backup'; Remove-Item $bk -Recurse -Force; New-Item -ItemType File $bk | Out-Null   # a file where the backup folder must be: backup fails
$threw = $false; try { Save-ResidentList $r9 @([pscustomobject]@{ Name = '가상C'; Year = 1 }) '' } catch { $threw = $true }
T 'doctors-broken-save-blocked-without-backup' @($threw, (Get-Content (Join-Path $r9 'config\doctors.json') -Raw)) @($true, '{ not json')
Remove-Item $bk -Force
Save-ResidentList $r9 @([pscustomobject]@{ Name = '가상C'; Year = 1 }) ''
T 'doctors-broken-save-after-backup' @((Import-ResidentList $r9).Doctors[0].Name, @(Get-ChildItem (Join-Path $r9 'config\backup') -Filter 'doctors.broken.*.json').Count) @('가상C', 1)
Complete-Tests

# Screen reading, pure parts (WP2a): bands, ink, flat selected row, row-count match, scroll verdict, grid signature, row merge, doctor header word. Synthetic bitmaps only.
. (Join-Path $PSScriptRoot '_Harness.ps1'); $root = New-TestRoot -UserConfig
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient
foreach ($f in 'core\Core.ps1', 'io\Config.ps1', 'io\EmrAutomation.ps1', 'io\ScreenReader.ps1', 'io\SessionReader.ps1', 'io\FastEmr.ps1') { . (Join-Path $root $f) }
$ErrorActionPreference = 'Stop'
$C = [System.Drawing.Color]

function New-Canvas([int]$W = 200, [int]$H = 200) { $b = New-Object System.Drawing.Bitmap $W, $H; $g = [System.Drawing.Graphics]::FromImage($b); $g.Clear($C::White); $g.Dispose(); , $b }
function Add-Line($b, [int]$LineY, [int]$LineH, $Color, [int]$X0 = 10, [int]$X1 = 190) { for ($yy = $LineY; $yy -lt $LineY + $LineH; $yy++) { for ($xx = $X0; $xx -lt $X1; $xx++) { $b.SetPixel($xx, $yy, $Color) } } }

# --- bands and ink ---
$b = New-Canvas; Add-Line $b 20 8 $C::Black; Add-Line $b 50 8 $C::Black; Add-Line $b 80 8 $C::Black
$bands = @(Get-TextBands $b 0 200 0)
T 'bands-basic' @($bands.Count, $bands[0].Top, $bands[0].Bottom) @(3, 20, 27)
$b2 = New-Canvas; Add-Line $b2 20 8 ([System.Drawing.Color]::FromArgb(255, 220, 20, 20)); $b3 = New-Canvas; Add-Line $b3 20 8 ([System.Drawing.Color]::FromArgb(255, 20, 20, 220))
T 'ink-red-text' @(Get-TextBands $b2 0 200 0).Count 1
T 'ink-blue-text' @(Get-TextBands $b3 0 200 0).Count 1
T 'ink-light-grey-not-ink' (Test-InkPixel ([System.Drawing.Color]::FromArgb(255, 200, 200, 200))) $false
# selected row: blue background with white text -> flat copy has black text on white, and exactly one band for that row
$b4 = New-Canvas; Add-Line $b4 40 14 ([System.Drawing.Color]::FromArgb(255, 0, 100, 200)) 0 200   # selected row background
for ($x = 20; $x -lt 60; $x++) { for ($y = 44; $y -lt 50; $y++) { $b4.SetPixel($x, $y, $C::White) } }   # white text
$flat = ConvertTo-FlatGridBitmap $b4 0 200
T 'flat-selected-row-has-ink' @(@(Get-TextBands $flat 0 200 0).Count, ($flat.GetPixel(100, 42).R -gt 200), ($flat.GetPixel(30, 46).R -lt 100)) @(1, $true, $true)
T 'flat-leaves-other-rows' ($flat.GetPixel(100, 10).R) 255

# --- row count ---
$bd = @(@{ Top = 20; Bottom = 27 }, @{ Top = 50; Bottom = 57 }, @{ Top = 80; Bottom = 87 })
T 'rowcount-all-ok' (Test-RowCountMatch $bd @(24, 54, 84) 200 22 $true).Ok $true
T 'rowcount-middle-miss-fails' (Test-RowCountMatch $bd @(24, 84) 200 22 $true).Ok $false
T 'rowcount-bottom-partial-ok' (Test-RowCountMatch @(@{ Top = 20; Bottom = 27 }, @{ Top = 185; Bottom = 199 }) @(24) 200 22 $true).Ok $true
T 'rowcount-bottom-miss-full-row-fails' (Test-RowCountMatch $bd @(24, 54) 200 22 $true).Ok $false
T 'rowcount-bottom-partial-not-allowed' (Test-RowCountMatch @(@{ Top = 20; Bottom = 27 }, @{ Top = 185; Bottom = 199 }) @(24) 200 22 $false).Ok $false

# --- plausibility ---
T 'plausible-8h-block-ok' (Test-OcrPassPlausible @([pscustomobject]@{ Start = '09:00'; End = '17:00' })) $true
T 'plausible-16h-limit-ok' (Test-OcrPassPlausible @([pscustomobject]@{ Start = '06:00'; End = '22:00' })) $true   # 16 hours is the limit
T 'plausible-end-before-start-fails' (Test-OcrPassPlausible @([pscustomobject]@{ Start = '10:00'; End = '09:00' })) $false

# --- scroll verdict, signature ---
T 'scroll-verdict-moved' (Get-ScrollVerdict 'a' 'b' 190 200 22) 'moved'
T 'scroll-verdict-stuck' (Get-ScrollVerdict 'a' 'a' 195 200 22) 'stuck'
T 'scroll-verdict-end' (Get-ScrollVerdict 'a' 'a' 120 200 22) 'end'
$r1 = @([pscustomobject]@{ Start = '09:00'; PtNo = '11111111'; Name = 'A' }, [pscustomobject]@{ Start = '09:30'; PtNo = '22222222'; Name = 'B' })
T 'grid-changed-same' (Test-GridChanged (Get-GridSignature $r1) (Get-GridSignature $r1)) $false
T 'grid-changed-different' (Test-GridChanged (Get-GridSignature $r1) (Get-GridSignature @($r1[1]))) $true

# --- merge: unreadable rows ---
function Row($s, $e, $no, $nm, $page, $plan = '') { [pscustomobject]@{ Start = [timespan]$s; End = [timespan]$e; Y = 0; Name = $nm; PtNo = $no; Plan = $plan; Memo = ''; Dept = ''; Page = $page } }
$acc = @((Row '09:00' '09:30' '' '(판독 불가)' 0))
$m = @(Merge-EmrPageRows $acc @((Row '09:00' '09:30' '33333333' 'ZZ다른' 0)))
T 'merge-unreadable-no-steal' $m.Count 2
$m = @(Merge-EmrPageRows $acc @((Row '09:00' '09:30' '33333333' 'ZZ가상' 1 'prep #36')))
T 'merge-unreadable-filled' @($m.Count, $m[0].PtNo, $m[0].Name, $m[0].Plan) @(1, '33333333', 'ZZ가상', 'prep #36')
$acc2 = @((Row '09:00' '09:30' '' '(판독 불가)' 0), (Row '09:00' '09:30' '44444444' 'ZZ둘' 0))
$m = @(Merge-EmrPageRows $acc2 @((Row '09:00' '09:30' '44444444' 'ZZ둘' 1)))
T 'merge-strong-first' @($m.Count, $m[0].Name) @(2, '(판독 불가)')

# --- doctor header word ---
function W($t, $x) { [pscustomobject]@{ Text = $t; X = $x; Y = 60; W = 40; H = 12 } }
$ws = @((W '김가상민' 100), (W '이가상민' 200), (W '박가상' 300))
T 'doctor-header-exact-first' (Select-DoctorHeaderWord $ws '이가상민').X 200
T 'doctor-header-partial-other-surname-fails' ($null -eq (Select-DoctorHeaderWord @((W '김가상민' 100)) '이가상민')) $true
T 'doctor-header-partial-noise-ok' (Select-DoctorHeaderWord @((W '|이가상민' 100)) '이가상민').X 100
T 'doctor-header-partial-ambiguous-fails' ($null -eq (Select-DoctorHeaderWord @((W '|이가상민' 100), (W '이가상민.' 200)) '이가상민')) $true
Complete-Tests

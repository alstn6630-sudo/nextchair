# InstallLocation tests: a program folder that OneDrive syncs gets a warning (the case records in data\ would go to the cloud).
. (Join-Path $PSScriptRoot '_Harness.ps1') -Strict
$root = New-TestRoot
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
. (Join-Path $root 'ui\FirstRun.ps1')
$w1 = Get-InstallLocationWarning 'C:\Users\가상\OneDrive\Desktop\nextchair'
T 'onedrive-warning' @([bool]$w1, ($w1 -match 'OneDrive'), ($w1 -match 'data')) @($true, $true, $true)
T 'onedrive-warning-company-name' ([bool](Get-InstallLocationWarning 'C:\Users\가상\OneDrive - 가상병원\nextchair')) $true
T 'onedrive-none-plain-folder' (Get-InstallLocationWarning 'C:\NextChair') ''
T 'onedrive-none-similar-name' (Get-InstallLocationWarning 'C:\Users\가상\Desktop\MyOneDriveNotes\nextchair') ''
Complete-Tests

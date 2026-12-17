@echo off
rem Starts NextChair (no install needed). Double-click this file.
rem The whole block is read before it runs, so an updater may replace this file meanwhile.
(
  if exist "%~dp0temp\update\applying.json" powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\Restore-Previous.ps1" -Auto
  if exist "%~dp0tools\cua-driver\cua-driver.exe" "%~dp0tools\cua-driver\cua-driver.exe" telemetry disable >nul 2>&1
  powershell -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0ui\App.ps1"
  if errorlevel 1 powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\Show-StartFailure.ps1"
  exit /b
)

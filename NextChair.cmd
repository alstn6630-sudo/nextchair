@echo off
rem Starts NextChair (no install needed). Double-click this file.
if exist "%~dp0tools\cua-driver\cua-driver.exe" "%~dp0tools\cua-driver\cua-driver.exe" telemetry disable >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0ui\App.ps1"

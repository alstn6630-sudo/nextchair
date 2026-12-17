@echo off
rem Puts the previous NextChair version back (asks first).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\Restore-Previous.ps1"
pause

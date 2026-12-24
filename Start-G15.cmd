@echo off
cd /d "%~dp0"
powershell.exe -NoProfile -Command "Start-Process -FilePath '%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe' -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File ""%~dp0Start-G15.ps1""' -ErrorAction Stop"
if errorlevel 1 pause
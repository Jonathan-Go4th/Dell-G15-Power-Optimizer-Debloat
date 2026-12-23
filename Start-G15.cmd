@echo off
cd /d "%~dp0"
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -WorkingDirectory (Get-Location).Path -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File .\Start-G15.ps1'"

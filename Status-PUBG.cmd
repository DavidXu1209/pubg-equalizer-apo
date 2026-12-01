@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\Manage-PUBG.ps1" -Action Status -Pause

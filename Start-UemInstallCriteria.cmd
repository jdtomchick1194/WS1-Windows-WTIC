@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -File "%~dp0Start-UemInstallCriteria.ps1"
if errorlevel 1 pause

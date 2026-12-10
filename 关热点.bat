@echo off
chcp 65001 >nul
set "SELF=%~f0"
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -FilePath $env:SELF -Verb RunAs" & exit /b)
set "HOTSPOT_PS1=%~dp0hotspot.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText($env:HOTSPOT_PS1, [Text.Encoding]::UTF8))) off"
pause

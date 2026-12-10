@echo off
chcp 65001 >nul
set "SELF=%~f0"
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -FilePath $env:SELF -Verb RunAs" & exit /b)
set "HOTSPOT_PS1=%~dp0hotspot.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText($env:HOTSPOT_PS1, [Text.Encoding]::UTF8))) on"
echo.
echo 中间宽带断一两秒是正常的。热点名称和密码在 设置 - 网络和 Internet - 移动热点 里看。
pause

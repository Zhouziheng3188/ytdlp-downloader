@echo off
chcp 65001 >nul
title yt-dlp 下载台 (调试模式)
cd /d "%~dp0"
echo 正在启动 yt-dlp 下载台（此窗口关闭即停止服务）...
echo.
if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" (
    "%ProgramFiles%\PowerShell\7\pwsh.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1"
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1"
)
echo.
echo [服务已退出] 按任意键关闭窗口...
pause >nul

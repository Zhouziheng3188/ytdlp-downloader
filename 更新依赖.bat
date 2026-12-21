@echo off
chcp 65001 >nul
title 更新 yt-dlp / ffmpeg
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\update-deps.ps1" %*
echo.
pause

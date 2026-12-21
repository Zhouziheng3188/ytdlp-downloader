@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo 正在关闭 yt-dlp 下载台...
powershell -NoProfile -Command "try{Invoke-WebRequest -UseBasicParsing -Uri 'http://localhost:8977/api/shutdown' -TimeoutSec 3 | Out-Null; '服务已关闭'}catch{'服务未在运行'}"
timeout /t 2 >nul

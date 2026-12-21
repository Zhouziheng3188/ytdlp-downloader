@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo ============================================
echo   把本目录的改动推送到 GitHub
echo   仓库：Zhouziheng3188/ytdlp-downloader
echo ============================================
echo.

git add -A
git commit -m "update: %date% %time%"
if errorlevel 1 echo （没有需要提交的改动，继续尝试推送）

git push
if errorlevel 1 (
  echo.
  echo 推送失败：检查网络 / 代理，或重新登录 GitHub
) else (
  echo.
  echo 已推送到 https://github.com/Zhouziheng3188/ytdlp-downloader
)
echo.
pause

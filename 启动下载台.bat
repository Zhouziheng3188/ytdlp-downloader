@echo off
chcp 65001 >nul
title yt-dlp 下载台
cd /d "%~dp0"
start "" wscript.exe "%~dp0launch-hidden.vbs"
exit

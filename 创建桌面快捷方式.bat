@echo off
chcp 65001 >nul
cd /d "%~dp0"
set "TARGET=%~dp0启动下载台.bat"
set "LNK=%USERPROFILE%\Desktop\yt-dlp 下载台.lnk"
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut('%LNK%'); $s.TargetPath='%TARGET%'; $s.WorkingDirectory='%~dp0'; $s.IconLocation='%SystemRoot%\System32\shell32.dll,137'; $s.Save()"
echo 已在桌面创建快捷方式：yt-dlp 下载台
timeout /t 2 >nul

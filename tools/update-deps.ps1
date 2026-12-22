# ============================================================
#  一键更新依赖：把最新的 yt-dlp.exe / ffmpeg.exe 放到项目 bin\ 里
#  用法：双击「更新依赖.bat」，或
#        powershell -File tools\update-deps.ps1 [-Ffmpeg]
#  -Ffmpeg  强制重新下载 ffmpeg（默认只在缺失时下）
# ============================================================
param([switch]$Ffmpeg)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Bin  = Join-Path $Root 'bin'
if (-not (Test-Path -LiteralPath $Bin)) { New-Item -ItemType Directory -Force -Path $Bin | Out-Null }

function Say($msg, $color = 'Gray') { Write-Host $msg -ForegroundColor $color }

function Download-File($Url, $Dest) {
    $old = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $Url -OutFile $Dest -UseBasicParsing -TimeoutSec 900 `
            -Headers @{ 'User-Agent' = 'ytdlp-gui-updater' }
    } finally {
        $ProgressPreference = $old
    }
}

function Stop-Server {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*server.ps1*' } |
        ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop } catch { } }
    Start-Sleep -Milliseconds 800
}

function Start-Server {
    $vbs = Join-Path $Root 'launch-hidden.vbs'
    if (Test-Path -LiteralPath $vbs) {
        Start-Process -FilePath 'wscript.exe' -ArgumentList @("`"$vbs`"") | Out-Null
        Say "  下载台已重启，浏览器稍后会自动打开" 'Green'
    } else {
        Say "  没找到 launch-hidden.vbs，请手动双击「启动下载台.bat」" 'Yellow'
    }
}

Say "============================================" 'Cyan'
Say "  更新 yt-dlp / ffmpeg（绿色版，放项目 bin\）" 'Cyan'
Say "============================================" 'Cyan'
Say ""

# ------------------------------------------------------------
# 1) yt-dlp
# ------------------------------------------------------------
$okYtdlp = $false
try {
    Say "[1/2] 查询 yt-dlp 最新版本…"
    $rel = Invoke-RestMethod 'https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest' `
        -Headers @{ 'User-Agent' = 'ytdlp-gui-updater' } -TimeoutSec 60
    $asset = @($rel.assets) | Where-Object { $_.name -eq 'yt-dlp.exe' } | Select-Object -First 1
    if (-not $asset) { throw '没在最新 release 里找到 yt-dlp.exe' }

    $tmp = Join-Path $Bin 'yt-dlp.new.exe'
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    Say "      版本 $($rel.tag_name)，下载中（约 22MB）…"
    Download-File $asset.browser_download_url $tmp
    if ((Get-Item $tmp).Length -lt 5MB) { throw '下载到的文件太小，可能被网络拦截了' }

    Stop-Server
    $dst = Join-Path $Bin 'yt-dlp.exe'
    Move-Item -LiteralPath $tmp -Destination $dst -Force
    $v = (& $dst --version 2>$null | Select-Object -First 1)
    Say "      ✓ yt-dlp $v 已就位：bin\yt-dlp.exe" 'Green'
    $okYtdlp = $true
} catch {
    Say "      ✗ yt-dlp 更新失败：$($_.Exception.Message)" 'Red'
    Say "        检查网络/代理后重试；不影响已有的旧版本" 'DarkGray'
}

# ------------------------------------------------------------
# 2) ffmpeg（只在缺失或 -Ffmpeg 时下载）
# ------------------------------------------------------------
$ffPath = Join-Path $Bin 'ffmpeg.exe'
if ((Test-Path -LiteralPath $ffPath) -and -not $Ffmpeg) {
    $fv = (& $ffPath -version 2>$null | Select-Object -First 1)
    Say "[2/2] ffmpeg 已存在，跳过（要强制重装就运行：更新依赖.bat 时加 -Ffmpeg）"
    Say "      $fv" 'DarkGray'
} else {
    try {
        Say "[2/2] 下载 ffmpeg 绿色版（约 100MB，耐心等一下）…"
        $zip = Join-Path $env:TEMP 'ffmpeg-portable.zip'
        $tmpDir = Join-Path $env:TEMP 'ffmpeg-portable-x'
        Remove-Item $zip, $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        Download-File 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip' $zip
        Say "      解压中…"
        Expand-Archive -LiteralPath $zip -DestinationPath $tmpDir -Force
        $src = Get-ChildItem $tmpDir -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1
        if (-not $src) { throw '压缩包里没找到 ffmpeg.exe' }
        Stop-Server
        Copy-Item -LiteralPath $src.FullName -Destination $ffPath -Force
        $fv = (& $ffPath -version 2>$null | Select-Object -First 1)
        Say "      ✓ ffmpeg 已就位：bin\ffmpeg.exe" 'Green'
        Say "      $fv" 'DarkGray'
        Remove-Item $zip, $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    } catch {
        Say "      ✗ ffmpeg 下载失败：$($_.Exception.Message)" 'Red'
        Say "        可以手动把 ffmpeg.exe 放进 bin\ 目录，效果一样" 'DarkGray'
    }
}

# ------------------------------------------------------------
# 3) deno（YouTube 的 JS 挑战靠它，缺了会丢清晰度 / 解析失败）
# ------------------------------------------------------------
try {
    Say "[3/3] 查询 deno 最新版本…"
    $drel = Invoke-RestMethod 'https://api.github.com/repos/denoland/deno/releases/latest' `
        -Headers @{ 'User-Agent' = 'ytdlp-gui-updater' } -TimeoutSec 60
    $dasset = @($drel.assets) | Where-Object { $_.name -eq 'deno-x86_64-pc-windows-msvc.zip' } | Select-Object -First 1
    if (-not $dasset) { throw '没在 deno 最新 release 里找到 Windows 版' }

    $durl = $dasset.browser_download_url

    # 版本已经一样就不重复下
    $denoExe = Join-Path $Bin 'deno.exe'
    $cur = ''
    if (Test-Path -LiteralPath $denoExe) {
        try { $cur = ((((& $denoExe --version 2>$null | Select-Object -First 1) -replace '^deno\s+', '') -split '\s+')[0]).Trim() } catch { }
    }
    if ($cur -and $drel.tag_name.TrimStart('v') -eq $cur) {
        Say "      deno 已是最新（$cur），跳过" 'DarkGray'
    } else {
        $dzip = Join-Path $env:TEMP 'deno-portable.zip'
        $dx   = Join-Path $env:TEMP 'deno-portable-x'
        Remove-Item $dzip, $dx -Recurse -Force -ErrorAction SilentlyContinue
        Say "      下载 $($drel.tag_name)（约 42MB）…"
        Download-File $durl $dzip
        Expand-Archive -LiteralPath $dzip -DestinationPath $dx -Force
        $dsrc = Get-ChildItem $dx -Recurse -Filter 'deno.exe' | Select-Object -First 1
        if (-not $dsrc) { throw '压缩包里没找到 deno.exe' }
        Stop-Server
        Copy-Item -LiteralPath $dsrc.FullName -Destination $denoExe -Force
        Remove-Item $dzip, $dx -Recurse -Force -ErrorAction SilentlyContinue
        Say "      ✓ deno 已就位：bin\deno.exe（$((& $denoExe --version 2>$null | Select-Object -First 1))）" 'Green'
    }
} catch {
    Say "      ✗ deno 更新失败：$($_.Exception.Message)" 'Red'
    Say "        YouTube 可能丢一部分清晰度或解析失败，其他站点不受影响" 'DarkGray'
}

# ------------------------------------------------------------
Say ""
Say "启动下载台…"
Start-Server
Say ""
Say "完成。bin\ 里的这两个文件就是全部依赖，整个文件夹可以随时搬走。" 'Cyan'

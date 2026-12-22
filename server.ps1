# ============================================================
#  yt-dlp 下载台 · 本地服务
#  纯 PowerShell 7 + HttpListener，无第三方依赖
#  用法： pwsh -NoProfile -ExecutionPolicy Bypass -File server.ps1
# ============================================================
param(
    [int]$Port = 8977,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# 让子进程（yt-dlp）统一输出 UTF-8，避免中文乱码
$env:PYTHONIOENCODING = 'utf-8'
$env:PYTHONUTF8 = '1'

$Root         = $PSScriptRoot
$WebRoot      = Join-Path $Root 'web'
$TempRoot     = Join-Path $env:TEMP 'ytdlp-gui'
$SettingsFile = Join-Path $Root 'settings.json'
New-Item -ItemType Directory -Force -Path $TempRoot | Out-Null

# ------------------------------------------------------------
# 工具探测
# ------------------------------------------------------------
function Resolve-Tool {
    param([string]$Name, [string[]]$Fallbacks)
    # 先找项目内的绿色版（bin\），再退回系统安装 / PATH
    foreach ($f in $Fallbacks) { if ($f -and (Test-Path -LiteralPath $f)) { return $f } }
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$BinDir = Join-Path $Root 'bin'
$CookiesDir  = Join-Path $Root 'cookies'
$CookiesFile = Join-Path $CookiesDir 'cookies.txt'

# 项目内的 bin 一定在 PATH 最前面：yt-dlp 才能自动发现同目录的 deno（解 YouTube JS 挑战用）
if (Test-Path -LiteralPath $BinDir) {
    if (($env:PATH -split ';') -notcontains $BinDir) { $env:PATH = $BinDir + ';' + $env:PATH }
}

$script:Ytdlp = Resolve-Tool 'yt-dlp' @(
    (Join-Path $BinDir 'yt-dlp.exe'),
    'C:\Program Files (x86)\yt-dlp\yt-dlp.exe',
    'C:\Program Files\yt-dlp\yt-dlp.exe',
    "$env:LOCALAPPDATA\Programs\yt-dlp\yt-dlp.exe"
)
$script:Ffmpeg = Resolve-Tool 'ffmpeg' @(
    (Join-Path $BinDir 'ffmpeg.exe'),
    'C:\Program Files\ffmpeg\bin\ffmpeg.exe',
    'C:\ffmpeg\bin\ffmpeg.exe'
)

# 把 ffmpeg 所在目录塞进 PATH，yt-dlp 才能直接调到它
$script:FfLocation = $null
if ($script:Ffmpeg) {
    $script:FfLocation = Split-Path -Parent $script:Ffmpeg
    if (($env:PATH -split ';') -notcontains $script:FfLocation) {
        $env:PATH = $script:FfLocation + ';' + $env:PATH
    }
}

# deno：YouTube 的 JS 挑战要靠它，缺了会丢清晰度甚至解析失败
$script:Deno = Resolve-Tool 'deno' @(
    (Join-Path $BinDir 'deno.exe')
)
$script:DenoVersion = ''
if ($script:Deno) {
    try { $script:DenoVersion = (((& $script:Deno --version 2>$null | Select-Object -First 1) -replace '^deno\s+', '') -split '\s+')[0] } catch { }
}

if (-not $script:Ytdlp) {
    Write-Host "未找到 yt-dlp，请先安装：https://github.com/yt-dlp/yt-dlp" -ForegroundColor Red
    exit 1
}

$script:YtdlpVersion = '未知'
try { $script:YtdlpVersion = (& $script:Ytdlp --version 2>$null | Select-Object -First 1) } catch { }

# ------------------------------------------------------------
# 设置
# ------------------------------------------------------------
$DefaultOut = Join-Path $env:USERPROFILE 'Downloads'

$script:Settings = [ordered]@{
    outDir      = $DefaultOut
    mode        = 'video'
    quality     = '1080'
    audioFormat = 'mp3'
    subs        = 'none'
    embedSubs   = $true
    embedThumb  = $false
    embedMeta   = $true
    playlist    = $false
    browser     = 'none'
    proxy       = 'auto'
}

if (Test-Path -LiteralPath $SettingsFile) {
    try {
        $loaded = Get-Content -LiteralPath $SettingsFile -Raw -Encoding utf8 | ConvertFrom-Json
        foreach ($k in @($script:Settings.Keys)) {
            if ($null -ne $loaded.$k) { $script:Settings[$k] = $loaded.$k }
        }
    } catch { }
}
if (-not (Test-Path -LiteralPath $script:Settings.outDir)) {
    try { New-Item -ItemType Directory -Force -Path $script:Settings.outDir | Out-Null } catch { }
}

# ------------------------------------------------------------
# 代理：读 Windows 系统代理（Clash/V2Ray 等开了系统代理时自动生效）
# ------------------------------------------------------------
function Get-SystemProxy {
    try {
        $k = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        if ($k.ProxyEnable -eq 1 -and $k.ProxyServer) {
            $v = [string]$k.ProxyServer
            if ($v -match '=') {
                # 形如 http=127.0.0.1:7890;https=127.0.0.1:7890
                $m = [regex]::Match($v, '(?:https|http)=([^;]+)')
                if ($m.Success) { $v = $m.Groups[1].Value }
            }
            $v = $v.Trim()
            if ($v -and $v -notmatch '^[a-z]+://') { $v = 'http://' + $v }
            return $v
        }
    } catch { }
    return $null
}

# 返回给 yt-dlp 的 --proxy 值；空字符串表示直连
function Get-ProxyArg {
    param([string]$Override)
    $p = [string]$Override
    if (-not $p) { $p = [string]$script:Settings.proxy }
    $val = ''
    if (-not $p -or $p -eq 'auto') {
        $sys = Get-SystemProxy
        if ($sys) { $val = $sys }
    }
    elseif ($p -ne 'none' -and $p -ne 'direct') {
        $val = $p
        if ($val -notmatch '^[a-z]+://') { $val = 'http://' + $val }
    }

    # 同时写进当前进程环境变量：子进程（yt-dlp / ffmpeg）会继承，双保险
    if ($val) {
        $env:HTTP_PROXY = $val
        $env:HTTPS_PROXY = $val
        $env:ALL_PROXY = $val
    } else {
        Remove-Item Env:HTTP_PROXY -ErrorAction SilentlyContinue
        Remove-Item Env:HTTPS_PROXY -ErrorAction SilentlyContinue
        Remove-Item Env:ALL_PROXY -ErrorAction SilentlyContinue
    }
    return $val
}

function Get-CookiesPath {
    # 多站点支持：cookies 文件夹里可以放多个 txt（cookies.txt / bilibili.txt / ...）
    # yt-dlp 只认单个文件，所以这里按行合并成一份临时文件给它；只放一个 cookies.txt 时直接用原文件。
    $files = @(Get-ChildItem -LiteralPath $CookiesDir -Filter '*.txt' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike '说明*' -and $_.Length -gt 0 })
    if ($files.Count -eq 0) { return $null }
    if ($files.Count -eq 1 -and $files[0].Name -eq 'cookies.txt') { return $files[0].FullName }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('# Netscape HTTP Cookie File')
    [void]$sb.AppendLine('# 由下载台自动合并 cookies 文件夹内的多个 txt（不要手改本文件）')
    foreach ($f in $files) {
        foreach ($line in [System.IO.File]::ReadAllLines($f.FullName)) {
            if (-not $line) { continue }
            if ($line.StartsWith('#')) { continue }
            [void]$sb.AppendLine($line.TrimEnd())
        }
    }
    if (-not (Test-Path -LiteralPath $TempRoot)) { New-Item -ItemType Directory -Path $TempRoot -Force | Out-Null }
    $out = Join-Path $TempRoot 'cookies-merged.txt'
    [System.IO.File]::WriteAllText($out, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    return $out
}

function Get-CookieSourceNames {
    @(Get-ChildItem -LiteralPath $CookiesDir -Filter '*.txt' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike '说明*' -and $_.Length -gt 0 } | ForEach-Object { $_.Name })
}

function Save-Settings {
    try {
        ($script:Settings | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $SettingsFile -Encoding utf8
    } catch { }
}

# ------------------------------------------------------------
# 任务表
# ------------------------------------------------------------
$script:Jobs = @{}          # id -> hashtable
$script:ThumbCache = @{}    # 封面图缓存
$script:Seq  = 0
$script:ShutdownRequested = $false

function New-JobId { $script:Seq++; return ("j{0}-{1}" -f $script:Seq, [guid]::NewGuid().ToString('N').Substring(0, 6)) }

function Read-SharedText {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $ms = New-Object System.IO.MemoryStream
        $fs.CopyTo($ms)
        $bytes = $ms.ToArray()
        $ms.Dispose(); $fs.Dispose()
    } catch { return '' }

    if ($bytes.Length -eq 0) { return '' }

    # 先按 UTF-8 严格解码，失败则按系统 ANSI（中文系统为 GBK）解码
    $strict = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $null
    try { $text = $strict.GetString($bytes) } catch { }
    if ($null -eq $text) {
        try { $text = [System.Text.Encoding]::Default.GetString($bytes) } catch { $text = '' }
    }
    return $text.TrimStart([char]0xFEFF)
}

function Format-Duration {
    param([double]$Seconds)
    if (-not $Seconds -or $Seconds -le 0) { return '' }
    $s = [int]$Seconds
    $h = [int][math]::Floor($s / 3600)
    $m = [int][math]::Floor(($s % 3600) / 60)
    $sec = [int]($s % 60)
    if ($h -gt 0) { return ('{0}:{1:00}:{2:00}' -f $h, $m, $sec) }
    return ('{0:00}:{1:00}' -f $m, $sec)
}

# ------------------------------------------------------------
# 启动子进程（下载 / 解析 / 选目录 通用）
# ------------------------------------------------------------
function Quote-Arg {
    param([string]$a)
    if ($null -eq $a) { return '""' }
    if ($a -match '[\s"]') { return '"' + ($a -replace '"', '\"') + '"' }
    return $a
}

function Start-Child {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$StdOut,
        [string]$StdErr,
        [hashtable]$EnvVars,
        [string]$WorkingDir
    )
    $q = @()
    foreach ($a in $Arguments) { $q += (Quote-Arg ([string]$a)) }
    $sp = @{
        FilePath               = $FilePath
        ArgumentList           = $q
        RedirectStandardOutput = $StdOut
        RedirectStandardError  = $StdErr
        NoNewWindow            = $true
        PassThru               = $true
    }
    if ($WorkingDir) { $sp['WorkingDirectory'] = $WorkingDir }
    # 5.1 不支持 -Environment，直接把变量写进当前进程，子进程会继承
    if ($EnvVars) {
        foreach ($k in $EnvVars.Keys) { Set-Item -Path ("Env:" + $k) -Value ([string]$EnvVars[$k]) }
    }
    return Start-Process @sp
}

$script:Utf8Env = @{ PYTHONIOENCODING = 'utf-8'; PYTHONUTF8 = '1'; PYTHONLEGACYWINDOWSSTDIO = '0' }

# ------------------------------------------------------------
# 进度解析
# ------------------------------------------------------------
function Sync-Job {
    param($Job)

    if ($Job.kind -eq 'info') {
        if ($Job.status -eq 'running' -and $Job.proc -and $Job.proc.HasExited) {
            Start-Sleep -Milliseconds 150
            $raw = Read-SharedText $Job.outFile
            $obj = $null
            if ($raw) {
                try { $obj = $raw | ConvertFrom-Json } catch { }
            }

            # 第一段：flat 探测，判断是合集还是单个视频
            if ($Job.phase -eq 1) {
                if (-not $obj) {
                    $Job.finished = (Get-Date)
                    $Job.status = 'error'
                    $Job.error = Get-ErrText $Job
                    return
                }

                $entryCount = 0
                if ($obj.entries) { $entryCount = @($obj.entries).Count }
                $isPlaylist = ($obj._type -eq 'playlist' -or $obj._type -eq 'multi_video') -or $entryCount -gt 1

                if ($isPlaylist) {
                    $pl = $null
                    try {
                        $pl = Simplify-Playlist $obj
                    } catch {
                        $Job.finished = (Get-Date)
                        $Job.status = 'error'
                        $Job.error = '解析异常: ' + $_.Exception.Message
                        return
                    }
                    if ($pl -and @($pl.entries).Count -gt 0) {
                        try { $pl = Add-BiliPartMeta $pl } catch { }
                        $Job.data = $pl
                        $Job.status = 'done'
                        $Job.finished = (Get-Date)
                        return
                    }
                    # 条目为空（常见于平台风控返回 entries:[null]）：退回完整解析再试一次
                }

                # 单个视频：再拉一次带清晰度/字幕的完整信息
                $Job.phase = 2
                $Job.outFile = Join-Path $TempRoot "$($Job.id).info2.json"
                $a2 = @('-J', '--no-warnings', '--no-colors', '--no-playlist', '--socket-timeout', '20', '--retries', '3')
    $ck2 = Get-CookiesPath
    if ($ck2 -and ([string]$script:Settings.browser) -eq 'file') { $a2 += @('--cookies', $ck2) }
                $px2 = Get-ProxyArg
                if ($px2) { $a2 += @('--proxy', $px2) }
                $a2 += $Job.url
                $Job.proc = Start-Child -FilePath $script:Ytdlp -Arguments $a2 -StdOut $Job.outFile -StdErr $Job.errFile -EnvVars $script:Utf8Env
                return
            }

            # 第二段：完整详情
            if ($Job.phase -eq 2) {
                $Job.finished = (Get-Date)
                if ($obj) {
                    try {
                        $Job.data = Simplify-Info $obj
                        $Job.status = 'done'
                    } catch {
                        $Job.status = 'error'
                        $Job.error = '解析异常: ' + $_.Exception.Message
                    }
                } else {
                    $Job.status = 'error'
                    $Job.error = Get-ErrText $Job
                }
                return
            }
        }
        return
    }

    if ($Job.kind -eq 'pick') {
        if ($Job.status -eq 'running' -and $Job.proc -and $Job.proc.HasExited) {
            $Job.finished = (Get-Date)
            $p = (Read-SharedText $Job.outFile).Trim()
            $Job.data = @{ path = $(if ($p) { $p } else { $null }) }
            $Job.status = 'done'
        }
        return
    }

    # download
    if ($Job.status -ne 'running') { return }

    $raw = Read-SharedText $Job.logFile
    if ($raw) {
        $tail = if ($raw.Length -gt 12000) { $raw.Substring($raw.Length - 12000) } else { $raw }

        foreach ($line in ($tail -split "`r?`n")) {
            if ($line -match '^\[download\]\s+Downloading item (\d+) of (\d+)') {
                $Job.item  = [int]$matches[1]
                $Job.total = [int]$matches[2]
            }
            elseif ($line -match '^\[download\]\s+([\d.]+)%\s+of\s+~?\s*([\d.]+\s*[KMG]?i?B)') {
                $Job.itemPct = [double]$matches[1]
                $Job.size    = ($matches[2] -replace '\s+', '')
                if ($line -match '\bat\s+([\d.]+\s*[KMG]?i?B/s)') { $Job.speed = ($matches[1] -replace '\s+', '') }
                if ($line -match 'ETA\s+([\d:]+|Unknown)') { $Job.eta = $matches[1] }
            }
            elseif ($line -match '^\[download\]\s+(\S.*)$' -and $line -match 'has already been downloaded') {
                $Job.itemPct = 100
            }
            elseif ($line -match '^\[Merger\]') { $Job.stage = '合并音视频' }
            elseif ($line -match '^\[(ExtractAudio|VideoConvertor)\]') { $Job.stage = '转换音频' }
            elseif ($line -match '^\[Remuxer?\]') { $Job.stage = '转封装 MP4' }
            elseif ($line -match '^\[Embed(Thumbnail|Subtitle)\]') { $Job.stage = '嵌入字幕/封面' }
            elseif ($line -match '^\[Metadata\]') { $Job.stage = '写入元数据' }
            elseif ($line -match '^\[Fixup') { $Job.stage = '修复容器' }
        }

        # 合集时按“已完成条目 + 当前条目进度”折算总进度
        if ($Job.total -gt 1 -and $Job.item -gt 0) {
            $Job.percent = [math]::Round((($Job.item - 1) + ($Job.itemPct / 100)) / $Job.total * 100, 1)
        } else {
            $Job.percent = $Job.itemPct
        }

        if ($Job.percent -gt 0 -and (-not $Job.stage -or $Job.stage -eq '准备工作')) { $Job.stage = '下载中' }
    }

    if ($Job.proc -and $Job.proc.HasExited) {
        Start-Sleep -Milliseconds 150
        $Job.finished = (Get-Date)
        $raw2 = Read-SharedText $Job.logFile
        $fp = (Read-SharedText $Job.pathFile)
        if ($fp) { $fp = (@($fp -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1).Trim() }

        $succeed = $false
        if ($fp -and (Test-Path -LiteralPath $fp)) { $succeed = $true }
        elseif ($fp) { $succeed = $true }
        elseif ($raw2 -match 'has already been downloaded' -or $raw2 -match '\[download\]\s+100(\.0)?%\s+of') { $succeed = $true }

        if ($Job.status -eq 'cancelled') {
            $Job.stage = '已取消'
        }
        elseif ($succeed) {
            $Job.status = 'done'
            $Job.percent = 100
            $Job.speed = ''; $Job.eta = ''; $Job.stage = '完成'
            if ($fp) { $Job.file = $fp }
        } else {
            $Job.status = 'error'
            $Job.error = Get-ErrorTail $Job
        }
    }
}

# 给英文报错配一句中文处置建议
function Add-ErrHint {
    param([string]$Body)

    $hint = ''
    if ($Body -match 'ConnectionReset|Connection aborted|Connection refused|10054|10060|timed out|Timeout|Temporary failure|Failed to resolve|getaddrinfo|Network is unreachable') {
        $px = Get-SystemProxy
        if ($px) {
            $hint = '（网络没通：本机这个站连不上。你系统里检测到代理 ' + $px + '，请到「网络代理」选「自动」或「自定义」填这个地址后重试）'
        } else {
            $hint = '（网络没通：本机直连不上这个站。若开了代理软件，请到「网络代理」里填代理地址，如 http://127.0.0.1:7890）'
        }
    }
    elseif ($Body -match 'cookie database|Could not copy') {
        $hint = '（读不到浏览器 Cookie：新版 Chrome 会把 Cookie 加密，浏览器开着时还会锁住文件。点任务卡上的「不带 Cookie 重试」多半就能下；确实要登录的站，请把「COOKIE 来源」换成 Edge，或先完全退出 Chrome）'
    }
    elseif ($Body -match 'Sign in to confirm|not a bot') {
        $hint = '（YouTube 要求人机验证：这是出口 IP 被判定为机器人。最有效是把「COOKIE 来源」换成 cookies.txt（项目 cookies 文件夹里放一份登录态导出文件），其次换一个代理节点再试）'
    }
    elseif ($Body -match 'login|Premium|members-only|Private video|age') {
        $hint = '（这条需要登录/会员：到「COOKIE 来源」选 cookies.txt（推荐）或你登录过该网站的浏览器再试）'
    }
    elseif ($Body -match 'No supported JavaScript runtime') {
        $hint = '（缺 JavaScript 运行时：双击「更新依赖.bat」会把 deno 一并装到 bin 目录，装完重试即可）'
    }
    elseif ($Body -match 'HTTP Error 412|352|403') {
        $hint = '（被网站限制了：稍等一会儿重试，或在「COOKIE 来源」选浏览器带上登录态）'
    }
    if ($hint) { return ($hint + " " + $Body) }
    return $Body
}

function Get-ErrText {
    param($Job)
    $text = Get-ErrRaw $Job
    if ($text) { return $text }
    return '无法解析该链接，请检查链接是否有效'
}

function Get-ErrRaw {
    param($Job)
    $err = (Read-SharedText $Job.errFile).Trim()
    $body = ''
    if ($err) {
        $l = @($err -split "`r?`n" | Where-Object { $_.Trim() })
        $body = (($l | Select-Object -Last 2) -join ' | ')
    } else {
        $out = Read-SharedText $Job.logFile
        $hits = @($out -split "`r?`n" | Where-Object { $_ -match 'ERROR[:：]|Unsupported URL|Unable to|Sign in to confirm|not available' })
        if ($hits.Count -gt 0) { $body = (($hits | Select-Object -Last 2) -join ' | ') }
    }
    if (-not $body) { return '' }

    return (Add-ErrHint $body)
}

function Get-ErrorTail {
    param($Job)
    $err = Read-SharedText $Job.errFile
    $out = Read-SharedText $Job.logFile
    $all = (@($out, $err) -join "`n")
    $lines = @($all -split "`r?`n" | Where-Object { $_ -match 'ERROR|error:|Error|异常|失败' })
    if ($lines.Count -gt 0) {
        return (Add-ErrHint (($lines | Select-Object -Last 3) -join ' | '))
    }
    $l = @($all -split "`r?`n" | Where-Object { $_.Trim() })
    if ($l.Count -gt 0) { return (Add-ErrHint (($l | Select-Object -Last 3) -join ' | ')) }
    return '未知错误'
}

function Simplify-Playlist {
    param($j)

    # 注意：PS 5.1 下对 List[object] 用 @() 会抛“参数类型不匹配”，这里全程用普通数组
    $entries = @()
    $i = 0

    $raw = @()
    if ($j.entries) { $raw = @($j.entries) | Where-Object { $null -ne $_ } }

    foreach ($e in $raw) {
        $i++
        if ($i -gt 500) { break }

        $u = $e.url
        if (-not $u -and $e.webpage_url) { $u = $e.webpage_url }
        if (-not $u -and $e.id) { $u = $e.id }

        $t = $e.title
        if (-not $t) { $t = "第 $i 个" }

        $entries += [ordered]@{
            idx      = $i
            id       = $e.id
            title    = $t
            url      = $u
            duration = $e.duration
        }
    }

    $total = $raw.Count
    if ($j.playlist_count -and $j.playlist_count -gt $total) { $total = [int]$j.playlist_count }

    $thumb = $j.thumbnail
    if (-not $thumb -and $raw.Count -gt 0) {
        $first = $raw[0]
        $thumb = $first.thumbnail
        if (-not $thumb -and $first.thumbnails) {
            $b = $first.thumbnails | Where-Object { $_.url } | Select-Object -Last 1
            if ($b) { $thumb = $b.url }
        }
    }

    $plTitle = $j.title
    if (-not $plTitle) { $plTitle = '未命名合集' }

    $plUp = $j.extractor_key
    if ($j.uploader) { $plUp = $j.uploader }
    elseif ($j.channel) { $plUp = $j.channel }
    elseif ($j.uploader_id) { $plUp = $j.uploader_id }

    return [ordered]@{
        kind         = 'playlist'
        id           = $j.id
        title        = $plTitle
        uploader     = $plUp
        entryCount   = $total
        entries      = $entries
        thumbnail    = $thumb
        webpage      = $j.webpage_url
        extractor    = $j.extractor_key
        durationText = ''
        heights      = @()
        isLive       = $false
    }
}

# 合集条目若缺少标题（flat 抓取常见），用 B 站公开接口补齐分P标题/时长/封面
function Add-BiliPartMeta {
    param($data)

    if (-not $data -or -not $data.entries) { return $data }

    $need = 0
    foreach ($e in $data.entries) {
        if (-not $e.title -or $e.title -eq "第 $($e.idx) 个") { $need++ }
    }
    if ($need -eq 0) { return $data }

    $u = [string]$data.webpage
    $q = $null
    $m = [regex]::Match($u, '(BV[0-9A-Za-z]{10})')
    if ($m.Success) { $q = 'bvid=' + $m.Value }
    else {
        $m2 = [regex]::Match($u, '/av(\d+)')
        if ($m2.Success) { $q = 'aid=' + $m2.Groups[1].Value }
    }
    if (-not $q) { return $data }

    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
        $rq = [System.Net.HttpWebRequest]::Create("https://api.bilibili.com/x/web-interface/view?$q")
        $rq.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
        $rq.Referer = 'https://www.bilibili.com/'
        $rq.Timeout = 10000
        $rp = $rq.GetResponse()
        $sr = New-Object System.IO.StreamReader($rp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $txt = $sr.ReadToEnd()
        $sr.Close(); $rp.Close()

        $o = $txt | ConvertFrom-Json
        if ($o.code -eq 0 -and $o.data) {
            $pages = @($o.data.pages)
            if ($pages.Count -gt 0) {
                $k = 0
                foreach ($e in $data.entries) {
                    if ($e.idx -ge 1 -and $e.idx -le $pages.Count) {
                        $p = $pages[$e.idx - 1]
                        if (-not $e.title -or $e.title -eq "第 $($e.idx) 个") {
                            $pt = [string]$p.part
                            if ($pt) { $e.title = "P$($p.page) $pt" } else { $e.title = "P$($p.page)" }
                        }
                        if (-not $e.duration -and $p.duration) { $e.duration = $p.duration }
                    }
                    $k++
                }
            }
            if (-not $data.thumbnail -and $o.data.pic) { $data.thumbnail = [string]$o.data.pic }
        }
    } catch { }

    return $data
}

function Simplify-Info {
    param($j)

    $heights = @()
    if ($j.formats) {
        foreach ($f in $j.formats) {
            if ($f.vcodec -and $f.vcodec -ne 'none' -and $f.height) { $heights += [int]$f.height }
        }
    }
    $heights = @($heights | Sort-Object -Unique -Descending)

    $isPlaylist = ($j._type -eq 'playlist')
    $entryCount = 0
    if ($j.entries) { $entryCount = @($j.entries).Count }

    $thumb = $j.thumbnail
    if (-not $thumb -and $j.thumbnails) {
        $best = $j.thumbnails | Where-Object { $_.url } | Sort-Object -Property @{Expression = { if ($_.width) { $_.width } else { 0 } }} | Select-Object -Last 1
        if ($best) { $thumb = $best.url }
    }

    $date = ''
    if ($j.upload_date -match '^(\d{4})(\d{2})(\d{2})$') { $date = "$($matches[1])-$($matches[2])-$($matches[3])" }

    $up = $j.extractor_key
    if ($j.uploader) { $up = $j.uploader }
    elseif ($j.channel) { $up = $j.channel }
    elseif ($j.uploader_id) { $up = $j.uploader_id }

    return [ordered]@{
        kind         = if ($isPlaylist) { 'playlist' } else { 'video' }
        id           = $j.id
        title        = $j.title
        uploader     = $up
        duration     = $j.duration
        durationText = Format-Duration ([double]($j.duration | ForEach-Object { $_ }))
        thumbnail    = $thumb
        viewCount    = $j.view_count
        uploadDate   = $date
        webpage      = $j.webpage_url
        extractor    = $j.extractor_key
        isLive       = [bool]$j.is_live
        heights      = $heights
        entryCount   = $entryCount
    }
}

# ------------------------------------------------------------
# 创建任务
# ------------------------------------------------------------
function New-InfoJob {
    param([string]$Url)

    $id = New-JobId
    $outFile = Join-Path $TempRoot "$id.info.json"
    $errFile = Join-Path $TempRoot "$id.info.err"
    # 先做 flat 探测：能快速识别“这是合集/列表”还是“单个视频”，并拿到条目清单
    $args = @('-J', '--flat-playlist', '--no-warnings', '--no-colors', '--socket-timeout', '20', '--retries', '3')
    $ck = Get-CookiesPath
    if ($ck -and ([string]$script:Settings.browser) -eq 'file') { $args += @('--cookies', $ck) }
    $px = Get-ProxyArg
    if ($px) { $args += @('--proxy', $px) }
    $args += $Url
    $p = Start-Child -FilePath $script:Ytdlp -Arguments $args -StdOut $outFile -StdErr $errFile -EnvVars $script:Utf8Env

    $job = @{
        id = $id; kind = 'info'; url = $Url; status = 'running'; phase = 1
        proc = $p; outFile = $outFile; logFile = $outFile; errFile = $errFile
        created = (Get-Date); finished = $null; data = $null; error = ''
    }
    $script:Jobs[$id] = $job
    return $job
}

function New-DownloadJob {
    param($req)

    $id      = New-JobId
    $logFile = Join-Path $TempRoot "$id.log"
    $errFile = Join-Path $TempRoot "$id.err"
    $pathFile = Join-Path $TempRoot "$id.path"

    $outDir = [string]$req.outDir
    if (-not $outDir -or -not (Test-Path -LiteralPath $outDir)) { $outDir = $script:Settings.outDir }
    if (-not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

    $a = New-Object System.Collections.Generic.List[string]
    $a.Add('--newline'); $a.Add('--no-colors'); $a.Add('--windows-filenames')
    $a.Add('--no-mtime')
    if ($script:FfLocation) { $a.Add('--ffmpeg-location'); $a.Add($script:FfLocation) }
    $a.Add('--retries'); $a.Add('10')
    $a.Add('--concurrent-fragments'); $a.Add('4')
    $a.Add('--no-simulate')
    $a.Add('--print-to-file'); $a.Add('after_move:filepath'); $a.Add($pathFile)
    $a.Add('-o'); $a.Add((Join-Path $outDir '%(title).150B [%(id)s].%(ext)s'))

    $browser = [string]$req.browser
    if ($browser -eq 'file') {
        $ck = Get-CookiesPath
        if ($ck) { $a.Add('--cookies'); $a.Add($ck) }
    } elseif ($browser -and $browser -ne 'none') { $a.Add('--cookies-from-browser'); $a.Add($browser) }

    $px = Get-ProxyArg ([string]$req.proxy)
    if ($px) { $a.Add('--proxy'); $a.Add($px) }

    $items = ([string]$req.items).Trim()
    $isList = ([bool]$req.playlist) -or ($items -ne '')

    if ($isList) {
        $a.Add('--yes-playlist')
        if ($items -match '^[\d,\-\s]+$') { $a.Add('-I'); $a.Add(($items -replace '\s', '')) }
    } else {
        $a.Add('--no-playlist')
    }

    $mode = [string]$req.mode
    if ($mode -eq 'audio') {
        $af = [string]$req.audioFormat
        if (-not $af) { $af = 'mp3' }
        $a.Add('-x'); $a.Add('--audio-format'); $a.Add($af)
        if ($af -in @('mp3', 'm4a', 'opus', 'vorbis')) { $a.Add('--audio-quality'); $a.Add('0') }
        $a.Add('-f'); $a.Add('ba/b')
    } else {
        $q = [string]$req.quality
        # 一律优先 DASH(https) 格式，HLS(m3u8) 分片在部分网络下会断流报 ffmpeg EOF
        $noHls = '[protocol!*=m3u8]'
        if ($q -eq 'max') {
            # 真最高：不设分辨率上限，源里有什么就下什么（4K/8K 通常只有 VP9 或 AV1）
            $a.Add('-f'); $a.Add("bv*$noHls+ba/b$noHls/bv*+ba/b")
            $a.Add('-S'); $a.Add('res,vcodec:h264,acodec:aac,ext:mp4:m4a')
        } elseif ($q -and $q -ne 'best') {
            $h = [int]$q
            $a.Add('-f'); $a.Add("bv*[height<=$h]$noHls+ba/b[height<=$h]$noHls/b[height<=$h]/b")
            $a.Add('-S'); $a.Add("res:$h,vcodec:h264,acodec:aac,ext:mp4:m4a")
        } else {
            # 最佳 = 1080p 以内最高清晰度，优先 H.264 + AAC（MP4 兼容性最好）
            # 注意：-S 第一位必须是 res，否则 acodec:aac 会把“必须带音轨”排在清晰度前面，
            # 导致最终退化成 360p 的单文件格式（历史 bug）。
            $a.Add('-f'); $a.Add("bv*[height<=1080]$noHls+ba/b[height<=1080]$noHls/b[height<=1080]/b")
            $a.Add('-S'); $a.Add('res,vcodec:h264,acodec:aac,ext:mp4:m4a')
        }
        if ($q -ne 'max') {
            # 真最高不强制 MP4：4K 只有 VP9/AV1，硬塞 MP4 反而可能播不了
            $a.Add('--merge-output-format'); $a.Add('mp4')
            $a.Add('--remux-video'); $a.Add('mp4')
        }
    }

    $subs = [string]$req.subs
    if ($subs -and $subs -ne 'none') {
        $langs = switch ($subs) {
            'zh'   { 'zh.*,zh-Hans.*,zh-CN.*,zh-Hant.*' }
            'en'   { 'en.*' }
            'both' { 'zh.*,zh-Hans.*,zh-CN.*,en.*' }
            default { $subs }
        }
        $a.Add('--write-subs'); $a.Add('--sub-langs'); $a.Add($langs)
        if ($req.embedSubs) { $a.Add('--embed-subs') }
    }
    if ($req.embedThumb) { $a.Add('--embed-thumbnail') }
    if ($req.embedMeta) { $a.Add('--embed-metadata') }

    $a.Add([string]$req.url)

    # 把实际命令行另存一份，排错时一眼能看到（写日志同文件会被重定向覆盖）
    try {
        $cmdLine = '[命令] yt-dlp ' + (($a.ToArray() | ForEach-Object { Quote-Arg ([string]$_) }) -join ' ')
        [System.IO.File]::WriteAllText((Join-Path $TempRoot "$id.cmd.txt"), $cmdLine, [System.Text.Encoding]::UTF8)
    } catch { }

    $p = Start-Child -FilePath $script:Ytdlp -Arguments $a.ToArray() -StdOut $logFile -StdErr $errFile -EnvVars $script:Utf8Env

    $job = @{
        id = $id; kind = 'download'; url = [string]$req.url
        title = [string]$req.title
        status = 'running'; proc = $p
        logFile = $logFile; errFile = $errFile; pathFile = $pathFile
        outDir = $outDir; file = ''
        percent = 0; itemPct = 0; item = 0; total = 0
        speed = ''; eta = ''; size = ''; stage = ''
        created = (Get-Date); finished = $null; error = ''
        req = $req
    }
    $script:Jobs[$id] = $job
    return $job
}

function New-PickJob {
    param([string]$Init)

    $id = New-JobId
    $outFile = Join-Path $TempRoot "$id.pick.txt"
    $errFile = Join-Path $TempRoot "$id.pick.err"
    $code = @'
Add-Type -AssemblyName System.Windows.Forms
$d = New-Object System.Windows.Forms.FolderBrowserDialog
$d.Description = "选择下载保存目录"
$d.ShowNewFolderButton = $true
if ($env:PICK_INIT -and (Test-Path -LiteralPath $env:PICK_INIT)) { $d.SelectedPath = $env:PICK_INIT }
if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
    [System.IO.File]::WriteAllText($env:PICK_OUT, $d.SelectedPath, [System.Text.Encoding]::UTF8)
}
'@
    $tmpScript = Join-Path $TempRoot "$id.pick.ps1"
    [System.IO.File]::WriteAllText($tmpScript, $code, [System.Text.Encoding]::UTF8)

    $exe = (Get-Process -Id $PID).Path
    if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { $exe = 'pwsh.exe' }

    $p = Start-Child -FilePath $exe -Arguments @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $tmpScript) -StdOut $outFile -StdErr $errFile -EnvVars @{ PICK_INIT = $Init; PICK_OUT = $outFile }

    $job = @{
        id = $id; kind = 'pick'; url = ''; status = 'running'
        proc = $p; outFile = $outFile; logFile = $outFile; errFile = $errFile
        created = (Get-Date); finished = $null; data = $null; error = ''
    }
    $script:Jobs[$id] = $job
    return $job
}

# ------------------------------------------------------------
# HTTP 辅助
# ------------------------------------------------------------
function Send-Json {
    param($Ctx, $Obj, [int]$Status = 200)
    try {
        $json = if ($Obj -is [string]) { $Obj } else { $Obj | ConvertTo-Json -Depth 24 -Compress }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $Ctx.Response.StatusCode = $Status
        $Ctx.Response.ContentType = 'application/json; charset=utf-8'
        $Ctx.Response.Headers.Add('Cache-Control', 'no-store')
        $Ctx.Response.ContentLength64 = $bytes.Length
        $Ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    } catch { }
    finally { try { $Ctx.Response.Close() } catch { } }
}

function Send-File {
    param($Ctx, [string]$RelPath)
    $rel = $RelPath.TrimStart('/')
    if (-not $rel) { $rel = 'index.html' }
    $full = Join-Path $WebRoot $rel
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        Send-Json $Ctx @{ ok = $false; error = 'not found' } 404
        return
    }
    $ext = [System.IO.Path]::GetExtension($full).ToLower()
    $types = @{
        '.html' = 'text/html; charset=utf-8'
        '.css'  = 'text/css; charset=utf-8'
        '.js'   = 'application/javascript; charset=utf-8'
        '.svg'  = 'image/svg+xml'
        '.png'  = 'image/png'
        '.ico'  = 'image/x-icon'
        '.json' = 'application/json; charset=utf-8'
    }
    $ct = if ($types.ContainsKey($ext)) { $types[$ext] } else { 'application/octet-stream' }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($full)
        $Ctx.Response.StatusCode = 200
        $Ctx.Response.ContentType = $ct
        $Ctx.Response.Headers.Add('Cache-Control', 'no-cache')
        $Ctx.Response.ContentLength64 = $bytes.Length
        $Ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    } catch { }
    finally { try { $Ctx.Response.Close() } catch { } }
}

function Read-JsonBody {
    param($Ctx)
    try {
        $sr = New-Object System.IO.StreamReader($Ctx.Request.InputStream, [System.Text.Encoding]::UTF8)
        $raw = $sr.ReadToEnd()
        $sr.Dispose()
        if (-not $raw) { return @{} }
        return ($raw | ConvertFrom-Json)
    } catch { return @{} }
}

function Job-Summary {
    param($Job)
    return [ordered]@{
        id      = $Job.id
        kind    = $Job.kind
        url     = $Job.url
        title   = $Job.title
        status  = $Job.status
        percent = [math]::Round([double]$Job.percent, 1)
        item    = $Job.item
        total   = $Job.total
        speed   = $Job.speed
        eta     = $Job.eta
        size    = $Job.size
        stage   = $Job.stage
        outDir  = $Job.outDir
        file    = $Job.file
        error   = $Job.error
        errorKind = $(if ($Job.error -match 'cookie database|Could not copy') { 'cookie' } else { '' })
        created = $Job.created.ToString('HH:mm:ss')
    }
}

# ------------------------------------------------------------
# 请求处理
# ------------------------------------------------------------
function Handle-Request {
    param($Ctx)

    $path   = $Ctx.Request.Url.LocalPath
    $method = $Ctx.Request.HttpMethod

    # ---- 静态资源 ----
    if ($method -eq 'GET' -and ($path -eq '/' -or $path -match '\.(html|css|js|png|svg|ico)$')) {
        Send-File $Ctx $path
        return
    }

    # ---- API ----
    switch -Regex ($path) {

        '^/api/ping$' {
            Send-Json $Ctx ([ordered]@{
                ok            = $true
                ytdlp         = $script:YtdlpVersion
                ytdlpPath     = $script:Ytdlp
                ffmpeg        = [bool]$script:Ffmpeg
                ffmpegPath    = $script:Ffmpeg
                deno          = $script:DenoVersion
                denoPath      = $script:Deno
                cookiesFile   = $CookiesFile
                cookiesReady  = [bool](Get-CookiesPath)
                cookiesList   = @(Get-CookieSourceNames)
                settings      = $script:Settings
                proxyActive   = (Get-ProxyArg)
                proxySystem   = (Get-SystemProxy)
                port          = $Port
                userHome      = $env:USERPROFILE
                downloads     = $DefaultOut
            })
            return
        }

        '^/api/settings$' {
            if ($method -eq 'POST') {
                $b = Read-JsonBody $Ctx
                foreach ($k in @($script:Settings.Keys)) {
                    if ($null -ne $b.$k -and "$($b.$k)" -ne '') { $script:Settings[$k] = $b.$k }
                }
                Save-Settings
                Send-Json $Ctx ([ordered]@{ ok = $true; settings = $script:Settings })
            } else {
                Send-Json $Ctx ([ordered]@{ ok = $true; settings = $script:Settings })
            }
            return
        }

        '^/api/info$' {
            $b = Read-JsonBody $Ctx
            $u = [string]$b.url
            if (-not $u) { Send-Json $Ctx ([ordered]@{ ok = $false; error = '请输入链接' }) 400; return }
            $job = New-InfoJob -Url $u
            Send-Json $Ctx ([ordered]@{ ok = $true; id = $job.id })
            return
        }

        '^/api/download$' {
            $b = Read-JsonBody $Ctx
            if (-not [string]$b.url) { Send-Json $Ctx ([ordered]@{ ok = $false; error = '缺少链接' }) 400; return }
            if ([string]$b.browser -eq 'file' -and -not (Get-CookiesPath)) {
                Send-Json $Ctx ([ordered]@{ ok = $false; error = "没有找到 cookies 文件。请把导出的 cookies.txt 放到：$CookiesDir（B 站等其他站点可以另存成 bilibili.txt 一起放进去，程序会自动合并）" }) 400
                return
            }
            $job = New-DownloadJob -req $b
            Send-Json $Ctx ([ordered]@{ ok = $true; id = $job.id })
            return
        }

        '^/api/pick-folder$' {
            $b = Read-JsonBody $Ctx
            $job = New-PickJob -Init ([string]$b.init)
            Send-Json $Ctx ([ordered]@{ ok = $true; id = $job.id })
            return
        }

        # 网页内目录浏览（替代系统弹窗，稳定不卡）
        '^/api/ls$' {
            $p = [string]$Ctx.Request.QueryString['p']
            if ($p) { try { $p = [uri]::UnescapeDataString($p) } catch { } }

            $drives = @()
            foreach ($dr in [System.IO.DriveInfo]::GetDrives()) {
                try {
                    if ($dr.IsReady -and $dr.DriveType -ne 'NoRootDirectory') {
                        $drives += [ordered]@{ name = $dr.Name; path = $dr.Name }
                    }
                } catch { }
            }

            $cur = $p
            if (-not $cur -or -not (Test-Path -LiteralPath $cur -PathType Container)) {
                if ($cur -and (Test-Path -LiteralPath (Split-Path -Parent $cur) -PathType Container)) { $cur = Split-Path -Parent $cur }
                elseif ($cur -and (Test-Path -LiteralPath $cur)) { $cur = Split-Path -Parent $cur }
                else { $cur = "$env:USERPROFILE" }
            }
            try { $cur = [System.IO.Path]::GetFullPath($cur) } catch { }

            $dirs = @()
            try {
                $items = @(Get-ChildItem -LiteralPath $cur -Directory -ErrorAction Stop | Sort-Object Name)
                foreach ($it in $items) {
                    if ($dirs.Count -ge 400) { break }
                    if ($it.Name.StartsWith('.')) { continue }
                    $dirs += [ordered]@{ name = $it.Name; path = $it.FullName }
                }
            } catch { }

            $parent = $null
            try { $parent = [System.IO.Path]::GetDirectoryName($cur) } catch { }

            Send-Json $Ctx ([ordered]@{
                ok     = $true
                path   = $cur
                parent = $parent
                drives = @($drives)
                dirs   = @($dirs)
            })
            return
        }

        '^/api/task/(?<id>[\w\-]+)$' {
            $id = $matches['id']
            if (-not $script:Jobs.ContainsKey($id)) { Send-Json $Ctx @{ ok = $false; error = '任务不存在' } 404; return }
            $job = $script:Jobs[$id]
            Sync-Job $job
            Send-Json $Ctx ([ordered]@{
                ok     = $true
                id     = $job.id
                status = $job.status
                data   = $job.data
                error  = $job.error
            })
            return
        }

        '^/api/jobs$' {
            $list = @()
            foreach ($k in @($script:Jobs.Keys)) {
                $j = $script:Jobs[$k]
                if ($j.kind -ne 'download') { continue }
                Sync-Job $j
                $list += (Job-Summary $j)
            }
            Send-Json $Ctx ([ordered]@{ ok = $true; jobs = @($list) })
            return
        }

        '^/api/job/(?<id>[\w\-]+)$' {
            $id = $matches['id']
            if (-not $script:Jobs.ContainsKey($id)) { Send-Json $Ctx @{ ok = $false; error = '任务不存在' } 404; return }
            $job = $script:Jobs[$id]
            Sync-Job $job
            $raw = Read-SharedText $job.logFile
            $err = Read-SharedText $job.errFile
            $all = (@($raw, $err) | Where-Object { $_ }) -join "`n"
            if ($all.Length -gt 20000) { $all = $all.Substring($all.Length - 20000) }
            $o = Job-Summary $job
            $o['log'] = $all
            Send-Json $Ctx $o
            return
        }

        '^/api/cancel/(?<id>[\w\-]+)$' {
            $id = $matches['id']
            if ($script:Jobs.ContainsKey($id)) {
                $job = $script:Jobs[$id]
                if ($job.status -eq 'running' -and $job.proc) {
                    try { & taskkill /PID $job.proc.Id /T /F > $null 2>&1 } catch { }
                    $job.status = 'cancelled'
                    $job.stage = '已取消'
                    $job.finished = (Get-Date)
                }
            }
            Send-Json $Ctx @{ ok = $true }
            return
        }

        '^/api/clear-jobs$' {
            $n = 0
            foreach ($k in @($script:Jobs.Keys)) {
                $j = $script:Jobs[$k]
                Sync-Job $j
                if ($j.status -ne 'running') { $script:Jobs.Remove($k); $n++ }
            }
            Send-Json $Ctx ([ordered]@{ ok = $true; removed = $n })
            return
        }

        '^/api/retry/(?<id>[\w\-]+)$' {
            $id = $matches['id']
            if (-not $script:Jobs.ContainsKey($id)) { Send-Json $Ctx ([ordered]@{ ok = $false; error = '任务不存在' }) 404; return }
            $old = $script:Jobs[$id]
            $req = $old.req
            if (-not $req) { Send-Json $Ctx ([ordered]@{ ok = $false; error = '这个任务没有记住参数，请重新解析后再下' }) 400; return }

            $ov = Read-JsonBody $Ctx
            $new = @{}
            if ($req) {
                foreach ($pp in $req.PSObject.Properties) { $new[$pp.Name] = $pp.Value }
            }
            if ($ov) {
                foreach ($pp in $ov.PSObject.Properties) {
                    if ($null -ne $pp.Value) { $new[$pp.Name] = $pp.Value }
                }
            }
            if (-not [string]$new['url']) { Send-Json $Ctx ([ordered]@{ ok = $false; error = '这个任务没有记住链接' }) 400; return }

            try {
                $job = New-DownloadJob -req $new
            } catch {
                Send-Json $Ctx ([ordered]@{ ok = $false; error = ('创建任务失败: ' + $_.Exception.Message) }) 500
                return
            }
            Send-Json $Ctx ([ordered]@{ ok = $true; id = $job.id })
            return
        }

        '^/api/open-folder$' {
            $b = Read-JsonBody $Ctx
            $t = [string]$b.path
            if ($t -and (Test-Path -LiteralPath $t)) {
                $isFile = Test-Path -LiteralPath $t -PathType Leaf
                if ($isFile) { Start-Process explorer.exe "/select,`"$t`"" }
                else { Start-Process explorer.exe "`"$t`"" }
            }
            Send-Json $Ctx @{ ok = $true }
            return
        }

        '^/api/shutdown$' {
            Send-Json $Ctx @{ ok = $true }
            $script:ShutdownRequested = $true
            return
        }

        '^/api/thumb$' {
            $q = [string]$Ctx.Request.QueryString['u']
            if (-not $q) { Send-Json $Ctx @{ ok = $false; error = 'missing u' } 400; return }
            try { $target = [uri]::UnescapeDataString($q) } catch { $target = $q }
            if ($target -notmatch '^https?://') { Send-Json $Ctx @{ ok = $false } 400; return }

            $hit = $null
            if ($script:ThumbCache.ContainsKey($target)) { $hit = $script:ThumbCache[$target] }

            if (-not $hit) {
                try {
                    $u = [uri]$target
                    $ref = "$($u.Scheme)://$($u.Host)/"
                    if ($u.Host -like '*hdslb.com*') { $ref = 'https://www.bilibili.com/' }
                    if ($u.Host -like '*douyinpic.com*' -or $u.Host -like '*douyinvod.com*') { $ref = 'https://www.douyin.com/' }
                    $rq = [System.Net.HttpWebRequest]::Create($target)
                    $rq.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
                    $rq.Referer = $ref
                    $rq.Accept = 'image/avif,image/webp,image/*,*/*;q=0.8'
                    $rq.Timeout = 15000
                    $rp = $rq.GetResponse()
                    $ms = New-Object System.IO.MemoryStream
                    $rp.GetResponseStream().CopyTo($ms)
                    $hit = @{ bytes = $ms.ToArray(); ct = [string]$rp.ContentType }
                    $ms.Dispose(); $rp.Close()
                    if ($script:ThumbCache.Count -gt 60) { $script:ThumbCache.Clear() }
                    $script:ThumbCache[$target] = $hit
                } catch { $hit = $null }
            }

            if (-not $hit -or -not $hit.bytes -or $hit.bytes.Length -eq 0) {
                Send-Json $Ctx @{ ok = $false; error = 'thumb fetch failed' } 404
                return
            }
            try {
                $Ctx.Response.StatusCode = 200
                $Ctx.Response.ContentType = $(if ($hit.ct) { $hit.ct } else { 'image/jpeg' })
                $Ctx.Response.Headers.Add('Cache-Control', 'max-age=600')
                $Ctx.Response.ContentLength64 = $hit.bytes.Length
                $Ctx.Response.OutputStream.Write($hit.bytes, 0, $hit.bytes.Length)
            } catch { }
            finally { try { $Ctx.Response.Close() } catch { } }
            return
        }

        default {
            Send-Json $Ctx @{ ok = $false; error = 'unknown api' } 404
            return
        }
    }
}

# ------------------------------------------------------------
# 启动
# ------------------------------------------------------------
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")

try {
    $listener.Start()
} catch {
    # 端口已被占用：多半是已经开着一个，直接打开浏览器
    try { Start-Process "http://localhost:$Port/" } catch { }
    Write-Host "端口 $Port 已被占用，可能已在运行。" -ForegroundColor Yellow
    Start-Sleep -Seconds 2
    exit 0
}

$url = "http://localhost:$Port/"
Write-Host ""
Write-Host "  yt-dlp 下载台已启动" -ForegroundColor Green
Write-Host "  地址: $url"
Write-Host "  yt-dlp: $script:YtdlpVersion"
Write-Host "  ffmpeg: $(if ($script:Ffmpeg) { '已就绪' } else { '未找到（音视频合并/转码会失败）' })"
Write-Host "  下载目录: $($script:Settings.outDir)"
Write-Host "  关闭此窗口即停止服务。"
Write-Host ""

if (-not $NoBrowser) { try { Start-Process $url } catch { } }

# 清理旧临时文件
try {
    Get-ChildItem $TempRoot -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
        Remove-Item -Force -ErrorAction SilentlyContinue
} catch { }

$lastRequest = Get-Date
$idleLimit   = [TimeSpan]::FromHours(12)

while ($true) {
    $ctx = $null
    try { $ctx = $listener.GetContext() } catch { break }
    $lastRequest = Get-Date

    try {
        Handle-Request $ctx
    } catch {
        try { Send-Json $ctx @{ ok = $false; error = "$($_.Exception.Message)" } 500 } catch { }
    }

    if ($script:ShutdownRequested) { break }

    # 无活跃下载 + 长时间无请求 -> 自动退出
    $active = @($script:Jobs.Values | Where-Object { $_.status -eq 'running' }).Count
    if ($active -eq 0 -and ((Get-Date) - $lastRequest) -gt $idleLimit) { break }
}

try { $listener.Stop(); $listener.Close() } catch { }
Write-Host "服务已停止。" -ForegroundColor Yellow

# yt-dlp 下载台（ytdlp-gui）

给 Windows 上的 [yt-dlp](https://github.com/yt-dlp/yt-dlp) 套一个中文网页界面：双击启动，浏览器里粘链接就能下，不用再开命令行敲参数。

界面分三块：左边「下载链接 + 下载选项」，右边「任务队列 + 日志」。

## 特点

- **零依赖**：服务端只用 Windows 自带的 PowerShell 5.1 + `System.Net.HttpListener`，不需要 Python / Node / .NET 额外安装
- **双击即用**：`启动下载台.bat` 静默拉起后台服务并自动打开浏览器（http://localhost:8977/）
- **合集识别**：YouTube 播放列表、B 站分P / 合集自动展开目录，带每集标题和时长，可按 `1-10`、`1,3,5` 范围下载
- **批量链接**：一行一个链接，一次全部排队，自动去重、自动从混排文字里挑出 URL
- **清晰度 / 编码**：最佳 / 4K / 2K / 1080P / 720P / 480P，优先 H.264 + AAC 封装 MP4，兼容性好
- **仅音频**：MP3 / M4A / FLAC / WAV
- **字幕**：中文 / 英文 / 中英双语，可嵌入画面
- **网页内选目录**：不用系统弹窗，直接在页面里浏览盘符和文件夹
- **代理跟随系统**：默认自动读取 Windows 系统代理（Clash / V2Ray 开着就能下 YouTube），也可直连或自定义
- **多任务队列**：并行下载、实时进度 / 速度 / 剩余时间，失败任务可一键重试（含「不带 Cookie 重试」）、可清空已结束记录
- **B 站封面代理**：绕过防盗链，队列和目录里都能看到封面

## 使用前提

| 依赖 | 说明 |
| --- | --- |
| Windows 10 / 11 | 自带 PowerShell 5.1 即可 |
| [yt-dlp.exe](https://github.com/yt-dlp/yt-dlp/releases) | 默认在 `C:\Program Files (x86)\yt-dlp\yt-dlp.exe` |
| [ffmpeg.exe](https://ffmpeg.org/download.html) | 默认在 `C:\Program Files\ffmpeg\bin\ffmpeg.exe`，用于合并音视频 / 转码 / 嵌入封面字幕 |

装到别的路径也能用，服务启动时会自己找；找不到时页面顶部徽章会显示「未找到」。

## 快速开始

1. 下载或 `git clone` 本仓库
2. 双击 **`启动下载台.bat`**（会自动打开 http://localhost:8977/）
3. 粘贴链接 → 解析 → 选清晰度和保存目录 → 开始下载
4. 不想要桌面图标？双击一次 `创建桌面快捷方式.bat`

出问题想看日志时用 `调试启动.bat`（带控制台窗口）；不想用网页关服务时双击 `停止服务.bat`。

## 目录结构

```
ytdlp-gui/
├─ 启动下载台.bat      日常入口（静默启动 + 开浏览器）
├─ 调试启动.bat        带控制台的前台启动，排查问题用
├─ 停止服务.bat        停止后台服务
├─ 创建桌面快捷方式.bat
├─ launch-hidden.vbs   被 bat 调用的静默启动脚本
├─ server.ps1          本地 HTTP 服务（路由 / 任务队列 / yt-dlp 调用）
├─ settings.json       运行时生成，保存你的默认选项（已加入 .gitignore）
├─ 使用说明.md          面向使用者的详细说明与常见问题
└─ web/
   ├─ index.html
   ├─ style.css
   └─ app.js
```

## 接口一览

| 方法 | 路径 | 作用 |
| --- | --- | --- |
| GET | `/api/ping` | 依赖是否就绪、代理状态 |
| GET/POST | `/api/settings` | 读取 / 保存默认选项 |
| POST | `/api/info` | 解析链接（自动判断是否合集） |
| POST | `/api/download` | 创建下载任务 |
| POST | `/api/retry/{id}` | 用原参数重试，可覆盖部分选项 |
| GET | `/api/jobs` · `/api/job/{id}` | 队列 / 单个任务详情（含日志） |
| POST | `/api/cancel/{id}` · `/api/clear-jobs` | 取消任务 / 清空已结束记录 |
| GET | `/api/ls?p=` | 网页内目录浏览 |
| GET | `/api/thumb?u=` | 封面代理 |
| POST | `/api/open-folder` · `/api/shutdown` | 打开目录 / 关闭服务 |

## 常见问题

**解析或下载报 `ConnectionResetError(10054)`**
YouTube 在国内直连不通。保持「网络代理」为「自动（跟随系统代理）」，先确认你的代理软件（Clash / V2Ray 等）已开启并在运行，页面会显示当前生效的代理地址。

**报 `Could not copy Chrome cookie database`**
新版 Chrome 会加密 Cookie，且浏览器运行时锁住数据库文件。点失败任务卡上的「不带 Cookie 重试」通常就能下；确实需要登录的站点，把「COOKIE 来源」换成 Edge（并先登录好）。

**报 `HTTP Error 403: Forbidden`**
多为 CDN 风控 / 限流，等几分钟再点「重试」；长期 403 时换成 Edge 的登录态再试。

**改了 `server.ps1` 后中文全变乱码 / 一堆 parse error**
PowerShell 5.1 读 `.ps1` 要求 UTF-8 **带 BOM**。编辑保存时请保留 BOM。

**端口 8977 被占用**
改 `server.ps1` 顶部的 `$Port`，同时改 `启动下载台.bat` 和 `launch-hidden.vbs` 里打开的地址。

更多说明见 [使用说明.md](使用说明.md)。

## 免责声明

本工具只是 yt-dlp 的图形外壳，请仅用于下载你有权保存的内容，并遵守各平台的服务条款与当地法律法规。

## License

MIT

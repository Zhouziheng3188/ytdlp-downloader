# yt-dlp 下载台（ytdlp-gui）

给 Windows 上的 [yt-dlp](https://github.com/yt-dlp/yt-dlp) 套一个中文网页界面：双击启动，浏览器里粘链接就能下，不用再开命令行敲参数。

界面分三块：左边「下载链接 + 下载选项」，右边「任务队列 + 日志」。

## 特点

- **零依赖**：服务端只用 Windows 自带的 PowerShell 5.1 + `System.Net.HttpListener`，不需要 Python / Node / .NET 额外安装
- **绿色免安装**：`yt-dlp.exe` 和 `ffmpeg.exe` 放在项目内的 `bin\` 目录，服务优先用自己的那份。整个文件夹拷到任何一台 Windows 上都能直接跑，不写注册表、不改 PATH、不进「程序和功能」
- **双击即用**：`启动下载台.bat` 静默拉起后台服务并自动打开浏览器（http://localhost:8977/）
- **合集识别**：YouTube 播放列表、B 站分P / 合集自动展开目录，带每集标题和时长，可按 `1-10`、`1,3,5` 范围下载
- **批量链接**：一行一个链接，一次全部排队，自动去重、自动从混排文字里挑出 URL
- **清晰度 / 编码**：最佳（≤1080P，H.264+AAC 的 MP4，兼容性最好）/ 真最高（不设上限，4K/8K 会是 VP9 或 AV1，可能输出 MKV）/ 4K / 2K / 1080P / 720P / 480P
- **仅音频**：MP3 / M4A / FLAC / WAV
- **字幕**：中文 / 英文 / 中英双语，可嵌入画面
- **网页内选目录**：不用系统弹窗，直接在页面里浏览盘符和文件夹
- **代理跟随系统**：默认自动读取 Windows 系统代理（Clash / V2Ray 开着就能下 YouTube），也可直连或自定义
- **多任务队列**：并行下载、实时进度 / 速度 / 剩余时间，失败任务可一键重试（含「不带 Cookie 重试」）、可清空已结束记录
- **B 站封面代理**：绕过防盗链，队列和目录里都能看到封面
- **过 YouTube 两道坎**：内置 `deno` 解 JS 挑战（清晰度才全），支持 `cookies\cookies.txt` 登录态（解决「Sign in to confirm you're not a bot」）

## 使用前提

| 依赖 | 说明 |
| --- | --- |
| Windows 10 / 11 | 自带 PowerShell 5.1 即可 |
| yt-dlp.exe | 放在本项目的 `bin\yt-dlp.exe`（绿色版，随 Release 压缩包提供，或由 `更新依赖.bat` 自动下载） |
| ffmpeg.exe | 放在本项目的 `bin\ffmpeg.exe`，用于合并音视频 / 转码 / 嵌入封面字幕（同上） |
| deno.exe | 放在本项目的 `bin\deno.exe`，YouTube 的 JS 挑战要靠它（同上；缺了 YouTube 会丢清晰度甚至解析失败） |

`bin\` 里没有的话，服务也会自动去找系统里已安装的 yt-dlp / ffmpeg（`C:\Program Files (x86)\yt-dlp\`、`C:\Program Files\ffmpeg\bin\` 或 PATH 中）。两者都找不到时页面顶部徽章会显示「未找到」。

## 快速开始

**方式 A：下载完整包（推荐，什么都不用装）**

1. 到 [Releases](../../releases) 下载 `ytdlp-downloader-portable.zip`（已内置 yt-dlp + ffmpeg）
2. 解压到任意目录（路径别用特殊符号）
3. 双击 **`启动下载台.bat`**，浏览器自动打开 http://localhost:8977/
4. 粘贴链接 → 解析 → 选清晰度和保存目录 → 开始下载
5. 想要桌面图标？双击一次 `创建桌面快捷方式.bat`

**方式 B：从仓库源码开始**

```bat
git clone https://github.com/Zhouziheng3188/ytdlp-downloader.git
```

然后双击 **`更新依赖.bat`**：脚本会自动把最新 `yt-dlp.exe` 和 `ffmpeg.exe` 下载到 `bin\`，并顺手启动下载台。之后同样双击 `启动下载台.bat` 使用。

出问题想看日志时用 `调试启动.bat`（带控制台窗口）；不想用网页关服务时双击 `停止服务.bat`。

## 版本更新

| 场景 | 操作 |
| --- | --- |
| 视频站改版导致解析失败 | 双击 **`更新依赖.bat`**，自动拉最新 yt-dlp（这是 90% 的情况） |
| 想强制重装 ffmpeg | 命令行跑 `更新依赖.bat -Ffmpeg` |
| 想同步仓库里的界面/功能更新 | 双击 **`上传更新.bat`** 只对维护者有意义；普通用户重新下 Release 包覆盖即可（`settings.json` 和 `bin\` 不会被覆盖掉） |

## 目录结构

```
ytdlp-downloader/
├─ 启动下载台.bat      日常入口（静默启动 + 开浏览器）
├─ 停止服务.bat        停止后台服务
├─ 调试启动.bat        带控制台的前台启动，排查问题用
├─ 更新依赖.bat        一键把最新 yt-dlp / ffmpeg 下到 bin\
├─ 创建桌面快捷方式.bat
├─ 上传更新.bat        维护者用：把本地改动推到 GitHub
├─ launch-hidden.vbs   被 bat 调用的静默启动脚本
├─ server.ps1          本地 HTTP 服务（路由 / 任务队列 / yt-dlp 调用）
├─ bin\                绿色版依赖（不进 git，随 Release 压缩包分发）
│  ├─ yt-dlp.exe
│  ├─ ffmpeg.exe
│  └─ deno.exe         YouTube JS 挑战用的运行时
├─ cookies\            放 cookies.txt（登录态，已 gitignore）
├─ tools\
│  └─ update-deps.ps1  更新依赖的实际逻辑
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

**以前能下，突然解析失败 / 提示 `Unsupported URL` / 大片视频站同时失灵**
十有八九是站点改版了。双击 **`更新依赖.bat`** 拉最新 yt-dlp 即可，不用动界面代码。

**YouTube 报 `Sign in to confirm you're not a bot`**
YouTube 认定你的出口 IP 是机器人，跟 yt-dlp 版本无关。最有效的是用自己的登录态：导出 `cookies.txt` 放进 `cookies\`，页面「COOKIE 来源」选 `cookies.txt（推荐…）`；其次换一个代理节点，或等十几分钟再试。详细步骤见 [使用说明.md](使用说明.md)。

**提示 `No supported JavaScript runtime could be found` / 清晰度列表不全**
YouTube 的 JS 挑战需要运行时，`bin\deno.exe` 就是干这个的。跑一次 `更新依赖.bat` 会自动补上，页面顶部徽章会显示 `deno 2.x.x`。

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

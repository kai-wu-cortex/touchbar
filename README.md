<p align="center">
  <img src="docs/assets/touchbar-icon.png" width="112" alt="Touch Bar Lab 软件图标" />
</p>

# Touch Bar Lab — 把原生 Touch Bar 搬到 Mac 屏幕

<p align="center">
  <strong>没有实体 Touch Bar，也能把系统按键放在顺手的位置。</strong><br />
  Native macOS Touch Bar on your desktop — floating, vertical, edge notch and Dock layouts.
</p>

<p align="center">
  <a href="README.en.md">English</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="#布局与功能">功能</a> ·
  <a href="#常见问题">FAQ</a> ·
  <a href="#我的其他作品">其他作品</a> ·
  <a href="https://github.com/kai-wu-cortex/touchbar/issues">反馈问题</a>
</p>

**Touch Bar Lab 是一款 macOS 桌面 Touch Bar 工具**，将系统生成的 Touch Bar 画面显示为可操作的屏幕浮窗。它面向没有物理 Touch Bar、但系统仍提供相关服务的 Mac，支持横向、竖向、Dock 两侧和侧边刘海布局，也支持向兼容的 USB 触摸屏投送。

原生按钮、滑条、应用上下文和表情由 macOS 提供；Touch Bar Lab 负责显示、排版与输入映射。它不是重新绘制的一套自定义快捷键，也不模拟 Touch ID。**系统 DFR 私有接口是否可用取决于 macOS 版本与机型，不能保证所有 Mac 都能运行。**

<details>
<summary>查看视频笔记封面：Dock 与两侧 Touch Bar</summary>
<p align="center"><img src="docs/assets/touchbar-video-cover.png" width="480" alt="Touch Bar Lab 视频封面：把 Touch Bar 搬上 Mac 主屏，Dock 两侧显示原生按键" /></p>
封面为 AI 生成的功能示意图，不是实机截图；实际按钮由系统和当前应用决定。
</details>

## 布局与功能

| 布局 | 使用体验 |
| --- | --- |
| 横向悬浮 | 经典长条，按桌面空间自由摆放 |
| 竖向悬浮 | 按钮纵向排列，图标与文字保持正向 |
| Dock 两侧 | 跟随 Dock 可用空间调整，两侧窗口保持同高 |
| 左交互 · 右快捷 | 应用内容优先放左侧，快捷操作优先放右侧，按内容占宽调配完整按键 |
| 侧边刘海 | 贴左边或右边，调整圆角与上下位置，以弹簧动画伸缩 |
| FoloToy 屏幕 | 对应外接小屏的布局与 USB 投送入口 |

- **保留系统内容**：亮度、音量、媒体控制、滑条，以及系统或应用提供的其他 Touch Bar 内容。
- **减少空白**：收紧长段空白，不只把短的一侧拉宽；操作期间固定布局，减少按键跳动。
- **完整显示**：Dock 中段内容可上移并合并；Dock 在屏幕左右侧时改为底部连续单窗。中段上移可以关闭。
- **外观可调**：纯黑、全透明与系统 Liquid Glass 背景；支持按钮材质、宽度、间距、图标大小等调整。
- **侧边交互**：G3 连续曲线设计、弹簧回弹、底部圆弧拖动把手。减少动态效果时直接应用布局。
- **USB 触控回传**：配套固件支持在外接屏幕点按与拖动，映射到 Mac 的原生控件。

### 原生设置与自动隐藏

通过菜单栏“设置…”或 `⌘,` 打开原生 SwiftUI 设置面板，集中调整布局、尺寸、材质、刘海和 USB 投送。窗口外观跟随系统；“关于本软件”提供作者联系入口、其他作品和自愿打赏。

侧边刘海在内容连续 10 秒不变且无人操作时收起；鼠标靠近边缘停留 0.5 秒后展开。展开和收起采用胶囊到刘海的轮廓形变，支持回弹及快速反向，并遵循系统“减少动态效果”。

## 兼容性与限制

| 项目 | 要求或说明 |
| --- | --- |
| 平台 | macOS；编译部署目标为 macOS 13.0，实际运行还依赖系统 DFR 服务 |
| 构建工具 | Xcode，包含 macOS 26 或更新 SDK；不是仅安装 Command Line Tools |
| Liquid Glass | macOS 26 或更新版本；旧系统使用可用的标准外观 |
| 签名 | 构建脚本使用钥匙串中的 Apple Development 身份 |
| 输入授权 | 首次操作按应用中的“启用点击”完成系统授权；入口名称随系统版本变化 |
| 硬件 | 不要求实体 Touch Bar；外接设备投送是可选功能 |
| 性能 | 桌面动画目标 60 fps；兼容 USB 流水投送目标 30 fps。不是跨设备的实测保证 |

此项目使用 macOS 的 DFR 私有接口。系统升级可能改变接口、内容或输入行为。本仓库不声称获得 Apple 官方支持或 Mac App Store 审核；系统服务失败时，镜像可能为空，尤其是原生表情面板。公开源码不等于所有机型均已验证。

## 快速开始

**[下载 Apple Silicon 预览版 DMG](https://github.com/kai-wu-cortex/touchbar/releases/tag/v1.1.0-beta.2)** · [SHA-256 校验文件](https://github.com/kai-wu-cortex/touchbar/releases/download/v1.1.0-beta.2/SHA256SUMS.txt)

DMG 内将应用拖到 Applications 后打开。此包使用 **Apple Development 签名，未经 Apple 公证**，首次运行可能被 macOS 阻止。确认来源及校验值后，按照系统“隐私与安全性”中针对该应用提供的“仍要打开”流程操作；不要关闭全局安全保护。详见 [Apple 官方说明](https://support.apple.com/102445)。此预览包仅提供 arm64，未验证 Intel Mac。

**应用内更新（构建 83 起）：** 在“关于本软件 → 软件更新”或菜单“检查更新…”中获取新版本，可开启每天自动检查及预览版通道。更新包经过签名校验，确认后安装并重启。旧构建 82 需先手动安装本版一次。详见 [OTA 更新说明](docs/UPDATES.md)。

也可以从源码构建：

```sh
git clone https://github.com/kai-wu-cortex/touchbar.git
cd touchbar
./script/build_and_run.sh
```

开始前，在 Xcode 配置开发签名，确认钥匙串中有 Apple Development 证书。

1. 启动后，从菜单栏选择适合自己的 **布局**。
2. 按应用中的 **启用点击** 完成 macOS 输入权限授权。
3. 切回你正在使用的应用，尝试亮度、音量或应用提供的按钮。
4. 在大小调节中设置宽度、间距和图标大小，选择背景材质。

只构建应用包：

```sh
./script/build_and_run.sh --build-only
open "Touch Bar Lab.app"
```

默认输出为仓库根目录的 `Touch Bar Lab.app`。可用 `TOUCH_BAR_LAB_OUTPUT` 改变输出位置。多证书环境可设置 `TOUCH_BAR_LAB_SIGNING_IDENTITY` 或本地 `.signing-identity`。脚本会校验已有应用的 designated requirement；尽量使用同一个签名身份更新，以减少重新授权。

**不要提交证书私钥、签名配置、访问令牌或设备配对信息。** `.signing-identity`、`.signing-requirement` 和构建产物已被 Git 忽略。

## 投送到 USB 触摸屏

| 接收端 | 协商画布 | 说明 |
| --- | --- | --- |
| FoloToy AI Passport | 240 × 320 | 需要兼容的 Touch Bar 接收固件 |
| Waveshare ESP32-S3-Touch-LCD-3.49 | 640 × 172 横屏 | 需要适配板卡版本的 Phosphor Passport 固件和触控回传支持 |

用 USB 数据线连接设备，在设备中打开 **TOUCH BAR**，再在 Mac 菜单栏的 **USB 投送** 选择串口。Mac 按接收端能力排版，保留原色、文字、图标与系统提供的表情分类。

新版协议只发送变化的 RGB565 区域，接收端完成显示后返回确认。菜单显示最近两秒由设备确认完成的更新帧率；画面静止时减少重复发送，所以低更新帧率不一定代表播放卡顿。旧固件可使用兼容模式。

本仓库包含 [通信协议](protocol/touchbar_cast.h) 和 Mac 端发送实现，**不包含设备固件**。固件需另行构建和刷入；Waveshare V1/V2 接线不同，不要混刷。

## 常见问题

### 没有 Touch Bar 的 MacBook Air 能用吗？

Touch Bar Lab 的目标就是在没有实体 Touch Bar 的 Mac 上提供屏幕内的原生操作栏。是否能用还取决于该 Mac 的 macOS 是否提供可用的 DFR 服务；部署目标不代表已验证全部机型。

### 这是原生 Touch Bar，还是快捷键面板？

它镜像 macOS 生成的 Touch Bar 内容，再把点击和拖动映射回系统。当前应用提供的内容会影响显示。它不是 BetterTouchTool 的功能复刻，也不包含 Touch ID。

### 按钮可以显示，为什么点击无效？

先检查应用提示的输入授权，再确认当前运行的应用签名与已授权版本一致。更新时变更签名身份可能要求重新授权；仅重新编译不一定能解决权限问题。

### 为什么表情面板只有关闭按钮？

表情列表由系统扩展生成，扩展状态或渲染超时可能使原生画面为空。先检查 Mac 原生内容与镜像是否同时缺失，并在反馈中注明前台应用与 macOS 版本。项目不以自制备用表情栏替代系统分类。

### 60 fps 和 30 fps 是保证值吗？

不是。60 fps 是桌面动画的目标，30 fps 是兼容 USB 固件的投送目标。两者取决于系统负载、内容变化、设备和固件。屏幕静止时的更新计数不能当作动画帧率。

### 必须连接 FoloToy 或微雪屏幕吗？

不需要。Mac 桌面 Touch Bar 可独立使用；USB 触摸屏是可选扩展。

## 开发与反馈

主要实现：Swift / AppKit / SwiftUI、Objective-C、C。窗口和菜单在 [`src/main.swift`](src/main.swift)，原生画面与输入在 [`src/DFRMirror.m`](src/DFRMirror.m)，USB 协议在 [`protocol/`](protocol/)。

- [开发与测试命令](docs/DEVELOPMENT.md)
- [交接记录](HANDOFF.md)（按记录日期阅读，不代表最新版本验收）
- [提交问题](https://github.com/kai-wu-cortex/touchbar/issues)：请附 macOS 版本、Mac 机型、布局、复现步骤；分享日志前移除个人内容。

## 我的其他作品

同一位开发者的三个工具，分别连接 Mac 桌面控件、移动通信与实体遥控器。

| 软件 | 解决什么问题 | 了解更多 |
| --- | --- | --- |
| <img src="docs/assets/airsim-icon.png" width="48" alt="AirSIM 图标" /><br />**AirSIM** | 连接 Android SIM 与 iPhone / Apple Watch，探索跨设备通话、短信与 VoWLAN | [GitHub 项目](https://github.com/kai-wu-cortex/AirSIM) |
| <img src="docs/assets/remotepilot-icon.png" width="60" alt="RemotePilot 图标" /><br />**RemotePilot** | 把 Siri Remote 变成 Mac 的遥控器，提供原生控制与受支持型号的语音能力 | [官方网站](https://remotepilot.site) · [下载](https://remotepilot.site/download/) |

作者：**小吴 / Kyle** · [GitHub](https://github.com/kai-wu-cortex) · [X @kylewuai](https://x.com/kylewuai) · [小红书「小吴折腾AI」](https://xhslink.com/m/4QniT7kORDD)

如果这些工具帮到了你，欢迎 Star、反馈使用体验，或把项目分享给需要的人。

## 许可与归属

本仓库目前未提供开源许可证。公开可见不等于授予修改、再分发或商业使用许可；需要相关授权请联系作者。Apple、Mac、Touch Bar 和 Siri Remote 等名称归各自权利人所有；本项目为独立开发项目。

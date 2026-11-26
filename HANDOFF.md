# Touch Bar Lab 交接

- **交接日期** 2026-11-26
- **应用版本** 1.1，构建号 70
- **代码仓库** [kai-wu-cortex/touchbar](https://github.com/kai-wu-cortex/touchbar) 的 `main` 分支

## 本次交付

- **侧边刘海**在菜单栏的「布局」中启用，默认为右侧，可在「刘海位置」切换左右。内容沿用竖向的原生 Touch Bar 按钮、滑条和表情画面。刘海背景可单独选择纯黑、液态玻璃或全透明。
- **刘海圆角**在「大小调节」中可设为 0–40 pt，默认 18 pt。轮廓按 G3 连续设计，使用 CoreGraphics 分段三次曲线绘制。实窗和 SwiftUI 线框预览使用同一呈现状态。
- **伸缩动画**使用有回弹的欠阻尼弹簧。快速反向时沿用当前速度，画布提前留出回弹空间。开启 macOS「减少动态效果」后直接应用目标尺寸。
- **底部圆弧把手**贴在刘海收口处，左右布局镜像。悬浮时出现设置齿轮，点击打开大小调节。按住圆弧上下拖动时锁定屏幕边缘，松开后保存相对屏幕的高度位置。
- **Waveshare USB 投送**增加 640 × 172 横屏协议和触控回传。Mac 端按原生按键边界排版，设备完成显示后确认帧序号，回传触摸按对应显示帧映射。FoloToy 的原有投送模式仍通过协商使用。

## 代码入口

| 要改的内容 | 入口 |
| --- | --- |
| 菜单、窗口放置、左右贴边和拖动持久化 | [src/main.swift](src/main.swift) 的 `LabDelegate` 和 `HoverStripView` |
| 刘海轮廓、贴边坐标和可用区域约束 | [src/SideNotchGeometry.swift](src/SideNotchGeometry.swift) |
| 底部圆弧、齿轮悬浮和拖动事件 | [src/SideNotchHandle.swift](src/SideNotchHandle.swift) |
| 圆角和尺寸设置、按键位置线框预览 | [src/VerticalSizePanel.swift](src/VerticalSizePanel.swift) |
| 弹簧、回弹画布和显示刷新调度 | [src/WindowMotion.swift](src/WindowMotion.swift) |
| 系统画面、竖向按钮、触摸命中与横屏帧 | [src/DFRMirror.m](src/DFRMirror.m) |
| USB 串口握手、区域更新、确认与触控回传 | [src/PassportUSBCast.swift](src/PassportUSBCast.swift) 和 [protocol](protocol/) |

应用偏好保存在 `local.phosphor.TouchBarLab`。刘海方向、纵向位置和背景分别用 `sideNotchEdge`、`sideNotchVerticalPosition` 和 `sideNotchBackground` 保存，圆角存于 `verticalSizePreferences.notchRadius`。纵向位置用屏幕可用区域的相对比例表示，实际摆放会按窗口高度限制在可用范围内。

## 构建和启动

需要带 macOS 26 或更新 SDK 的 Xcode，以及钥匙串里的 Apple Development 签名。本次验证环境为 macOS 27.0 和 Xcode 27.2。

```sh
./script/build_and_run.sh --build-only
open -n "Touch Bar Lab.app"
codesign --verify --strict "Touch Bar Lab.app"
```

更新前先退出旧进程，避免仍在运行旧版本或占用 USB 串口。复用既有签名身份以保留点击授权，构建脚本会检查 designated requirement。可按 [README 的签名说明](README.md#构建) 配置签名。若系统仍提示「启用点击」，在 macOS 授权界面确认后再测试原生按钮。生成的应用包和本地签名配置由 Git 忽略。

## 验证与交接

| 项目 | 结果 |
| --- | --- |
| 应用包 | 构建号 70 已构建、严格验签并在本机启动 |
| 自动测试 | USB 编解码、空白压缩、Dock 布局、窗口弹簧、刘海几何和竖向捕获六项通过 |
| 本机界面 | 70 版已核对底部圆弧位置，悬浮区与齿轮动作通过 AppKit 检查。69 版已实测拖动方向锁定和位置保存 |
| USB 真机 | 此次提交前未重跑构建号 70 的整条 USB 链路。较早版本曾在微雪 V2 上确认亮度点按和滑条拖动 |
| 性能 | 弹簧有可复现的几何测试。持续 60 fps 和 USB 持续 30 fps 仍需分别测量 |

回归时先左右贴边各检查一次圆弧方向和位置，再悬浮点齿轮、按住上下拖动，最后重启确认位置保留。另测展开与收起、快速反向、切换背景以及开启「减少动态效果」。基础测试命令见 [README 的测试章节](README.md#测试)。

投送验收时，在设备打开 **TOUCH BAR**，从 Mac 菜单栏选择 **USB 投送**，再测亮度、滑条和原生表情分类。USB 投送帧率和板上 Phosphor 场景帧率是两项独立指标。固件在单独的 FoloToy 项目中构建，其协议文件与本仓库的 `protocol/touchbar_cast.c` 和 `protocol/touchbar_cast.h` 在本次交接时逐字节一致。固件部署由 FoloToy 项目负责。

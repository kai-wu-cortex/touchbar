# Touch Bar Lab

在 Mac 屏幕上显示和操作系统 Touch Bar。菜单栏可切换横向、竖向、FoloToy 屏幕和 Dock 两侧布局。横向、竖向和 Dock 布局可在「背景」菜单选择液态玻璃、纯黑或全透明（去黑框）。横向和竖向各自保存背景设置。

横向、竖向及 Dock 两侧会自动收起长段空白，减少浮窗占用空间并维持按键的位置映射。正在按压或拖动时，布局暂时固定。FoloToy 屏幕布局保留原始画面的排列。

竖向布局会从上到下排放原生按钮，让图标和文字保持正向。较长的连续控件沿竖栏显示，保留完整行程。

「布局 → 侧边刘海」把竖向 Touch Bar 贴到屏幕边缘，上下以曲线收口。默认贴右侧，可在「刘海位置」切换到左侧。「大小调节」中的「刘海圆角」为 0–40 pt，0 pt 为直角，拖动时同步更新实窗和预览。背景可以单独选择纯黑、液态玻璃或全透明。

侧边刘海的曲线按 G3 连续设计，以亚像素误差的分段曲线绘制。圆角、窗口伸缩和设置预览共享同一个弹簧进度，稍微越过目标后回弹。连续调整时会保留当前运动速度。系统启用「减少动态效果」时直接应用新尺寸。

把鼠标移到刘海底部圆角的弧形把手，点出现的齿轮可打开大小调节。按住圆弧上下拖动时会保持贴边，松开后记住位置。

Dock 两侧会按可用宽度摆放整组按键。跨越中间或放不下的内容会完整显示在 Dock 上方。Dock 占用较多空间时，整条 Touch Bar 会合并到上方的单个浮窗。

「布局 → 左交互 · 右快捷」把原来的中段放到 Dock 左侧，快捷键优先放在右侧。左侧偏短时，系统按内容占宽将部分完整快捷键调到左侧。两窗同高，各自按内容收紧。内容超宽时可左右滚动，或按住 Option 拖动。打开系统表情选择器时，左侧镜像 macOS 的原生表情和分类，右侧显示原生关闭键。单窗时也按交互区、快捷区的顺序排列。

可在菜单栏关闭「Dock 中段上移与合并」，切回两窗布局。Dock 太宽时，两个窗口会一起上移。这个开关默认开启，设置会自动保存。

系统 Dock 放在屏幕左侧或右侧时，「Dock 两侧」模式会自动改用底部连续单窗，并避开侧边 Dock。

Dock 布局的移动、缩放及窗口淡入淡出随显示刷新推进，目标为 60 fps。系统启用「减少动态效果」时直接切换布局。

Touch Bar Lab 依赖 macOS 的 DFR 接口获取系统画面，接口可用性随系统版本和机型而异。系统液态玻璃需要 macOS 26 或更新版本。首次使用点击功能时，可按应用中的「启用点击」进入系统授权流程。

## 构建

使用带 macOS 26 或更新 SDK 的 Xcode，并在钥匙串中准备 Apple Development 签名。

```sh
./script/build_and_run.sh
```

只构建应用包可以运行 `./script/build_and_run.sh --build-only`。默认输出为项目根目录的 `Touch Bar Lab.app`，也可通过 `TOUCH_BAR_LAB_OUTPUT` 指定输出路径。

钥匙串有多个开发签名时，可通过 `TOUCH_BAR_LAB_SIGNING_IDENTITY` 或本地文件 `.signing-identity` 指定证书指纹。可通过 `TOUCH_BAR_LAB_SIGNING_REQUIREMENT` 或本地文件 `.signing-requirement` 固定已有应用的 designated requirement。更新同一应用包时，脚本也会核对现有包的签名要求，以便沿用系统输入授权。

## USB 投送

用数据线连接运行配套固件的 FoloToy AI Passport。打开设备菜单里的 **TOUCH BAR**，再从 Mac 菜单栏的 **USB 投送** 选择串口。新版固件支持以 30 fps 为目标的流水投送，只传送变化的 RGB565 区域。投送菜单显示最近两秒内由 Passport 确认刷完的画面更新帧率。画面静止时会停止重复刷写。较早的固件会继续使用已有的兼容模式。

运行 Phosphor Passport 配套固件的 Waveshare ESP32-S3-Touch-LCD-3.49
也使用同一个「USB 投送」菜单。Mac 会自动识别接收端的 640 × 172 横屏，
按系统按键边界排成适合横屏的行，保留原色、图标、文字和表情分类。
配套新版固件在板上支持点按和拖动，使用 Mac 已配置的 Touch Bar Lab 输入权限。

`protocol/` 包含 Mac 端构建所需的完整通信协议。Passport 固件在 FoloToy 项目中构建。修改协议时，两个项目中的协议源文件需要同步。

## 测试

```sh
mkdir -p .build
cc -std=c11 -Wall -Wextra -Werror -Iprotocol \
  tests/test_touchbar_cast.c protocol/touchbar_cast.c -o .build/test_touchbar_cast
.build/test_touchbar_cast
cc -std=c11 -Wall -Wextra -Werror -Isrc \
  tests/test_compact_strip.c src/CompactStrip.c -o .build/test_compact_strip
.build/test_compact_strip
xcrun swiftc src/DockLayout.swift tests/test_dock_layout.swift -o .build/test_dock_layout
.build/test_dock_layout
xcrun swiftc src/WindowMotion.swift tests/test_window_motion.swift -o .build/test_window_motion
.build/test_window_motion
xcrun swiftc src/SideNotchGeometry.swift tests/test_side_notch.swift -o .build/test_side_notch
.build/test_side_notch
```

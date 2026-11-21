# Touch Bar Lab

在 Mac 屏幕上显示和操作系统 Touch Bar。菜单栏可切换横向、竖向、FoloToy 屏幕和 Dock 两侧布局。Dock 两侧可选液态玻璃、纯黑或全透明背景。

Touch Bar Lab 依赖 macOS 的 DFR 接口获取系统画面，接口可用性随系统版本和机型而异。系统液态玻璃需要 macOS 26 或更新版本。首次使用点击功能时，可按应用中的「启用点击」进入系统授权流程。

## 构建

使用带 macOS 26 或更新 SDK 的 Xcode，并在钥匙串中准备 Apple Development 签名。

```sh
./script/build_and_run.sh
```

只构建应用包可以运行 `./script/build_and_run.sh --build-only`。默认输出为项目根目录的 `Touch Bar Lab.app`，也可通过 `TOUCH_BAR_LAB_OUTPUT` 指定输出路径。

钥匙串有多个开发签名时，可通过 `TOUCH_BAR_LAB_SIGNING_IDENTITY` 或本地文件 `.signing-identity` 指定证书指纹。可通过 `TOUCH_BAR_LAB_SIGNING_REQUIREMENT` 或本地文件 `.signing-requirement` 固定已有应用的 designated requirement。更新同一应用包时，脚本也会核对现有包的签名要求，以便沿用系统输入授权。

## USB 投送

用数据线连接运行配套固件的 FoloToy AI Passport。打开设备菜单里的 **TOUCH BAR**，再从 Mac 菜单栏的 **投送到 FoloToy** 选择串口。高速模式使用无损 RGB565 压缩，并只更新变化的屏幕区域。

`protocol/` 包含 Mac 端构建所需的完整通信协议。Passport 固件在 FoloToy 项目中构建。修改协议时，两个项目中的协议源文件需要同步。

## 协议测试

```sh
mkdir -p .build
cc -std=c11 -Wall -Wextra -Werror -Iprotocol \
  tests/test_touchbar_cast.c protocol/touchbar_cast.c -o .build/test_touchbar_cast
.build/test_touchbar_cast
```

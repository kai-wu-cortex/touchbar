<p align="center"><img src="docs/assets/touchbar-icon.png" width="112" alt="Touch Bar Lab app icon" /></p>

# Touch Bar Lab — Native macOS Touch Bar on Your Desktop

**Bring the system Touch Bar to Macs without a physical Touch Bar.**

[简体中文](README.md) · [Get started](#get-started) · [Layouts](#layouts-and-features) · [FAQ](#faq) · [More apps](#more-apps-by-the-same-developer) · [Issues](https://github.com/kai-wu-cortex/touchbar/issues)

**Touch Bar Lab is a macOS desktop Touch Bar utility** that displays the system-generated Touch Bar in interactive floating windows. It supports horizontal, vertical, Dock-side and edge-notch layouts, plus optional USB casting to compatible touch displays. It is intended for Macs without a physical Touch Bar whose operating system still exposes the required DFR services.

Buttons, sliders, app context and emoji content come from macOS. Touch Bar Lab handles presentation, layout and input mapping rather than implementing a replacement shortcut panel. It does not emulate Touch ID. **Availability depends on private macOS DFR interfaces and is not guaranteed on every Mac or system release.**

<details>
<summary>Video-note cover: Dock with Touch Bar controls on both sides</summary>
<p align="center"><img src="docs/assets/touchbar-video-cover.png" width="480" alt="Touch Bar Lab concept cover showing native-style controls alongside the macOS Dock" /></p>
AI-generated feature illustration, not a screenshot. Actual controls depend on macOS and the active app.
</details>

## Layouts and features

| Layout | Purpose |
| --- | --- |
| Horizontal floating | A familiar strip that can be positioned on the desktop |
| Vertical floating | Stacked controls with upright icons and text |
| Dock sides | Adjusts to available space while keeping both windows the same height |
| Interaction left / shortcuts right | Prioritizes app content on the left and shortcuts on the right; redistributes complete controls based on occupied width |
| Edge notch | Left or right screen-edge placement, configurable corners and vertical position, spring motion |
| FoloToy screen | Layout and USB casting entry for a compatible external display |

- **System content:** brightness, volume, media controls, sliders and other content supplied by macOS or the active app.
- **Compact spacing:** removes long empty regions while holding layout stable during pointer interaction.
- **Dock-aware overflow:** can move complete middle content above the Dock or merge into one window. A side-mounted Dock uses a continuous bottom strip. Overflow merging can be disabled.
- **Appearance controls:** black, transparent or system Liquid Glass backgrounds; button material, width, spacing and icon-size adjustments.
- **Notch motion:** G3-continuous contour design, spring rebound and a bottom curved drag handle. Reduce Motion applies layout changes immediately.
- **USB touch feedback:** compatible firmware forwards taps and drags to the Mac controls.

### Native settings and auto-hide

Open Settings from the menu bar or with `⌘,` to manage layout, sizing, material, notch interaction and USB casting in a native SwiftUI dashboard. The window follows the system appearance. About includes author contacts, other apps and voluntary support.

The edge notch collapses after 10 seconds without content changes or interaction. Hover near its screen edge for 0.5 seconds to reveal it. Capsule-to-notch morphing supports rebound and smooth reversal while respecting Reduce Motion.

## Requirements and limitations

| Item | Requirement |
| --- | --- |
| Platform | macOS; deployment target 13.0, with functioning DFR system services still required |
| Build tools | Xcode with the macOS 26 SDK or newer, not Command Line Tools alone |
| Liquid Glass | macOS 26 or later; older systems use available fallback appearance |
| Signing | An Apple Development identity in Keychain |
| Input access | Follow the app's enable-clicks flow; the system permission name varies by OS release |
| Physical Touch Bar | Not required; USB hardware is optional |
| Performance | 60 fps desktop animation target and 30 fps compatible USB streaming target; neither is a universal measured guarantee |

Private APIs can change after a macOS update. This independent project does not claim Apple endorsement or Mac App Store approval. If the system service or an extension fails, mirrored content can be empty, including the native emoji panel. A deployment target is not a tested-device compatibility list.

## Get started

**[Download the Apple Silicon preview DMG](https://github.com/kai-wu-cortex/touchbar/releases/tag/v1.1.0-beta.2)** · [SHA-256 checksums](https://github.com/kai-wu-cortex/touchbar/releases/download/v1.1.0-beta.2/SHA256SUMS.txt)

Drag the app to Applications. This preview is **Apple Development signed and NOT notarized**. macOS may block first launch. Verify the source and checksum, then use the app-specific Open Anyway flow offered in Privacy & Security; do not disable system-wide protection. See [Apple's guidance](https://support.apple.com/102445). This package is arm64 only; Intel Macs are not validated.

**In-app updates (build 83 onward):** Open About → Software Update or Check for Updates… in the menu. Daily checks are opt-in, with a separate preview-release option. Signed updates install and relaunch after confirmation. Build 82 requires one manual upgrade to this version first. See the [OTA guide](docs/UPDATES.md).

Alternatively, build from source:

```sh
git clone https://github.com/kai-wu-cortex/touchbar.git
cd touchbar
./script/build_and_run.sh
```

First configure development signing in Xcode and make sure an Apple Development certificate is available in Keychain.

1. Choose a layout from the menu-bar app.
2. Complete the enable-clicks input permission flow.
3. Return to the app you want to control and try a brightness, volume or app-provided control.
4. Adjust size, spacing, icon scale and background from the menu and size panel.

To build without launching:

```sh
./script/build_and_run.sh --build-only
open "Touch Bar Lab.app"
```

The bundle defaults to `Touch Bar Lab.app` in the repository root. Override it with `TOUCH_BAR_LAB_OUTPUT`. Use `TOUCH_BAR_LAB_SIGNING_IDENTITY` or a local `.signing-identity` file to select a certificate. The script checks the existing bundle's designated requirement; reuse the same signing identity to reduce repeated authorization.

Do not commit certificate private keys, signing configuration, tokens or pairing data. Local signing files and build products are ignored by Git.

## USB touch display casting

| Receiver | Negotiated canvas | Requirement |
| --- | --- | --- |
| FoloToy AI Passport | 240 × 320 | Compatible Touch Bar receiver firmware |
| Waveshare ESP32-S3-Touch-LCD-3.49 | 640 × 172 landscape | Board-revision-specific Phosphor Passport firmware with touch feedback |

Connect a data-capable USB cable, enter **TOUCH BAR** on the device, then select its serial port from **USB casting** on the Mac. The sender adapts to the negotiated display and preserves original colors, labels, icons and system-provided emoji categories.

Newer firmware receives changed RGB565 regions and acknowledges completed display updates. The menu reports acknowledged updates over the last two seconds. A static screen produces fewer updates; this is not necessarily a low animation frame rate. Older receivers use the compatibility path.

This repository contains the [protocol](protocol/touchbar_cast.h) and Mac sender, **not the device firmware**. Firmware must be built and flashed separately. Waveshare V1 and V2 have different wiring and require matching firmware.

## FAQ

### Can a MacBook Air use Touch Bar Lab?

The app targets Macs without a physical Touch Bar, including this use case. It still requires functional DFR services on the installed macOS version. Support is not guaranteed for every model or OS release.

### Is this the native Touch Bar or a shortcut launcher?

It mirrors macOS-generated Touch Bar content and maps pointer actions back to the system. Content depends on the active app. It is not a BetterTouchTool feature clone and does not emulate Touch ID.

### Why are controls visible but not clickable?

Check the requested input permission and whether the running bundle uses the same signing identity as the authorized version. Changing signing identity can require new authorization; rebuilding alone does not fix permissions.

### Why does the emoji panel show only a close button?

The system extension supplies emoji content. Extension state or rendering timeouts can leave the native image empty. Report whether both the native content and mirror are missing, along with the active app and OS version. A custom fallback emoji bar does not replace the system categories.

### Are 60 fps and 30 fps guaranteed?

No. They are desktop animation and compatible USB streaming targets respectively. Actual results depend on load, changing content, hardware and firmware. Static-screen update counts are not animation measurements.

### Do I need a FoloToy or Waveshare device?

No. The desktop utility works independently; external USB displays are optional.

## Development and feedback

The implementation uses Swift, AppKit, SwiftUI, Objective-C and C. Start with [`src/main.swift`](src/main.swift) for windows and menus, [`src/DFRMirror.m`](src/DFRMirror.m) for system capture/input, and [`protocol/`](protocol/) for streaming.

- [Build and test commands](docs/DEVELOPMENT.md)
- [Dated handoff notes](HANDOFF.md) — historical evidence, not a current validation claim
- [Report a bug](https://github.com/kai-wu-cortex/touchbar/issues) with the macOS version, Mac model, layout and reproduction steps. Remove personal information from logs.

## More apps by the same developer

| App | What it does | Links |
| --- | --- | --- |
| <img src="docs/assets/airsim-icon.png" width="48" alt="AirSIM icon" /><br />**AirSIM** | Connects Android SIM capabilities with iPhone / Apple Watch for cross-device calls, SMS and VoWLAN workflows | [GitHub](https://github.com/kai-wu-cortex/AirSIM) |
| <img src="docs/assets/remotepilot-icon.png" width="60" alt="RemotePilot icon" /><br />**RemotePilot** | Turns Siri Remote into a Mac controller, with native controls and voice support on supported remote models | [Website](https://remotepilot.site) · [Download](https://remotepilot.site/download/) |

Created by **小吴 / Kyle** · [GitHub](https://github.com/kai-wu-cortex) · [X @kylewuai](https://x.com/kylewuai) · [Xiaohongshu](https://xhslink.com/m/4QniT7kORDD)

If these tools are useful, consider starring a project, sharing feedback or recommending it to someone who needs it.

## License and attribution

No open-source license is currently provided. Public visibility does not grant modification, redistribution or commercial-use permission; contact the author for authorization. Apple, Mac, Touch Bar and Siri Remote belong to their respective rights holders. This is an independent project.

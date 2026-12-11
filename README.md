<p align="center"><img src="docs/icon.png" width="128" alt="Crisp 图标"></p>

<h1 align="center">Crisp</h1>

<p align="center">给 Mac 外接的 2560×1440 这类显示器打开清晰的 HiDPI 缩放：字变大，画面也不发虚。免费、开源、只有一个菜单栏小图标。</p>

<p align="center"><a href="#english">English</a></p>

---

macOS 只给 Retina 屏和 4K 屏提供“更大字体、依然清晰”的缩放模式。2560×1440 的显示器调低分辨率时画面会发虚。Crisp 可以解决这个问题。

## 下载安装

1. 到 [Releases](../../releases/latest) 下载 `Crisp.zip`，解压后把 `Crisp.app` 拖进“应用程序”文件夹。
2. 第一次打开时，系统会提示“无法验证开发者”，因为这个 App 没有花钱做苹果的开发者认证。两种解决办法：
   - 打开“系统设置 → 隐私与安全性”，往下翻，找到 Crisp 那一行，点“仍要打开”；
   - 或者在“终端”里运行：`xattr -dr com.apple.quarantine /Applications/Crisp.app`
3. 打开后，菜单栏会出现一个小电视加闪光的图标。

支持 macOS 14 及以上，Apple 芯片和 Intel 芯片的 Mac 都能用。

## 使用

点菜单栏图标，可以：

- 选择缩放分辨率：2560 × 1440、2304 × 1296、2048 × 1152（默认）、1920 × 1080、1600 × 900。分辨率越低，文字越大，画面都保持清晰；
- 停用 HiDPI：显示器恢复原样，程序不退出；
- 输入源：直接切换显示器的输入口（DisplayPort / HDMI 等），不用再按显示器背后的按钮。按快捷键 **⌃⌥⌘I**（Control + Option + Command + I）可以在“这台 Mac”和另一个输入口之间来回切换，另一个输入口在菜单里选。能不能从 Mac 切回来要看显示器：有的显示器切走后仍然接收 Mac 的命令，有的不接收，这时要从另一台设备或显示器按钮切回；
- 显示器锐利度：直接调整显示器自身的锐利度设置（通过 DDC/CI 控制通道，只支持 Apple 芯片的 Mac 和支持 DDC 的显示器，不支持时这一项不显示）；
- 字体平滑：系统默认会把文字笔画描粗一点。关掉后文字更细、边缘更锐利，适合缩放过的外接屏。这是系统设置，改完需要重新打开各个 App 才生效；
- 登录时启动：打开或关闭开机自动启动；
- 退出 Crisp：显示器恢复原样。

拔掉显示器、电脑睡眠再唤醒后，程序会自己重新接上。

### 怎么选最清晰

画面缩小时，缩小的比例越简单，就越清楚。以 2560 × 1440 的显示器为例：

| 缩放分辨率 | 实际渲染 | 缩小比例 | 清晰度 | 文字大小 |
|---|---|---|---|---|
| 2560 × 1440 | 5120 × 2880 | 正好 1/2 | 最清晰 | 和原来一样，但笔画更平滑 |
| 2304 × 1296 | 4608 × 2592 | 5/9 | 清晰 | 略大 |
| 2048 × 1152 | 4096 × 2304 | 5/8 | 清晰 | 大一圈 |
| 1920 × 1080 | 3840 × 2160 | 2/3 | 清晰 | 更大 |
| 1600 × 900 | 3200 × 1800 | 4/5 | 清晰 | 最大 |

再配合关掉“字体平滑”，并在菜单的“显示器锐利度”里把锐利度调到合适的位置（一般中间档最好，太高会在文字边缘出现白边），通常就是这台显示器能达到的最清晰效果。

## 和 Windows 电脑共用一台显示器

如果显示器另一个输入口接的是 Windows 电脑，可以在 Windows 上也装一个“切回 Mac”快捷键：

1. 在 Windows 上下载 [Releases](../../releases/latest) 里的 `Crisp-Windows.zip`，解压。
2. 双击里面的 `install.bat`。
3. 桌面会多出一个“切回 Mac”图标。双击它，或者按 **Ctrl + Alt + I**，显示器就会切回 Mac（DisplayPort 1）。快捷方式要留在桌面上，快捷键才有效。

这样两边都是一个快捷键：Mac 上按 ⌃⌥⌘I 切到 Windows，Windows 上按 Ctrl + Alt + I 切回 Mac。如果切换没反应，到显示器自己的菜单里确认 DDC/CI 已打开。Mac 接的不是 DisplayPort 1 时，可以把快捷方式参数里的 `-File ...` 后面加上 `-Source 编号`（15 = DisplayPort 1，16 = DisplayPort 2，17 = HDMI 1，18 = HDMI 2）。

## 原理

1. 先造一块看不见的高清虚拟屏。用的是系统里苹果没有公开的接口 `CGVirtualDisplay`，画面按 2 倍像素渲染，例如缩放分辨率为 2048 × 1152 时，实际渲染 4096 × 2304。
2. 再让外接显示器镜像显示这块虚拟屏。系统把 2 倍像素的画面缩小到显示器上，所以字既大又清晰，和 Retina 屏是一个道理。
3. 刷新率跟着显示器原来的设置走，测试时 180Hz 没有降低。
4. 程序一退出，虚拟屏就消失，显示器恢复原样。

## 自己编译

需要先装 Xcode 命令行工具（`xcode-select --install`）。

```bash
./build.sh
cp -R build/Crisp.app /Applications/
```

| 文件 | 作用 |
|---|---|
| `main.swift` | 主程序：创建虚拟屏、设置镜像、菜单栏菜单、应对插拔和唤醒 |
| `DDC.swift` | 通过 DDC/CI 读写显示器自身的设置（锐利度、输入源） |
| `Bridge.h` | 声明苹果没有公开的虚拟显示器接口 |
| `Info.plist` | App 信息（只在菜单栏显示，不出现在程序坞里） |
| `build.sh` | 编译出同时支持 Apple 芯片和 Intel 的版本，打包成 `build/Crisp.app` |
| `windows/` | Windows 端“切回 Mac”脚本（`switch-to-mac.ps1`）和一键安装（`install.bat`） |
| `icon/` | 图标的绘制程序 `make_icon.swift` 和生成的 `Crisp.icns` |

## 注意

- 用的是苹果没有公开的接口，以后 macOS 升级可能会失效。失效时退出程序，显示器就会恢复原样。
- 在系统设置的“显示器”里，会多出一个叫“Crisp 显示器名”的显示器，这是那块虚拟屏，属于正常现象。
- 目前一次只处理一台外接显示器（找到的第一台）。
- 实际测试过的只有：Apple M4，macOS 26.6.2，显示器 2560×1440 @ 180Hz。Intel 芯片和更早的 macOS 版本能编译通过，但没有实机测试过。

## 许可证

[MIT](LICENSE)：任何人都可以免费使用、修改、再发布，只需保留原作者的版权声明。

---

## English

**Crisp** turns on sharp HiDPI scaling for non-Retina external displays (e.g. 2560×1440) on macOS. You get larger text without blur.

**How it works:** Crisp creates an invisible HiDPI virtual display (via the private `CGVirtualDisplay` API) that renders at 2× pixels. It then mirrors your external display to it, so macOS downsamples the 2× image just like on a Retina screen. Refresh rate is preserved: 180 Hz in testing. When you quit Crisp, the virtual display goes away and your monitor returns to normal.

**Install:** download `Crisp.zip` from Releases and move `Crisp.app` to Applications. The app is ad-hoc signed, not notarized. On first launch, allow it under System Settings → Privacy & Security, or run `xattr -dr com.apple.quarantine /Applications/Crisp.app`. Requires macOS 14+. It is a universal binary for Apple silicon and Intel.

**Use:** click the menu bar icon to choose a scaled resolution (2560 × 1440 down to 1600 × 900), disable HiDPI, switch the monitor's input source (global hotkey ⌃⌥⌘I toggles between this Mac and another input), adjust the monitor's own sharpness over DDC/CI (Apple silicon only), toggle font smoothing (turning it off gives thinner, sharper text on scaled displays), toggle launch at login, or quit.

**Sharing the monitor with a Windows PC:** download `Crisp-Windows.zip` on the PC and run `install.bat`. You get a desktop shortcut, also bound to Ctrl+Alt+I, that switches the monitor back to the Mac input (DisplayPort 1 by default) using the built-in Windows DDC/CI API (dxva2).

**Build:** `./build.sh` (needs Xcode Command Line Tools).

**Caveats:** Crisp relies on a private API and may break in future macOS releases. It handles one external display at a time. It has only been tested on an M4 Mac running macOS 26.6.2.

**License:** [MIT](LICENSE)

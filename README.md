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
- 刷新率：列出显示器在原生分辨率下支持的刷新率（例如 180 / 165 / 144 / 120 / 60 Hz），选好后下次启动也保持；
- 显示器锐利度：直接调整显示器自身的锐利度设置（通过 DDC/CI 控制通道，只支持 Apple 芯片的 Mac 和支持 DDC 的显示器，不支持时这一项不显示）；
- 字体平滑：系统默认会把文字笔画描粗一点。关掉后文字更细、边缘更锐利，适合缩放过的外接屏。这是系统设置，改完需要重新打开各个 App 才生效；
- 登录时启动：打开或关闭开机自动启动；
- 退出 Crisp：显示器恢复原样。

拔掉显示器、电脑睡眠再唤醒后，程序会自己重新接上。唤醒时显示器的信号常会在几秒内断开又接上几次，Crisp 会等它稳定下来再检查，只在镜像确实断了的时候才重新设置；显示器连续 10 秒不在线，才当作真的拔掉了。

Crisp 做过的每一步（创建或释放虚拟屏、设置镜像、睡眠和唤醒）都记在 `~/Library/Logs/Crisp.log` 里，出问题时可以对照时间查看。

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

## 一台显示器接了几台电脑？

切换显示器画面来源的功能已经拆分成单独的 App：[Hop](https://github.com/Broccoli025/Hop)。在 Mac 菜单栏里点名字或按快捷键就能切换，也有 Windows 配套程序。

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
| `main.swift` | 主程序：创建虚拟屏、设置镜像、菜单栏菜单、应对插拔和唤醒、写运行记录 |
| `DDC.swift` | 通过 DDC/CI 读写显示器自身的设置（锐利度） |
| `Bridge.h` | 声明苹果没有公开的虚拟显示器接口 |
| `Info.plist` | App 信息（只在菜单栏显示，不出现在程序坞里） |
| `build.sh` | 编译出同时支持 Apple 芯片和 Intel 的版本，打包成 `build/Crisp.app` |
| `icon/` | 图标的绘制程序 `make_icon.swift` 和生成的 `Crisp.icns` |

## 注意

- 用的是苹果没有公开的接口，以后 macOS 升级可能会失效。失效时退出程序，显示器就会恢复原样。
- 在系统设置的“显示器”里，会多出一个叫“Crisp 显示器名”的显示器，这是那块虚拟屏，属于正常现象。
- 目前一次只处理一台外接显示器（找到的第一台）。
- **画面偶尔发紫、出现雪花或乱码**：显示器每重新同步一次信号，画面就可能闪一下紫色。2.2 及更早的版本在每次唤醒时会把虚拟屏拆掉重建、连续改好几次显示器设置，所以闪得多，还可能让程序坞消失、截图工具失灵；2.3 起已改掉。如果平时使用中仍然会闪，那是线材带宽不够。刷新率越高，每秒要传的数据越多，2560×1440 @ 180Hz 需要约 709 MHz 的像素时钟，已经超过 HDMI 2.0 的上限（600 MHz），用 USB-C 转 HDMI 线时很容易出错。在菜单“刷新率”里调到 144 Hz（约 582 MHz）或 120 Hz 一般就好了；换成 USB-C 转 DisplayPort 线也能解决。
- 实际测试过的只有：Apple M4，macOS 26.6.2，显示器 2560×1440 @ 180Hz。Intel 芯片和更早的 macOS 版本能编译通过，但没有实机测试过。

## 许可证

[MIT](LICENSE)：任何人都可以免费使用、修改、再发布，只需保留原作者的版权声明。

---

## English

**Crisp** turns on sharp HiDPI scaling for non-Retina external displays (e.g. 2560×1440) on macOS. You get larger text without blur.

**How it works:** Crisp creates an invisible HiDPI virtual display (via the private `CGVirtualDisplay` API) that renders at 2× pixels. It then mirrors your external display to it, so macOS downsamples the 2× image just like on a Retina screen. Refresh rate is preserved: 180 Hz in testing. When you quit Crisp, the virtual display goes away and your monitor returns to normal.

**Install:** download `Crisp.zip` from Releases and move `Crisp.app` to Applications. The app is ad-hoc signed, not notarized. On first launch, allow it under System Settings → Privacy & Security, or run `xattr -dr com.apple.quarantine /Applications/Crisp.app`. Requires macOS 14+. It is a universal binary for Apple silicon and Intel.

**Use:** click the menu bar icon to choose a scaled resolution (2560 × 1440 down to 1600 × 900), disable HiDPI, pick the refresh rate, adjust the monitor's own sharpness over DDC/CI (Apple silicon only), toggle font smoothing (turning it off gives thinner, sharper text on scaled displays), toggle launch at login, or quit.

**Switching between computers:** input switching now lives in a separate app, [Hop](https://github.com/Broccoli025/Hop).

**Language:** the menus follow the system language (Chinese or English).

**Build:** `./build.sh` (needs Xcode Command Line Tools).

**Purple flashes or noise on screen?** Every time the monitor re-syncs its signal it may flash purple. Versions up to 2.2 destroyed and re-created the virtual display on every wake, which caused several re-syncs in a row and could leave the Dock or screenshot tools confused; 2.3 waits for the display to settle and only re-mirrors when needed (actions are logged to `~/Library/Logs/Crisp.log`). If it still flashes during normal use, it is the cable. 2560×1440 @ 180 Hz needs a ~709 MHz pixel clock, above HDMI 2.0's 600 MHz limit, so USB-C-to-HDMI cables can drop bits. Choose 144 Hz (~582 MHz) or 120 Hz under Refresh Rate, or use a USB-C-to-DisplayPort cable.

**Caveats:** Crisp relies on a private API and may break in future macOS releases. It handles one external display at a time. It has only been tested on an M4 Mac running macOS 26.6.2.

**License:** [MIT](LICENSE)

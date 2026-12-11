// Crisp：给没有 HiDPI 的外接显示器（如 2560×1440）开启清晰的缩放模式。
// 做法：造一块看不见的高清虚拟屏（画面按 2 倍像素渲染），再让外接显示器镜像显示它，
// 系统会把 2 倍像素的画面缩小到显示器上，字就既大又清晰（和 Retina 屏的原理一样）。
// 退出本程序时虚拟屏自动消失，显示器恢复原样。

import AppKit
import ServiceManagement

// 界面语言：系统首选语言是中文时用中文，否则用英文
let isChinese = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
func L(_ zh: String, _ en: String) -> String { isChinese ? zh : en }

// 可选的缩放分辨率（单位：点；实际渲染是它的 2 倍）
let choices: [(w: Int, h: Int)] = [(2560, 1440), (2304, 1296), (2048, 1152), (1920, 1080), (1600, 900)]
let virtualVendor: UInt32 = 0xEEEE

final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var virtualDisplay: CGVirtualDisplay?
    var physicalID: CGDirectDisplayID = 0
    var physicalName = ""
    var enabled = true
    var pendingCheck: DispatchWorkItem?
    var lastError = ""
    // 显示器锐利度（通过 DDC 读取；nil 表示不支持或还没读到）
    var sharpness: Int?
    let ddcQueue = DispatchQueue(label: "crisp.ddc")
    var chosenWidth: Int {
        get { let v = UserDefaults.standard.integer(forKey: "chosenWidth"); return v == 0 ? 2048 : v }
        set { UserDefaults.standard.set(newValue, forKey: "chosenWidth") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(systemSymbolName: "sparkles.tv", accessibilityDescription: "Crisp")
            ?? NSImage(systemSymbolName: "display", accessibilityDescription: "Crisp") {
            img.isTemplate = true
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "Crisp"
        }
        statusItem.button?.toolTip = L("Crisp：外接显示器高清模式", "Crisp: HiDPI for external displays")
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensChanged),
            name: NSWorkspace.didWakeNotification, object: nil)
        setup()
        refreshSharpness()
    }

    func applicationWillTerminate(_ notification: Notification) { teardown() }

    // MARK: 找外接显示器

    func externalDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return ids.filter { CGDisplayIsBuiltin($0) == 0 && CGDisplayVendorNumber($0) != virtualVendor }
    }

    func screenName(_ id: CGDirectDisplayID) -> String {
        for s in NSScreen.screens {
            if let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               n.uint32Value == id { return s.localizedName }
        }
        return L("外接显示器", "External Display")
    }

    // MARK: 开启 / 关闭

    func setup() {
        defer { rebuildMenu() }
        guard enabled, virtualDisplay == nil else { return }
        guard let pid = externalDisplays().first else { lastError = L("未检测到外接显示器", "No external display found"); return }
        physicalID = pid
        physicalName = screenName(pid)

        var hz = CGDisplayCopyDisplayMode(pid)?.refreshRate ?? 60
        if hz <= 0 { hz = 60 }
        var mm = CGDisplayScreenSize(pid)
        if mm.width < 10 { mm = CGSize(width: 597, height: 336) }

        let desc = CGVirtualDisplayDescriptor()
        desc.setDispatchQueue(DispatchQueue.main)
        desc.name = "Crisp \(physicalName)"
        desc.maxPixelsWide = UInt32(choices[0].w * 2)
        desc.maxPixelsHigh = UInt32(choices[0].h * 2)
        desc.sizeInMillimeters = mm
        desc.vendorID = virtualVendor
        desc.productID = 0x1440
        desc.serialNum = pid
        desc.terminationHandler = { _, _ in }

        guard let vd = CGVirtualDisplay(descriptor: desc) else { lastError = L("创建虚拟屏失败", "Could not create virtual display"); return }
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 1
        settings.modes = choices.map { CGVirtualDisplayMode(width: UInt($0.w), height: UInt($0.h), refreshRate: hz) }
        guard vd.apply(settings) else { lastError = L("虚拟屏设置失败", "Could not configure virtual display"); return }
        virtualDisplay = vd
        lastError = ""

        // 虚拟屏出现需要一点时间，稍等再设分辨率和镜像
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, self.virtualDisplay != nil else { return }
            self.applyMode(width: self.chosenWidth)
            self.mirror()
            self.rebuildMenu()
        }
    }

    func mirror() {
        guard let vd = virtualDisplay else { return }
        let b = CGDisplayBounds(physicalID)
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return }
        CGConfigureDisplayMirrorOfDisplay(cfg, physicalID, vd.displayID)
        CGConfigureDisplayOrigin(cfg, vd.displayID, Int32(b.origin.x), Int32(b.origin.y))
        let r = CGCompleteDisplayConfiguration(cfg, .forSession)
        if r != .success { lastError = L("镜像失败（错误 \(r.rawValue)）", "Mirroring failed (error \(r.rawValue))") }
    }

    func hiDPIModes() -> [CGDisplayMode] {
        guard let vd = virtualDisplay else { return [] }
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let all = (CGDisplayCopyAllDisplayModes(vd.displayID, opts) as? [CGDisplayMode]) ?? []
        return all.filter { $0.pixelWidth == $0.width * 2 }
    }

    func applyMode(width: Int) {
        guard let vd = virtualDisplay else { return }
        guard let m = hiDPIModes().filter({ $0.width == width }).max(by: { $0.refreshRate < $1.refreshRate }) else {
            lastError = L("没有 \(width) 这一档", "\(width) is not available"); return
        }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return }
        CGConfigureDisplayWithDisplayMode(cfg, vd.displayID, m, nil)
        CGCompleteDisplayConfiguration(cfg, .forSession)
    }

    func teardown() {
        guard virtualDisplay != nil else { return }
        if physicalID != 0 {
            var cfg: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&cfg) == .success {
                CGConfigureDisplayMirrorOfDisplay(cfg, physicalID, kCGNullDirectDisplay)
                CGCompleteDisplayConfiguration(cfg, .forSession)
            }
        }
        virtualDisplay = nil   // 释放后虚拟屏自动消失
    }

    // 显示器插拔、睡眠唤醒后检查一遍
    @objc func screensChanged() {
        pendingCheck?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.check() }
        pendingCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
    }

    func check() {
        let ext = externalDisplays()
        if let vd = virtualDisplay {
            if !ext.contains(physicalID) {
                teardown()                       // 显示器拔掉了
            } else if CGDisplayMirrorsDisplay(physicalID) != vd.displayID {
                mirror()                         // 镜像被打断，重新接上
            }
            refreshSharpness()                   // 顺便刷新锐利度
        } else if enabled && !ext.isEmpty {
            setup()                              // 显示器插回来了
            refreshSharpness()
        }
        rebuildMenu()
    }

    // MARK: 菜单

    func rebuildMenu() {
        let menu = NSMenu()
        let head: String
        if virtualDisplay != nil { head = L("HiDPI 已启用 · \(physicalName)", "HiDPI On · \(physicalName)") }
        else if !enabled { head = L("HiDPI 已停用", "HiDPI Off") }
        else { head = lastError.isEmpty ? L("HiDPI 未启用", "HiDPI Not Active") : lastError }
        menu.addItem(NSMenuItem(title: head, action: nil, keyEquivalent: ""))

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: L("缩放分辨率", "Scaled Resolution")))

        let currentW = virtualDisplay.flatMap { CGDisplayCopyDisplayMode($0.displayID)?.width } ?? chosenWidth
        let available = Set(hiDPIModes().map { $0.width })
        for c in choices {
            var title = "\(c.w) × \(c.h)"
            if c.w == 2048 { title += L("（默认）", " (Default)") }
            let it = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
            it.target = self
            it.tag = c.w
            it.state = (virtualDisplay != nil && c.w == currentW) ? .on : .off
            if virtualDisplay != nil && !available.isEmpty && !available.contains(c.w) { it.action = nil }
            menu.addItem(it)
        }
        menu.addItem(.separator())

        let toggle = NSMenuItem(title: virtualDisplay != nil ? L("停用 HiDPI", "Turn HiDPI Off") : L("启用 HiDPI", "Turn HiDPI On"),
                                action: #selector(toggleEnabled), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        if let v = sharpness {
            let item = NSMenuItem(title: L("显示器锐利度：\(v)", "Monitor Sharpness: \(v)"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let up = NSMenuItem(title: L("提高锐利度", "Increase Sharpness"), action: #selector(sharpnessUp), keyEquivalent: "")
            up.target = self
            let down = NSMenuItem(title: L("降低锐利度", "Decrease Sharpness"), action: #selector(sharpnessDown), keyEquivalent: "")
            down.target = self
            down.isEnabled = v > 0
            if v == 0 { down.action = nil }
            sub.addItem(up); sub.addItem(down)
            sub.addItem(.separator())
            sub.addItem(NSMenuItem(title: L("直接调整显示器自身的设置；过高会在文字边缘出现白边", "Adjusts the monitor itself; too high adds halos around text"), action: nil, keyEquivalent: ""))
            item.submenu = sub
            menu.addItem(item)
        }

        let smooth = NSMenuItem(title: L("字体平滑", "Font Smoothing"), action: #selector(toggleSmoothing), keyEquivalent: "")
        smooth.target = self
        smooth.state = fontSmoothingOn ? .on : .off
        smooth.toolTip = L("关闭后文字笔画更细、边缘更锐利；更改后需重新打开各个 App 才生效", "Off gives thinner, sharper text; reopen apps to apply")
        menu.addItem(smooth)

        let login = NSMenuItem(title: L("登录时启动", "Launch at Login"), action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: L("退出 Crisp", "Quit Crisp"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    @objc func pick(_ sender: NSMenuItem) {
        chosenWidth = sender.tag
        if virtualDisplay == nil { enabled = true; setup() } else { applyMode(width: sender.tag); rebuildMenu() }
    }

    @objc func toggleEnabled() {
        if virtualDisplay != nil { enabled = false; teardown() } else { enabled = true; setup() }
        rebuildMenu()
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { lastError = L("开机启动设置失败", "Could not change login item") }
        rebuildMenu()
    }

    // MARK: 显示器锐利度（DDC）

    func refreshSharpness() {
        ddcQueue.async { [weak self] in
            let v = DDC.externalService().flatMap { DDC.read($0, DDC.sharpness)?.current }
            DispatchQueue.main.async { self?.sharpness = v; self?.rebuildMenu() }
        }
    }

    func changeSharpness(by delta: Int) {
        guard let cur = sharpness else { return }
        let target = max(0, cur + delta)
        ddcQueue.async { [weak self] in
            guard let av = DDC.externalService() else { return }
            DDC.write(av, DDC.sharpness, target)
            usleep(150_000)
            let v = DDC.read(av, DDC.sharpness)?.current   // 读回实际值（显示器会把超出范围的值压回上限）
            DispatchQueue.main.async { self?.sharpness = v ?? target; self?.rebuildMenu() }
        }
    }

    @objc func sharpnessUp() { changeSharpness(by: 1) }
    @objc func sharpnessDown() { changeSharpness(by: -1) }

    // 字体平滑：系统默认会把文字笔画加粗一点（AppleFontSmoothing 未设置时为开）。
    // 在缩放过的外接屏上关掉它，文字更细、边缘更利落。这是系统级设置，改后需重新打开 App 才生效。
    var fontSmoothingOn: Bool {
        let v = CFPreferencesCopyValue("AppleFontSmoothing" as CFString, kCFPreferencesAnyApplication,
                                       kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int
        return v != 0
    }

    @objc func toggleSmoothing() {
        let newValue: CFPropertyList? = fontSmoothingOn ? (0 as NSNumber) : nil   // nil = 恢复系统默认
        CFPreferencesSetValue("AppleFontSmoothing" as CFString, newValue, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        rebuildMenu()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = fontSmoothingOn ? L("已开启字体平滑", "Font smoothing is on") : L("已关闭字体平滑", "Font smoothing is off")
        alert.informativeText = L("已打开的 App 需要退出后重新打开才会生效；访达和程序坞在注销或重启后生效。", "Quit and reopen apps to see the change. Finder and the Dock update after you log out or restart.")
        alert.addButton(withTitle: L("好", "OK"))
        alert.runModal()
    }

    @objc func quit() { NSApp.terminate(nil) }
}

// 命令行开关：--login-on / --login-off 设置开机自动启动后直接退出（不改动显示器）
let args = CommandLine.arguments
if args.contains("--login-on") || args.contains("--login-off") {
    do {
        if args.contains("--login-on") { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
        print(SMAppService.mainApp.status == .enabled ? L("开机自动启动：已打开", "Launch at login: on") : L("开机自动启动：已关闭", "Launch at login: off"))
        exit(0)
    } catch {
        print(L("设置失败：", "Failed: ") + "\(error)")
        exit(1)
    }
}

// 退出信号（如 Ctrl+C、kill）时也恢复显示器
var signalSources: [DispatchSourceSignal] = []
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { NSApp.terminate(nil) }
    src.resume()
    signalSources.append(src)
}
app.run()

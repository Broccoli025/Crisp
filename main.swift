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

// 显示器的状态变化要等它稳定下来再处理（单位：秒）。
// 唤醒时显示器的信号常会在几秒内断开又接上好几次，这期间不能动它。
let settleDelay: TimeInterval = 3      // 最后一次变化之后，安静这么久才检查
let wakeDelay: TimeInterval = 6        // 唤醒之后，至少等这么久才检查
let unplugGrace: TimeInterval = 10     // 显示器连续不在线这么久，才当作真的拔掉了
let maxConfigAttempts = 4              // 镜像连续设置这么多次还不成功就停手，避免反复闪屏

// 运行记录：~/Library/Logs/Crisp.log，出问题时可以对照时间查看 Crisp 做过什么
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Crisp.log")
    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
    static func write(_ text: String) {
        let line = "\(stamp.string(from: Date())) \(text)\n"
        guard let data = line.data(using: .utf8) else { return }
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 512_000,
           let old = try? Data(contentsOf: url) {
            try? old.suffix(256_000).write(to: url)          // 文件太大时只留后半部分
        }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    var virtualDisplay: CGVirtualDisplay?
    var generation = 0                        // 每次创建或释放虚拟屏加一，用来忽略旧虚拟屏的回调
    var physicalID: CGDirectDisplayID = 0
    var physicalName = ""
    var enabled = true
    var pendingCheck: DispatchWorkItem?
    var targetHz: Double = 0
    var lastError = ""
    var systemAsleep = false                  // 电脑正在睡眠
    var screensAsleep = false                 // 屏幕正在休眠（电脑没睡）
    var quietUntil = Date.distantPast         // 这个时间之前不检查（唤醒后的等待期）
    var missingSince: Date?                   // 外接显示器从什么时候开始不在线
    var configAttempts = 0                    // 连续设置镜像的次数
    var lastOnline: [CGDirectDisplayID] = []
    var menuIsOpen = false
    var menuNeedsRebuild = false
    var lastSharpnessRead = Date.distantPast
    // 显示器锐利度（通过 DDC 读取；nil 表示不支持或还没读到）
    var sharpness: Int?
    let ddcQueue = DispatchQueue(label: "crisp.ddc")
    var chosenWidth: Int {
        get { let v = UserDefaults.standard.integer(forKey: "chosenWidth"); return v == 0 ? 2048 : v }
        set { UserDefaults.standard.set(newValue, forKey: "chosenWidth") }
    }

    // 刷新率：0 表示沿用显示器当前的刷新率
    var preferredHz: Double {
        get { UserDefaults.standard.double(forKey: "refreshRate") }
        set { UserDefaults.standard.set(newValue, forKey: "refreshRate") }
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
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        Log.write("启动 Crisp \(v)")
        lastOnline = onlineDisplays()
        setup()
        // 锐利度只在启动后和打开菜单时读取，不在显示器刚接上、信号还没稳定时去打扰它
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.refreshSharpness() }
    }

    func applicationWillTerminate(_ notification: Notification) { teardown(reason: "退出 Crisp") }

    // MARK: 找外接显示器

    func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }

    func externalDisplays() -> [CGDirectDisplayID] {
        onlineDisplays().filter { CGDisplayIsBuiltin($0) == 0 && CGDisplayVendorNumber($0) != virtualVendor }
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
        guard enabled, virtualDisplay == nil, !systemAsleep, !screensAsleep else { return }
        guard let pid = externalDisplays().first else { lastError = L("未检测到外接显示器", "No external display found"); return }
        physicalID = pid
        physicalName = screenName(pid)

        var hz = CGDisplayCopyDisplayMode(pid)?.refreshRate ?? 60
        if hz <= 0 { hz = 60 }
        if preferredHz > 0, let r = physicalRates().first(where: { abs($0 - preferredHz) < 0.5 }) { hz = r }
        targetHz = hz
        var mm = CGDisplayScreenSize(pid)
        if mm.width < 10 { mm = CGSize(width: 597, height: 336) }

        generation += 1
        let gen = generation
        let desc = CGVirtualDisplayDescriptor()
        desc.setDispatchQueue(DispatchQueue.main)
        desc.name = "Crisp \(physicalName)"
        desc.maxPixelsWide = UInt32(choices[0].w * 2)
        desc.maxPixelsHigh = UInt32(choices[0].h * 2)
        desc.sizeInMillimeters = mm
        desc.vendorID = virtualVendor
        desc.productID = 0x1440
        desc.serialNum = pid
        desc.terminationHandler = { [weak self] _, _ in
            // 系统那一侧把虚拟屏收走了（不是我们自己释放的）：清掉记录，稍后按需重建
            guard let self, gen == self.generation, self.virtualDisplay != nil else { return }
            Log.write("系统收走了虚拟屏")
            self.generation += 1
            self.virtualDisplay = nil
            self.scheduleCheck(after: settleDelay)
        }

        guard let vd = CGVirtualDisplay(descriptor: desc) else { lastError = L("创建虚拟屏失败", "Could not create virtual display"); Log.write("创建虚拟屏失败"); return }
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 1
        settings.modes = choices.map { CGVirtualDisplayMode(width: UInt($0.w), height: UInt($0.h), refreshRate: hz) }
        guard vd.apply(settings) else { lastError = L("虚拟屏设置失败", "Could not configure virtual display"); Log.write("虚拟屏设置失败"); return }
        virtualDisplay = vd
        lastError = ""
        missingSince = nil
        configAttempts = 0
        Log.write("创建虚拟屏 0x\(String(vd.displayID, radix: 16))，对应显示器 0x\(String(pid, radix: 16))「\(physicalName)」，\(Int(hz)) Hz")

        waitForVirtualDisplay(gen: gen, triesLeft: 24)
    }

    // 虚拟屏出现需要一点时间：等它上线并且列出了高清模式，再一次性设好分辨率、刷新率和镜像
    func waitForVirtualDisplay(gen: Int, triesLeft: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, gen == self.generation, let vd = self.virtualDisplay else { return }
            let ready = self.onlineDisplays().contains(vd.displayID) && !self.hiDPIModes().isEmpty
            if !ready && triesLeft > 0 { self.waitForVirtualDisplay(gen: gen, triesLeft: triesLeft - 1); return }
            self.ensureConfigured()
            self.rebuildMenu()
        }
    }

    // 外接显示器在原生分辨率下的全部模式（例如 2560×1440 的 180 / 165 / 144 / 120 / 60 Hz）
    func physicalNativeModes() -> [CGDisplayMode] {
        guard physicalID != 0 else { return [] }
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let all = (CGDisplayCopyAllDisplayModes(physicalID, opts) as? [CGDisplayMode]) ?? []
        let oneX = all.filter { $0.width == $0.pixelWidth && $0.refreshRate > 0 }   // 只看 1 倍的真实模式
        let base = oneX.isEmpty ? all.filter { $0.refreshRate > 0 } : oneX
        guard let native = base.max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) else { return [] }
        return base.filter { $0.pixelWidth == native.pixelWidth && $0.pixelHeight == native.pixelHeight }
    }

    func physicalRates() -> [Double] {
        Array(Set(physicalNativeModes().map { $0.refreshRate.rounded() })).sorted(by: >)
    }

    func hiDPIModes() -> [CGDisplayMode] {
        guard let vd = virtualDisplay else { return [] }
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let all = (CGDisplayCopyAllDisplayModes(vd.displayID, opts) as? [CGDisplayMode]) ?? []
        return all.filter { $0.pixelWidth == $0.width * 2 }
    }

    func hiDPIMode(width: Int) -> CGDisplayMode? {
        hiDPIModes().filter { $0.width == width }.max(by: { $0.refreshRate < $1.refreshRate })
    }

    // 现在的状态是不是已经符合要求：外接显示器在镜像虚拟屏，虚拟屏用的是选定的缩放分辨率
    func isConfigured() -> Bool {
        guard let vd = virtualDisplay else { return false }
        guard CGDisplayMirrorsDisplay(physicalID) == vd.displayID else { return false }
        if let want = hiDPIMode(width: chosenWidth), let cur = CGDisplayCopyDisplayMode(vd.displayID),
           cur.ioDisplayModeID != want.ioDisplayModeID { return false }
        return true
    }

    // 符合要求就什么都不做；不符合才动显示器，并且限制连续尝试的次数
    func ensureConfigured() {
        guard virtualDisplay != nil else { return }
        if isConfigured() { configAttempts = 0; if lastError.hasPrefix("⚠︎") { lastError = "" }; return }
        guard configAttempts < maxConfigAttempts else {
            if !lastError.hasPrefix("⚠︎") {
                lastError = L("⚠︎ 镜像多次设置不成功，已暂停重试", "⚠︎ Mirroring keeps failing; retries paused")
                Log.write("镜像连续 \(configAttempts) 次没有设置成功，暂停重试，等下一次插拔、唤醒或手动操作")
            }
            return
        }
        configAttempts += 1
        configure()
    }

    // 动显示器的次数越少越好：每提交一次配置，显示器都要重新同步一次信号
    // （画面会闪一下，有的线材上会闪出紫色）。所以只改和要求不一样的地方，最多提交两次：
    //   第一次：虚拟屏的缩放分辨率、外接显示器的刷新率（已经对的就跳过）；
    //   第二次：让外接显示器镜像虚拟屏（系统不允许把“改刷新率”和“设镜像”放在同一次里，会报错 1010）。
    // 刷新率越高，线材要传的数据越多；转接线带宽不够时会出现发紫、雪花一样的乱码，这时调低一档就好。
    func configure() {
        guard let vd = virtualDisplay, physicalID != 0 else { return }
        let vID = vd.displayID
        let mirrored = CGDisplayMirrorsDisplay(physicalID) == vID
        var steps: [String] = []
        var cfg: CGDisplayConfigRef?

        // 第一次：两块屏各自的模式
        var vMode: CGDisplayMode?
        if let m = hiDPIMode(width: chosenWidth) {
            if CGDisplayCopyDisplayMode(vID)?.ioDisplayModeID != m.ioDisplayModeID { vMode = m }
        } else {
            lastError = L("没有 \(chosenWidth) 这一档", "\(chosenWidth) is not available")
        }
        var pMode: CGDisplayMode?
        // 镜像状态下系统报告的是虚拟屏的模式，读不到显示器自己的刷新率，所以只在还没镜像时核对
        if !mirrored, targetHz > 0, let cur = CGDisplayCopyDisplayMode(physicalID),
           let m = physicalNativeModes().first(where: { abs($0.refreshRate - targetHz) < 0.5 }),
           cur.ioDisplayModeID != m.ioDisplayModeID { pMode = m }
        if vMode != nil || pMode != nil {
            guard CGBeginDisplayConfiguration(&cfg) == .success else { Log.write("无法开始显示器配置"); return }
            if let m = vMode { CGConfigureDisplayWithDisplayMode(cfg, vID, m, nil); steps.append("虚拟屏 \(m.width)×\(m.height)") }
            if let m = pMode { CGConfigureDisplayWithDisplayMode(cfg, physicalID, m, nil); steps.append("显示器 \(m.pixelWidth)×\(m.pixelHeight) @ \(Int(m.refreshRate.rounded())) Hz") }
            let r = CGCompleteDisplayConfiguration(cfg, .forSession)
            Log.write("配置（第 \(configAttempts) 次）：\(steps.joined(separator: "，")) → \(r == .success ? "成功" : "失败，错误 \(r.rawValue)")")
        }

        // 第二次：镜像
        if !mirrored {
            let origin = CGDisplayBounds(physicalID).origin
            guard CGBeginDisplayConfiguration(&cfg) == .success else { Log.write("无法开始显示器配置"); return }
            CGConfigureDisplayMirrorOfDisplay(cfg, physicalID, vID)
            CGConfigureDisplayOrigin(cfg, vID, Int32(origin.x), Int32(origin.y))
            let r = CGCompleteDisplayConfiguration(cfg, .forSession)
            Log.write("配置（第 \(configAttempts) 次）：显示器镜像虚拟屏 → \(r == .success ? "成功" : "失败，错误 \(r.rawValue)")")
            if r != .success { lastError = L("镜像失败（错误 \(r.rawValue)）", "Mirroring failed (error \(r.rawValue))") }
        }
    }

    func teardown(reason: String) {
        guard virtualDisplay != nil else { return }
        Log.write("释放虚拟屏：\(reason)")
        generation += 1
        if physicalID != 0, onlineDisplays().contains(physicalID) {
            var cfg: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&cfg) == .success {
                CGConfigureDisplayMirrorOfDisplay(cfg, physicalID, kCGNullDirectDisplay)
                CGCompleteDisplayConfiguration(cfg, .forSession)
            }
        }
        virtualDisplay = nil   // 释放后虚拟屏自动消失
        missingSince = nil
        configAttempts = 0
    }

    // MARK: 显示器插拔、睡眠唤醒

    // 安排一次检查。新的安排会顶掉旧的，所以显示器连续变化时只在最后安静下来之后检查一次。
    func scheduleCheck(after delay: TimeInterval) {
        pendingCheck?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.check() }
        pendingCheck = item
        let wait = max(delay, quietUntil.timeIntervalSinceNow)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: item)
    }

    @objc func screensChanged() {
        let now = onlineDisplays()
        if now != lastOnline {                 // 有显示器接上或断开：重新给几次设置镜像的机会
            Log.write("在线的显示器变了：\(lastOnline.map { "0x" + String($0, radix: 16) }) → \(now.map { "0x" + String($0, radix: 16) })")
            lastOnline = now
            configAttempts = 0
        }
        scheduleCheck(after: settleDelay)
    }

    @objc func willSleep() {
        Log.write("电脑进入睡眠")
        systemAsleep = true
        pendingCheck?.cancel()
    }

    @objc func didWake() {
        Log.write("电脑唤醒")
        systemAsleep = false
        afterWake()
    }

    @objc func screensDidSleep() {
        Log.write("屏幕休眠")
        screensAsleep = true
        pendingCheck?.cancel()
    }

    @objc func screensDidWake() {
        Log.write("屏幕点亮")
        screensAsleep = false
        afterWake()
    }

    func afterWake() {
        missingSince = nil                     // 睡眠期间显示器不在线不算“拔掉”
        configAttempts = 0
        quietUntil = Date().addingTimeInterval(wakeDelay)
        scheduleCheck(after: wakeDelay)
    }

    func check() {
        defer { rebuildMenu() }
        // 睡眠或屏幕休眠期间不动显示器：这时显示器不在线是正常的，唤醒后会再检查
        if systemAsleep || screensAsleep { return }
        let ext = externalDisplays()
        guard virtualDisplay != nil else {
            if enabled && !ext.isEmpty { setup() }           // 显示器插回来了
            return
        }
        if !ext.contains(physicalID) {
            if let other = ext.first {
                // 同一个接口上显示器的编号变了，或者换了一台：虚拟屏留着不动，改成让新的这台来镜像
                Log.write("外接显示器编号从 0x\(String(physicalID, radix: 16)) 变为 0x\(String(other, radix: 16))")
                physicalID = other
                physicalName = screenName(other)
            } else {
                // 暂时不在线。唤醒、切换输入口时信号会短暂断开，不能马上就拆虚拟屏；
                // 连续不在线超过 unplugGrace 才当作真的拔掉了。
                let since = missingSince ?? Date()
                missingSince = since
                let gone = Date().timeIntervalSince(since)
                if gone >= unplugGrace {
                    teardown(reason: "外接显示器已连续 \(Int(gone)) 秒不在线")
                } else {
                    if gone < 0.5 { Log.write("外接显示器暂时不在线，先等 \(Int(unplugGrace)) 秒") }
                    scheduleCheck(after: unplugGrace - gone + 0.3)
                }
                return
            }
        }
        if missingSince != nil { Log.write("外接显示器回来了，虚拟屏保持不变") }
        missingSince = nil
        ensureConfigured()                                   // 镜像被系统恢复好了就什么都不做
    }

    // MARK: 菜单

    func rebuildMenu() {
        if menuIsOpen { menuNeedsRebuild = true; return }    // 菜单开着时不替换它，关上后再刷新
        let menu = NSMenu()
        menu.delegate = self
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

        let rates = virtualDisplay != nil ? physicalRates() : []
        if !rates.isEmpty {
            let cur = targetHz > 0 ? targetHz : (CGDisplayCopyDisplayMode(physicalID)?.refreshRate ?? 60)
            let item = NSMenuItem(title: L("刷新率：\(Int(cur.rounded())) Hz", "Refresh Rate: \(Int(cur.rounded())) Hz"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for r in rates {
                let it = NSMenuItem(title: "\(Int(r)) Hz", action: #selector(pickRate(_:)), keyEquivalent: "")
                it.target = self
                it.tag = Int(r)
                it.state = abs(r - cur) < 0.5 ? .on : .off
                sub.addItem(it)
            }
            sub.addItem(.separator())
            sub.addItem(NSMenuItem(title: L("画面偶尔发紫、出现雪花或乱码时，调低一档", "Lower this if the screen flashes purple or shows noise"), action: nil, keyEquivalent: ""))
            item.submenu = sub
            menu.addItem(item)
        }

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

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menuIsOpen = true
        if Date().timeIntervalSince(lastSharpnessRead) > 30 { refreshSharpness() }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menuIsOpen = false
        // 等菜单项的动作执行完再刷新
        DispatchQueue.main.async { [weak self] in
            guard let self, self.menuNeedsRebuild, !self.menuIsOpen else { return }
            self.menuNeedsRebuild = false
            self.rebuildMenu()
        }
    }

    @objc func pick(_ sender: NSMenuItem) {
        chosenWidth = sender.tag
        Log.write("手动选择缩放分辨率 \(sender.tag)")
        configAttempts = 0
        if virtualDisplay == nil { enabled = true; setup() } else { ensureConfigured(); rebuildMenu() }
    }

    @objc func pickRate(_ sender: NSMenuItem) {
        preferredHz = Double(sender.tag)
        Log.write("手动选择刷新率 \(sender.tag) Hz")
        guard virtualDisplay != nil else { return }
        // 虚拟屏的刷新率要和显示器一致，否则画面会一顿一顿的，所以重建一次虚拟屏
        teardown(reason: "更换刷新率")
        rebuildMenu()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.setup() }
    }

    @objc func toggleEnabled() {
        if virtualDisplay != nil { enabled = false; teardown(reason: "手动停用 HiDPI") } else { enabled = true; configAttempts = 0; setup() }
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
        lastSharpnessRead = Date()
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

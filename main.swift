// Crisp：给没有 HiDPI 的外接显示器（如 2560×1440）开启清晰的缩放模式。
// 做法：造一块看不见的高清虚拟屏（画面按 2 倍像素渲染），再让外接显示器镜像显示它，
// 系统会把 2 倍像素的画面缩小到显示器上，字就既大又清晰（和 Retina 屏的原理一样）。
// 退出本程序时虚拟屏自动消失，显示器恢复原样。

import AppKit
import Carbon.HIToolbox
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
    // 画面来源（显示器的各路信号，通过 DDC 读取）
    // 显示器内部用一个代码表示每一路信号；不同品牌的代码不统一，所以界面上只显示名字，不显示代码。
    var inputs: [Int] = []          // 显示器支持的各路信号代码
    var currentInput: Int?          // 显示器此刻显示的那一路
    var hotKeyRefs: [EventHotKeyRef?] = []
    var identifying = false         // 正在运行“识别画面来源”向导

    /// 这台 Mac 所在的那一路（第一次读到时自动记下；也可以在菜单里改）
    var macInput: Int? {
        get { let v = UserDefaults.standard.integer(forKey: "macInput"); return v == 0 ? nil : v }
        set { UserDefaults.standard.set(newValue ?? 0, forKey: "macInput") }
    }
    /// 用户给各路信号起的名字（代码 → 名字）
    var sourceNames: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "sourceNames") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "sourceNames") }
    }
    /// 不在列表里显示的信号（识别时“没有画面”或“画面没变”的那几路）
    var hiddenSources: Set<Int> {
        get { Set(UserDefaults.standard.array(forKey: "hiddenSources") as? [Int] ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: "hiddenSources") }
    }

    /// 显示给用户的名字
    func sourceName(_ code: Int) -> String {
        if code == macInput { return L("这台 Mac", "This Mac") }
        if let n = sourceNames[String(code)], !n.isEmpty { return n }
        let idx = (inputs.firstIndex(of: code) ?? 0) + 1
        return L("信号源 \(idx)", "Input \(idx)")
    }

    /// 菜单里可以一键切换的来源：这台 Mac 排第一，其余按显示器的顺序，去掉隐藏的，最多 4 个
    var quickSources: [Int] {
        var list: [Int] = []
        if let m = macInput, inputs.contains(m) { list.append(m) }
        list += inputs.filter { $0 != macInput && !hiddenSources.contains($0) }
        return Array(list.prefix(4))
    }

    /// 是否还没有给其他设备命名过（用来提示运行识别向导）
    var needsIdentify: Bool {
        inputs.filter { $0 != macInput }.allSatisfy { sourceNames[String($0)] == nil && !hiddenSources.contains($0) }
    }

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
        registerHotKey()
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
            refreshSharpness()                   // 顺便刷新输入口和锐利度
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

        if !inputs.isEmpty {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: L("画面来源", "Input Source")))
            for (i, code) in quickSources.enumerated() {
                let it = NSMenuItem(title: sourceName(code), action: #selector(pickSource(_:)), keyEquivalent: String(i + 1))
                it.keyEquivalentModifierMask = [.command, .option]
                it.target = self
                it.tag = code
                it.state = code == currentInput ? .on : .off
                menu.addItem(it)
            }
            if needsIdentify {
                let it = NSMenuItem(title: L("识别其他设备…", "Identify Other Devices…"), action: #selector(identifySources), keyEquivalent: "")
                it.target = self
                menu.addItem(it)
            }
        }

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

        if !inputs.isEmpty {
            let item = NSMenuItem(title: L("画面来源设置", "Input Source Settings"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let ident = NSMenuItem(title: L("识别画面来源…", "Identify Input Sources…"), action: #selector(identifySources), keyEquivalent: "")
            ident.target = self
            sub.addItem(ident)
            sub.addItem(.separator())
            for code in inputs {
                let row = NSMenuItem(title: sourceName(code), action: nil, keyEquivalent: "")
                row.state = hiddenSources.contains(code) && code != macInput ? .off : .on
                let rowSub = NSMenu()
                let rename = NSMenuItem(title: L("重命名…", "Rename…"), action: #selector(renameSource(_:)), keyEquivalent: "")
                rename.target = self; rename.tag = code
                if code == macInput { rename.action = nil }
                rowSub.addItem(rename)
                let show = NSMenuItem(title: L("显示在列表中", "Show in Menu"), action: #selector(toggleSourceVisible(_:)), keyEquivalent: "")
                show.target = self; show.tag = code
                show.state = hiddenSources.contains(code) ? .off : .on
                if code == macInput { show.action = nil }
                rowSub.addItem(show)
                let setMac = NSMenuItem(title: L("这一路是这台 Mac", "This Is This Mac"), action: #selector(setAsMac(_:)), keyEquivalent: "")
                setMac.target = self; setMac.tag = code
                setMac.state = code == macInput ? .on : .off
                rowSub.addItem(setMac)
                row.submenu = rowSub
                sub.addItem(row)
            }
            sub.addItem(.separator())
            if let m = macInput {
                sub.addItem(NSMenuItem(title: L("Windows 端安装时填写的代码：\(m)", "Code for the Windows helper: \(m)"), action: nil, keyEquivalent: ""))
            }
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
        let needCaps = inputs.isEmpty
        ddcQueue.async { [weak self] in
            let av = DDC.externalService()
            let v = av.flatMap { DDC.read($0, DDC.sharpness)?.current }
            let input = av.flatMap { DDC.read($0, DDC.inputSource)?.current }
            let list = needCaps ? (av.flatMap { DDC.capabilities($0) }.map { DDC.supportedInputs($0) } ?? []) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.sharpness = v
                if let list, !list.isEmpty { self.inputs = list }
                if let input {
                    self.currentInput = input
                    if self.macInput == nil { self.macInput = input }
                }
                self.rebuildMenu()
            }
        }
    }

    // MARK: 输入源切换（DDC）

    func switchInput(to value: Int) {
        currentInput = value
        rebuildMenu()
        ddcQueue.async {
            guard let av = DDC.externalService() else {
                DispatchQueue.main.async { NSSound.beep() }   // 显示器已断开，无法从这台 Mac 发送切换命令
                return
            }
            DDC.write(av, DDC.inputSource, value)
        }
    }

    @objc func pickSource(_ sender: NSMenuItem) { switchInput(to: sender.tag) }

    /// 快捷键 ⌥⌘1–4：切到列表里第 n 个来源
    func switchToQuick(_ n: Int) {
        let list = quickSources
        guard n >= 1, n <= list.count else { NSSound.beep(); return }
        switchInput(to: list[n - 1])
    }

    @objc func setAsMac(_ sender: NSMenuItem) {
        macInput = sender.tag
        var h = hiddenSources; h.remove(sender.tag); hiddenSources = h
        rebuildMenu()
    }

    @objc func toggleSourceVisible(_ sender: NSMenuItem) {
        var h = hiddenSources
        if h.contains(sender.tag) { h.remove(sender.tag) } else { h.insert(sender.tag) }
        hiddenSources = h
        rebuildMenu()
    }

    @objc func renameSource(_ sender: NSMenuItem) {
        let code = sender.tag
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("重命名画面来源", "Rename Input Source")
        alert.informativeText = L("给“\(sourceName(code))”起个名字，例如：游戏本、工作电脑、游戏机。", "Enter a name for “\(sourceName(code))”, e.g. Gaming PC, Work Laptop, Console.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = sourceNames[String(code)] ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L("保存", "Save"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            var names = sourceNames
            let t = field.stringValue.trimmingCharacters(in: .whitespaces)
            names[String(code)] = t.isEmpty ? nil : t
            sourceNames = names
            rebuildMenu()
        }
    }

    // MARK: 识别画面来源（向导）
    // 依次切到其他每一路，停 10 秒后自动切回这台 Mac，再问用户刚才看到了什么。

    @objc func identifySources() {
        guard !identifying, let mac = macInput else { NSSound.beep(); return }
        let others = inputs.filter { $0 != mac }
        guard !others.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        let intro = NSAlert()
        intro.messageText = L("识别画面来源", "Identify Input Sources")
        intro.informativeText = L(
            "Crisp 会把显示器依次切到其他 \(others.count) 路信号，每路停留约 10 秒，再自动切回这台 Mac，然后问你刚才看到了什么。\n\n开始前请先唤醒接在显示器上的其他设备。如果最后显示器没有切回来，请用显示器上的按钮切回这台 Mac。",
            "Crisp will switch the monitor to each of the other \(others.count) inputs for about 10 seconds, switch back to this Mac, then ask what you saw.\n\nWake your other devices first. If the monitor does not come back, switch it to this Mac with the monitor's own buttons.")
        intro.addButton(withTitle: L("开始", "Start"))
        intro.addButton(withTitle: L("取消", "Cancel"))
        guard intro.runModal() == .alertFirstButtonReturn else { return }
        identifying = true
        identifyStep(others, index: 0, mac: mac)
    }

    func identifyStep(_ others: [Int], index: Int, mac: Int) {
        guard index < others.count else {
            identifying = false
            rebuildMenu()
            NSApp.activate(ignoringOtherApps: true)
            let done = NSAlert()
            done.messageText = L("识别完成", "Done")
            done.informativeText = L("现在可以在菜单里直接切换，或者按 ⌥⌘1、⌥⌘2… 切换。名字以后可以在“画面来源设置”里修改。",
                                     "Switch from the menu, or press ⌥⌘1, ⌥⌘2… Names can be changed later in Input Source Settings.")
            done.addButton(withTitle: L("好", "OK"))
            done.runModal()
            return
        }
        let code = others[index]
        switchInput(to: code)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.switchInput(to: mac)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.askWhatWasSeen(others, index: index, mac: mac)
            }
        }
    }

    func askWhatWasSeen(_ others: [Int], index: Int, mac: Int) {
        let code = others[index]
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("第 \(index + 1) 路（共 \(others.count) 路）：刚才显示器上出现了什么？",
                              "Input \(index + 1) of \(others.count): what did the monitor show?")
        alert.informativeText = L("如果出现了某台设备的画面，给它起个名字并保存。",
                                  "If you saw one of your devices, give it a name and save.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = L("例如：游戏本", "e.g. Gaming PC")
        field.stringValue = sourceNames[String(code)] ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L("保存名字", "Save Name"))           // 1
        alert.addButton(withTitle: L("没有画面", "No Picture"))          // 2
        alert.addButton(withTitle: L("画面没变", "Nothing Changed"))     // 3
        alert.addButton(withTitle: L("再看一次", "Try Again"))           // 4
        let r = alert.runModal()
        var names = sourceNames
        var hidden = hiddenSources
        switch r {
        case .alertFirstButtonReturn:
            let t = field.stringValue.trimmingCharacters(in: .whitespaces)
            names[String(code)] = t.isEmpty ? nil : t
            hidden.remove(code)
        case .alertSecondButtonReturn, .alertThirdButtonReturn:
            names[String(code)] = nil
            hidden.insert(code)
        default:
            identifyStep(others, index: index, mac: mac)   // 再看一次
            return
        }
        sourceNames = names
        hiddenSources = hidden
        rebuildMenu()
        identifyStep(others, index: index + 1, mac: mac)
    }

    /// 全局快捷键 ⌥⌘1–⌥⌘4：切到“画面来源”列表里的第 1–4 个
    /// （外接键盘若把 Ctrl 和 Command 互换过，手指按的就是 Ctrl + Alt + 数字，和 Windows 上一样）
    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let which = hk.id
            DispatchQueue.main.async {
                guard let app = NSApp.delegate as? AppDelegate else { return }
                app.switchToQuick(Int(which))
            }
            return noErr
        }, 1, &spec, nil, nil)
        for (id, key) in [(UInt32(1), kVK_ANSI_1), (UInt32(2), kVK_ANSI_2), (UInt32(3), kVK_ANSI_3), (UInt32(4), kVK_ANSI_4)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), UInt32(cmdKey | optionKey), EventHotKeyID(signature: OSType(0x43525350), id: id),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeyRefs.append(ref)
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

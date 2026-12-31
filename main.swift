// Light — app menu bar chỉnh độ sáng màn hình cho Mac (Apple Silicon)
// - Màn hình ngoài (Dell, LG...): điều khiển phần cứng qua DDC/CI
// - Màn hình Apple (Studio Display, built-in): qua DisplayServices
// - Nếu màn hình không hỗ trợ DDC: làm tối bằng phần mềm (gamma)
// Phím tắt: ⌃⌥↑ / ⌃⌥↓ tăng/giảm 10% tất cả màn hình

import Cocoa
import IOKit
import Carbon
import ServiceManagement

// MARK: - Private API (IOKit, Apple Silicon)

@_silgen_name("IOAVServiceCreateWithService")
func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?

@_silgen_name("IOAVServiceReadI2C")
func IOAVServiceReadI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ offset: UInt32,
                        _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

@_silgen_name("IOAVServiceWriteI2C")
func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ dataAddress: UInt32,
                         _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

// MARK: - DisplayServices (màn hình Apple)

enum AppleDisplayServices {
    typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    static let getFn: GetFn? = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetFn.self) }
    static let setFn: SetFn? = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetFn.self) }

    static func get(_ id: CGDirectDisplayID) -> Float? {
        guard let getFn else { return nil }
        var v: Float = -1
        return getFn(id, &v) == 0 && v >= 0 ? v : nil
    }
    static func set(_ id: CGDirectDisplayID, _ v: Float) { _ = setFn?(id, v) }
}

// MARK: - DDC/CI

final class DDC {
    let service: CFTypeRef
    init(_ service: CFTypeRef) { self.service = service }

    private func write(_ bytes: inout [UInt8]) -> Bool {
        let n = UInt32(bytes.count)
        return bytes.withUnsafeMutableBytes { IOAVServiceWriteI2C(service, 0x37, 0x51, $0.baseAddress!, n) } == KERN_SUCCESS
    }

    @discardableResult
    func set(vcp: UInt8, value: UInt16) -> Bool {
        var d: [UInt8] = [0x84, 0x03, vcp, UInt8(value >> 8), UInt8(value & 0xFF), 0]
        d[5] = 0x6E ^ 0x51 ^ d[0] ^ d[1] ^ d[2] ^ d[3] ^ d[4]
        var ok = false
        for _ in 0..<2 { usleep(10_000); if write(&d) { ok = true } }
        return ok
    }

    func get(vcp: UInt8) -> (current: UInt16, max: UInt16)? {
        for _ in 0..<4 {
            var req: [UInt8] = [0x82, 0x01, vcp, 0]
            req[3] = 0x6E ^ 0x51 ^ req[0] ^ req[1] ^ req[2]
            usleep(10_000)
            guard write(&req) else { continue }
            usleep(50_000)
            var r = [UInt8](repeating: 0, count: 12)
            let rc = r.withUnsafeMutableBytes { IOAVServiceReadI2C(service, 0x37, 0x51, $0.baseAddress!, 12) }
            guard rc == KERN_SUCCESS else { continue }
            // Tìm gói "VCP reply": 0x02, result=0, vcp, type, maxH, maxL, curH, curL
            for i in 0..<(r.count - 7) where r[i] == 0x02 && r[i + 1] == 0x00 && r[i + 2] == vcp {
                let mx = UInt16(r[i + 4]) << 8 | UInt16(r[i + 5])
                let cur = UInt16(r[i + 6]) << 8 | UInt16(r[i + 7])
                if mx > 0 && cur <= mx { return (cur, mx) }
            }
        }
        return nil
    }
}

/// Tìm các cổng DDC của màn hình ngoài, kèm thông tin EDID để khớp với CGDisplay
func findExternalDDC() -> [(vendor: Int, product: Int, ddc: DDC)] {
    var result: [(Int, Int, DDC)] = []
    var iter = io_iterator_t()
    guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane,
                                   IOOptionBits(kIORegistryIterateRecursively), &iter) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iter) }

    var lastVendor = 0, lastProduct = 0
    while case let entry = IOIteratorNext(iter), entry != 0 {
        defer { IOObjectRelease(entry) }
        let cls = (IOObjectCopyClass(entry)?.takeRetainedValue() as String?) ?? ""
        if cls.contains("AppleCLCD2") || cls.contains("IOMobileFramebufferShim") {
            if let attrs = IORegistryEntryCreateCFProperty(entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
               let prod = attrs["ProductAttributes"] as? [String: Any] {
                lastVendor = prod["LegacyManufacturerID"] as? Int ?? 0
                lastProduct = prod["ProductID"] as? Int ?? 0
            }
        } else if cls == "DCPAVServiceProxy" {
            let loc = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            if loc == "External", let av = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                result.append((lastVendor, lastProduct, DDC(av)))
            }
        }
    }
    return result
}

// MARK: - Display

final class Display {
    enum Backend { case apple, ddc(DDC), software }

    let id: CGDirectDisplayID
    let name: String
    let backend: Backend
    private(set) var value: Double          // 0...1
    private var ddcMax: UInt16 = 100

    private static let queue = DispatchQueue(label: "dosang.ddc")
    private let lock = NSLock()
    private var pending: Double?
    private var writing = false

    init(id: CGDirectDisplayID, name: String, ddcCandidate: DDC?) {
        self.id = id
        self.name = name
        if let v = AppleDisplayServices.get(id) {
            backend = .apple
            value = Double(v)
        } else if let ddc = ddcCandidate, let r = ddc.get(vcp: 0x10) {
            backend = .ddc(ddc)
            ddcMax = r.max
            value = Double(r.current) / Double(r.max)
        } else {
            backend = .software
            value = UserDefaults.standard.object(forKey: "soft-\(id)") as? Double ?? 1.0
            if value < 1 { applySoftware() }
        }
    }

    var kindLabel: String {
        switch backend {
        case .apple: return "Apple"
        case .ddc: return "DDC"
        case .software: return "phần mềm"
        }
    }

    func set(_ v: Double) {
        let v = min(1, max(0, v))
        value = v
        switch backend {
        case .apple:
            AppleDisplayServices.set(id, Float(v))
        case .software:
            UserDefaults.standard.set(v, forKey: "soft-\(id)")
            applySoftware()
        case .ddc(let ddc):
            lock.lock()
            pending = v
            let start = !writing
            writing = true
            lock.unlock()
            guard start else { return }
            let mx = ddcMax
            Display.queue.async { [weak self] in
                while let self {
                    self.lock.lock()
                    guard let next = self.pending else { self.writing = false; self.lock.unlock(); return }
                    self.pending = nil
                    self.lock.unlock()
                    ddc.set(vcp: 0x10, value: UInt16((next * Double(mx)).rounded()))
                }
            }
        }
    }

    private func applySoftware() {
        let g = Float(0.15 + 0.85 * value)
        CGSetDisplayTransferByFormula(id, 0, g, 1, 0, g, 1, 0, g, 1)
    }
}

// MARK: - Slider row trong menu

final class SliderRow: NSView {
    let display: Display
    let slider = NSSlider()
    let percent = NSTextField(labelWithString: "")

    init(display: Display) {
        self.display = display
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 54))

        let title = NSTextField(labelWithString: "\(display.name)  ·  \(display.kindLabel)")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.frame = NSRect(x: 18, y: 30, width: 264, height: 16)
        title.lineBreakMode = .byTruncatingTail

        let lo = NSImageView(image: NSImage(systemSymbolName: "sun.min", accessibilityDescription: nil)!)
        lo.frame = NSRect(x: 16, y: 6, width: 16, height: 16)
        lo.contentTintColor = .secondaryLabelColor

        slider.frame = NSRect(x: 36, y: 4, width: 200, height: 20)
        slider.minValue = 0; slider.maxValue = 100
        slider.doubleValue = display.value * 100
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changed)

        let hi = NSImageView(image: NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)!)
        hi.frame = NSRect(x: 240, y: 6, width: 16, height: 16)
        hi.contentTintColor = .secondaryLabelColor

        percent.frame = NSRect(x: 258, y: 6, width: 36, height: 16)
        percent.alignment = .right
        percent.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        percent.textColor = .secondaryLabelColor
        updatePercent()

        [title, lo, slider, hi, percent].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    func updatePercent() { percent.stringValue = "\(Int(display.value * 100 + 0.5))%" }

    @objc func changed() {
        display.set(slider.doubleValue / 100)
        updatePercent()
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate!
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    var displays: [Display] = []
    var hotKeys: [EventHotKeyRef?] = []
    let hid = HIDWatcher()
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

    func applicationDidFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        statusItem.button?.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: "Độ sáng")
        statusItem.button?.imagePosition = .imageLeading
        menu.delegate = self
        statusItem.menu = menu
        reloadDisplays()
        registerHotKeys()
        hid.start()
        // Tự kiểm tra lại quyền mỗi 3 giây (khi anh vừa bật quyền trong Cài đặt)
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.mediaTapActive { self.installMediaKeyTap() }
            if !self.hid.opened { self.hid.start() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func applicationWillTerminate(_ n: Notification) {
        CGDisplayRestoreColorSyncSettings()
    }

    @objc func screensChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.reloadDisplays() }
    }

    func reloadDisplays() {
        var ddcs = findExternalDDC()
        var list: [Display] = []
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            var candidate: DDC? = nil
            if CGDisplayIsBuiltin(id) == 0 && !ddcs.isEmpty {
                let v = Int(CGDisplayVendorNumber(id)), p = Int(CGDisplayModelNumber(id))
                let idx = ddcs.firstIndex { $0.vendor == v && $0.product == p } ?? 0
                candidate = ddcs.remove(at: idx).ddc
            }
            list.append(Display(id: id, name: screen.localizedName, ddcCandidate: candidate))
        }
        displays = list
    }

    // Menu được dựng lại mỗi lần mở để luôn đúng trạng thái
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let ver = NSMenuItem(title: "Giới thiệu Light  (v\(AppDelegate.version))", action: #selector(showAbout), keyEquivalent: "")
        ver.target = self
        menu.addItem(ver)
        menu.addItem(.separator())
        for d in displays {
            let item = NSMenuItem()
            item.view = SliderRow(display: d)
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let presets = NSMenuItem(title: "Mức nhanh", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for p in [0, 25, 50, 75, 100] {
            let it = NSMenuItem(title: "\(p)%", action: #selector(preset(_:)), keyEquivalent: "")
            it.tag = p; it.target = self
            sub.addItem(it)
        }
        presets.submenu = sub
        menu.addItem(presets)

        let dark = NSMenuItem(title: "Chế độ tối (Dark Mode)", action: #selector(toggleDark), keyEquivalent: "d")
        dark.target = self
        dark.state = isDarkMode ? .on : .off
        menu.addItem(dark)

        menu.addItem(.separator())
        let login = NSMenuItem(title: "Mở cùng máy khi khởi động", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let fk = NSMenuItem(title: "Dùng F1 / F2 để chỉnh độ sáng", action: #selector(toggleFKeys), keyEquivalent: "")
        fk.target = self
        fk.state = fKeysEnabled ? .on : .off
        menu.addItem(fk)

        if !hid.opened {
            let im = NSMenuItem(title: "⚠︎ Cấp quyền Giám sát đầu vào cho phím F1/F2…", action: #selector(requestInputMonitoring), keyEquivalent: "")
            im.target = self
            menu.addItem(im)
        }

        let hint = NSMenuItem(title: "Phím tắt khác: ⌃⌥↑ / ⌃⌥↓", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)

        let reload = NSMenuItem(title: "Quét lại màn hình", action: #selector(rescan), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Thoát", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc func showAbout() { AboutWindow.show() }

    @objc func preset(_ sender: NSMenuItem) {
        displays.forEach { $0.set(Double(sender.tag) / 100) }
    }

    @objc func rescan() { reloadDisplays() }

    var isDarkMode: Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }

    @objc func toggleDark() {
        let src = "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
        if err != nil {
            let a = NSAlert()
            a.messageText = "Chưa có quyền đổi chế độ tối"
            a.informativeText = "Vào Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Tự động hoá, bật “System Events” cho Light."
            a.runModal()
        }
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    // MARK: Phím tắt toàn cục (không cần quyền Accessibility)

    func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            dlog("hotkey id=\(id)")
            DispatchQueue.main.async { AppDelegate.shared.step(id % 2 == 1 ? 1 : -1, source: "hotkey") }
            return noErr
        }, 1, &spec, nil, nil)

        // ⌃⌥↑ / ⌃⌥↓ (id 1, 2) — luôn bật
        let mods = UInt32(controlKey | optionKey)
        for (key, id) in [(kVK_UpArrow, 1), (kVK_DownArrow, 2)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: OSType(0x44534E47), id: UInt32(id)),
                                GetApplicationEventTarget(), 0, &ref)
            hotKeys.append(ref)
        }
        updateFKeys()
        installMediaKeyTap()
    }

    // F2 = sáng hơn (id 3), F1 = tối hơn (id 4)
    var fKeyRefs: [EventHotKeyRef?] = []
    var fKeysEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "fkeys") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "fkeys"); updateFKeys() }
    }

    func updateFKeys() {
        fKeyRefs.forEach { if let r = $0 { UnregisterEventHotKey(r) } }
        fKeyRefs = []
        guard fKeysEnabled else { return }
        for (key, id) in [(kVK_F2, 3), (kVK_F1, 4)] {
            var ref: EventHotKeyRef?
            let st = RegisterEventHotKey(UInt32(key), 0, EventHotKeyID(signature: OSType(0x44534E47), id: UInt32(id)),
                                GetApplicationEventTarget(), 0, &ref)
            dlog("register F-key \(key) status=\(st)")
            fKeyRefs.append(ref)
        }
    }

    @objc func toggleFKeys() { fKeysEnabled.toggle() }

    // Phím độ sáng kiểu Mac (bàn phím ở chế độ Mac gửi "brightness up/down" thay vì F1/F2)
    var mediaTapActive = false

    func installMediaKeyTap() {
        guard mediaKeyTap == nil else { return }
        dlog("installMediaKeyTap: AXTrusted=\(AXIsProcessTrusted())")
        let mask = CGEventMask(1 << 14 | 1 << 10) // NSSystemDefined + keyDown
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = mediaKeyTap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if type == .keyDown {
                let kc = event.getIntegerValueField(.keyboardEventKeycode)
                if kc >= 96 || event.flags.contains(.maskSecondaryFn) { dlog("keyDown code=\(kc) flags=\(event.flags.rawValue)") }
                if kc == 144 || kc == 145 {   // phím độ sáng dạng keycode
                    DispatchQueue.main.async { AppDelegate.shared.step(kc == 144 ? 1 : -1, source: "tapkey") }
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }
            if let ns = NSEvent(cgEvent: event) { dlog("systemDefined subtype=\(ns.subtype.rawValue) data1=\(String(ns.data1, radix: 16))") }
            guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return Unmanaged.passUnretained(event) }
            let code = (ns.data1 & 0xFFFF0000) >> 16
            let isDown = ((ns.data1 & 0xFF00) >> 8) == 0x0A
            guard code == 2 || code == 3 else { return Unmanaged.passUnretained(event) } // 2 = up, 3 = down
            if isDown { DispatchQueue.main.async { AppDelegate.shared.step(code == 2 ? 1 : -1, source: "tap") } }
            return nil
        }, userInfo: nil) else { return }
        dlog("tap created OK")
        mediaKeyTap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        mediaTapActive = true
    }

    @objc func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
        // Thử lại vài lần trong lúc anh bật quyền
        for s in [3.0, 6, 10, 15, 25, 40, 60] {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { self.installMediaKeyTap() }
        }
    }

    @objc func requestInputMonitoring() {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    private var lastStep = (time: 0.0, dir: 0, source: "")

    /// Mỗi bước = 1/16 (giống Mac)
    func step(_ dir: Int, source: String = "") {
        // Một lần bấm có thể tới từ 2 đường (HID + hệ thống) -> chỉ tính 1 lần
        let now = ProcessInfo.processInfo.systemUptime
        if source != lastStep.source && dir == lastStep.dir && now - lastStep.time < 0.08 { return }
        lastStep = (now, dir, source)
        dlog("step \(dir) from \(source)")
        for d in displays { d.set(((d.value * 16).rounded() + Double(dir)) / 16) }
        HUD.shared.show(displays.first?.value ?? 0)
    }
}

var mediaKeyTap: CFMachPort?

// MARK: - Đọc trực tiếp tín hiệu bàn phím (HID) — cần quyền "Giám sát đầu vào"

final class HIDWatcher {
    private var manager: IOHIDManager?
    private(set) var opened = false
    private var loggedAccess = false

    func start() {
        let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        if !loggedAccess { dlog("HID access=\(access.rawValue)"); loggedAccess = true }
        if access != kIOHIDAccessTypeGranted {
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)   // hiện hộp thoại xin quyền (1 lần)
            return
        }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [[String: Int]] = [
            ["DeviceUsagePage": 0x0C, "DeviceUsage": 0x01],   // Consumer Control (phím đa phương tiện)
            ["DeviceUsagePage": 0x01, "DeviceUsage": 0x06],   // Keyboard
        ]
        IOHIDManagerSetDeviceMatchingMultiple(m, match as CFArray)
        IOHIDManagerRegisterInputValueCallback(m, { _, _, _, value in
            let el = IOHIDValueGetElement(value)
            let page = IOHIDElementGetUsagePage(el), usage = IOHIDElementGetUsage(el)
            let v = IOHIDValueGetIntegerValue(value)
            guard v != 0 else { return }
            let isFRow = page == 0x07 && ((0x3A...0x45).contains(usage) || (0x68...0x73).contains(usage))
            if page != 0x07 && page != 0x09 && page != 0x01 || isFRow {
                dlog("HID page=0x\(String(page, radix: 16)) usage=0x\(String(usage, radix: 16)) v=\(v)")
            }
            var dir = 0
            if page == 0x0C && usage == 0x6F { dir = 1 }          // Brightness Up
            if page == 0x0C && usage == 0x70 { dir = -1 }         // Brightness Down
            if page == 0xFF && usage == 0x08 { dir = 1 }          // Apple vendor brightness (một số bàn phím)
            if page == 0xFF && usage == 0x09 { dir = -1 }
            if page == 0x07 && AppDelegate.shared.fKeysEnabled {
                if usage == 0x3B { dir = 1 }                      // F2
                if usage == 0x3A { dir = -1 }                     // F1
            }
            if dir != 0 { DispatchQueue.main.async { AppDelegate.shared.step(dir, source: "hid") } }
        }, nil)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let r = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        dlog("HID open result=\(r)")
        manager = m
        opened = (r == kIOReturnSuccess)
    }
}

// Log chẩn đoán chỉ bật khi: defaults write local.light.brightness debug -bool true
func dlog(_ msg: String) {
    guard UserDefaults.standard.bool(forKey: "debug") else { return }
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Light.log")
    let line = "\(Date()) \(msg)\n"
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}

// MARK: - Bảng hiển thị độ sáng giữa màn hình

final class SegmentBar: NSView {
    var level: Double = 0 { didSet { needsDisplay = true } }
    // Một thanh liền bo tròn hai đầu, chia 16 ô bằng khe mảnh — giống thanh âm lượng của macOS
    override func draw(_ r: NSRect) {
        let n = 16, gap: CGFloat = 1, h = bounds.height
        let w = (bounds.width - gap * CGFloat(n - 1)) / CGFloat(n)
        let filled = Int((level * 16).rounded())
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: h / 2, yRadius: h / 2).addClip()
        for i in 0..<n {
            (i < filled ? NSColor.white : NSColor.white.withAlphaComponent(0.25)).setFill()
            let seg = NSRect(x: CGFloat(i) * (w + gap), y: 0, width: w, height: h)
            NSBezierPath(roundedRect: seg, xRadius: 0.5, yRadius: 0.5).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// Bảng độ sáng kiểu Liquid Glass: viên thuốc kính ở góc trên bên phải, giống bảng âm lượng của macOS
final class HUD {
    static let shared = HUD()
    static let size = NSSize(width: 307, height: 66)   // đo từ bảng âm lượng của macOS
    private var panel: NSPanel!
    private let bar = SegmentBar(frame: NSRect(x: 62, y: 31, width: 215, height: 4))
    private var hideWork: DispatchWorkItem?

    private init() {
        let S = HUD.size
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: S),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let content = NSView(frame: NSRect(origin: .zero, size: S))
        let cfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        let icon = NSImageView(image: NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)!
            .withSymbolConfiguration(cfg)!)
        icon.frame = NSRect(x: 16, y: 17, width: 32, height: 32)
        icon.contentTintColor = .white
        content.addSubview(icon)
        content.addSubview(bar)

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: content.frame)
            glass.cornerRadius = S.height / 2
            glass.style = .regular
            glass.tintColor = NSColor.black.withAlphaComponent(0.25)
            glass.contentView = content
            panel.contentView = glass
        } else {
            let fx = NSVisualEffectView(frame: content.frame)
            fx.material = .hudWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = S.height / 2
            fx.layer?.masksToBounds = true
            fx.addSubview(content)
            panel.contentView = fx
        }
    }

    func show(_ level: Double) {
        bar.level = level
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
        let f = screen.frame
        let S = HUD.size
        // cách mép phải 25,5 và mép trên 40 — giống bảng âm lượng của macOS
        let target = NSPoint(x: f.maxX - 25.5 - S.width, y: f.maxY - 40 - S.height)
        hideWork?.cancel()
        if !panel.isVisible || panel.alphaValue < 0.05 {
            // trượt nhẹ xuống và hiện dần, như bảng của hệ thống
            panel.setFrameOrigin(NSPoint(x: target.x, y: target.y + 10))
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrameOrigin(target)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.setFrameOrigin(target)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }

        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                self.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                if (self?.panel.alphaValue ?? 1) < 0.05 { self?.panel.orderOut(nil) }
            })
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }
}

// MARK: - Cửa sổ Giới thiệu

final class PillView: NSView {
    init(symbol: String, text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))!)
        icon.contentTintColor = .secondaryLabelColor
        let row = NSStackView(views: [icon, label])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 4, left: 12, bottom: 4, right: 12)
        super.init(frame: .zero)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        NSColor.labelColor.withAlphaComponent(0.07).setFill(); p.fill()
        NSColor.labelColor.withAlphaComponent(0.12).setStroke(); p.lineWidth = 1; p.stroke()
    }
}

final class AboutBackground: NSView {
    override func draw(_ r: NSRect) { NSColor.windowBackgroundColor.setFill(); bounds.fill() }
}

enum AboutWindow {
    static var window: NSWindow?

    static func makeView() -> NSView {
        func label(_ t: String, _ f: NSFont, _ c: NSColor = .labelColor, kern: CGFloat = 0) -> NSTextField {
            let l = NSTextField(labelWithAttributedString: NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: c, .kern: kern]))
            l.alignment = .center
            return l
        }
        let icon = NSImageView(image: Bundle.main.path(forResource: "AppIcon", ofType: "icns").flatMap { NSImage(contentsOfFile: $0) }
                               ?? NSImage(named: NSImage.applicationIconName)!)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 128).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 128).isActive = true

        let name = label("Light", .systemFont(ofSize: 28, weight: .bold))
        let ver = label("Phiên bản \(AppDelegate.version)", .systemFont(ofSize: 13), .secondaryLabelColor)
        let by = label("DESIGN BY", .systemFont(ofSize: 11, weight: .medium), .secondaryLabelColor, kern: 3)
        let sig = label("Tran Nhat Tan", NSFont(name: "SnellRoundhand-Bold", size: 36) ?? .systemFont(ofSize: 30))

        let row1 = NSStackView(views: [PillView(symbol: "lock", text: "Không ghi phím"),
                                       PillView(symbol: "sun.max", text: "Sáng phần cứng")])
        row1.spacing = 8
        let row2 = NSStackView(views: [PillView(symbol: "wifi.slash", text: "Không dùng mạng")])
        let foot = label("Light™ · © 2026", .systemFont(ofSize: 12), .secondaryLabelColor)

        let stack = NSStackView(views: [icon, name, ver, by, sig, row1, row2, foot])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.setCustomSpacing(14, after: icon)
        stack.setCustomSpacing(26, after: ver)
        stack.setCustomSpacing(2, after: by)
        stack.setCustomSpacing(20, after: sig)
        stack.setCustomSpacing(8, after: row1)
        stack.setCustomSpacing(18, after: row2)

        let bg = AboutBackground(frame: NSRect(x: 0, y: 0, width: 340, height: 420))
        stack.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: bg.centerXAnchor),
                                     stack.centerYAnchor.constraint(equalTo: bg.centerYAnchor, constant: 0)])
        return bg
    }

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 420),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.contentView = makeView()
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Xuất ảnh cửa sổ Giới thiệu (dùng cho trang GitHub): Light --export-about out.png
    static func export(to path: String) {
        let v = makeView()
        v.appearance = NSAppearance(named: .darkAqua)
        let win = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = v
        v.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 680, pixelsHigh: 840, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = v.bounds.size
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}

let app = NSApplication.shared
if let i = CommandLine.arguments.firstIndex(of: "--export-about"), i + 1 < CommandLine.arguments.count {
    AboutWindow.export(to: CommandLine.arguments[i + 1])
    exit(0)
}
// Xem thử bảng độ sáng: Light --demo-hud
if CommandLine.arguments.contains("--demo-hud") {
    app.setActivationPolicy(.accessory)
    var lv = 0.25
    Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { t in
        HUD.shared.show(lv); lv += 1.0 / 16
        if lv > 0.7 { t.invalidate(); DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) } }
    }
    app.run()
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

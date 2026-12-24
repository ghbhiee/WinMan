import Carbon
import Cocoa
import Combine

// WinMan retains its existing Dock tap. A remote session owns the keyboard only
// while the Screen Sharing window is frontmost and the focus check is fresh.
final class RemoteKeyboard: ObservableObject {
    static let shared = RemoteKeyboard()
    private let diag = RemoteDiagnostics()
    private let deliver: (CGEvent, pid_t) -> Void

    init(deliver: @escaping (CGEvent, pid_t) -> Void = { $0.postToPid($1) }) {
        self.deliver = deliver
    }
    @Published private(set) var state = "IDLE"
    @Published private(set) var summary = ""
    @Published private(set) var localResult = ""
    @Published var enabled = UserDefaults.standard.object(forKey: "RemoteKeyboardEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "RemoteKeyboardEnabled")
            timeoutStopped = false
            refresh()
        }
    }
    @Published var capsAsSpace = UserDefaults.standard.object(forKey: "RemoteCapsAsSpace") as? Bool ?? true {
        didSet {
            capsPress = CapsPress()
            UserDefaults.standard.set(capsAsSpace, forKey: "RemoteCapsAsSpace")
        }
    }
    @Published var alternate = UserDefaults.standard.bool(forKey: "RemoteAlternate") {
        didSet { UserDefaults.standard.set(alternate, forKey: "RemoteAlternate") }
    }
    private var timer: Timer?
    var onTakeover: (() -> Void)?
    var active: Bool { state == "ACTIVE" }
    var ownsKeyboard: Bool {
        guard let p = pid, enabled, !timeoutStopped, ProcessInfo.processInfo.systemUptime < expires else {
            return false
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == p && !IsSecureEventInputEnabled()
    }
    var status: String {
        switch state {
        case "ACTIVE": return tr("正在转发键盘", "Forwarding keyboard")
        case "PAUSED": return tr("转发已关闭", "Forwarding off")
        case "WINDOWED": return tr("等待进入全屏", "Waiting for full screen")
        case "TAP_DISABLED": return tr("监听已暂停，请恢复", "Tap stopped — resume to retry")
        case "AX_DENIED": return tr("需要辅助功能权限", "Accessibility permission required")
        case "TAP_FAILED": return tr("请检查输入监控权限", "Check Input Monitoring permission")
        case "KEYBOARD_CONTROL_OFF", "MENU_DISABLED", "MENU_UNAVAILABLE":
            return tr("请检查远程键盘控制菜单", "Check remote keyboard control")
        case "SECURE_INPUT": return tr("安全输入已暂停转发", "Secure input suspended forwarding")
        case "STANDALONE": return tr("独立版正在运行，已让出键盘", "Standalone RemoteKeyPass is running")
        default: return tr("等待全屏控制会话", "Waiting for full-screen control")
        }
    }

    func start() {
        guard timer == nil else { return }
        diag.record("WINMAN_START")
        refresh()
        let t = Timer(timeInterval: 0.22, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        releaseHeld()
        removeTaps()
        diag.record("WINMAN_STOP")
        diag.queue.sync {}
    }
    func resume() {
        timeoutStopped = false
        refresh()
    }
    func openLog() { NSWorkspace.shared.open(diag.file) }
    private var standaloneRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "local.hongbo.RemoteKeyPass").isEmpty
    }
    private var reason = "IDLE"
    private let bundle = "com.apple.ScreenSharing"
    private let marker: Int64 = 0x52_4b50_5353
    private func attr(_ obj: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(obj, key as CFString, &v) == .success else { return nil }
        return v
    }
    private func element(_ obj: AXUIElement, _ key: String) -> AXUIElement? {
        guard let v = attr(obj, key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    private func children(_ obj: AXUIElement) -> [AXUIElement] {
        attr(obj, "AXChildren") as? [AXUIElement] ?? []
    }
    private func hasSession(_ app: AXUIElement) -> Bool {
        reason = "MENU_UNAVAILABLE"
        guard let bar = element(app, "AXMenuBar") else { return false }
        for item in children(bar) where ["View", "显示"].contains(attr(item, "AXTitle") as? String ?? "") {
            guard let menu = children(item).first else { return false }
            for row in children(menu)
            where ["Keyboard Controls Remote Device", "键盘控制远程设备"].contains(attr(row, "AXTitle") as? String ?? "") {
                guard attr(row, "AXEnabled") as? Bool == true else {
                    reason = "MENU_DISABLED"
                    return false
                }
                guard !(attr(row, "AXMenuItemMarkChar") as? String ?? "").isEmpty else {
                    reason = "KEYBOARD_CONTROL_OFF"
                    return false
                }
                return true
            }
        }
        return false
    }
    private func target() -> pid_t? {
        reason = "IDLE"
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundle else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.08)
        guard let w = element(ax, "AXFocusedWindow") else {
            reason = "NO_FOCUS"
            return nil
        }
        guard attr(w, "AXFullScreen") as? Bool == true else {
            reason = "WINDOWED"
            return nil
        }
        guard attr(w, "AXModal") as? Bool != true else {
            reason = "MODAL"
            return nil
        }
        guard !IsSecureEventInputEnabled() else {
            reason = "SECURE_INPUT"
            return nil
        }
        guard hasSession(ax) else { return nil }
        reason = "ACTIVE"
        return app.processIdentifier
    }
    private var tapSource: CFRunLoopSource?
    private var tap: CFMachPort?
    private var pid: pid_t?
    private var expires = 0.0

    private var capsPress = CapsPress()
    private var rightHeld = false
    private var modifierTap: CFMachPort?
    private var modifierSource: CFRunLoopSource?
    private var inputBefore: String?
    private var capsResult = tr("尚未检测", "No sample")
    private var lastSwitch = 0
    private func localInput() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
    private func sendSwitch(to p: pid_t) {
        let steps = switchSequence(shift: alternate)
        let events = steps.compactMap { $0.make() }
        guard events.count == steps.count else {
            diag.record("CAPS_BUILD_FAILED")
            return
        }
        diag.switches += 1
        diag.caps += 1
        lastSwitch += 1
        let sequence = lastSwitch
        let before = inputBefore
        capsResult = tr("检测中", "Checking")
        for event in events { send(event, p) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in
            guard sequence == lastSwitch else { return }
            guard pid == p, let before = before, let after = localInput() else {
                capsResult = tr("未能确认", "Unknown")
                return
            }
            capsResult = before == after ? tr("未变化", "Unchanged") : tr("已变化", "Changed")
            diag.record(before == after ? "CAPS_LOCAL_UNCHANGED" : "CAPS_LOCAL_CHANGED", force: true)
            inputBefore = after
        }
    }
    func special(_ event: CGEvent, _ type: CGEventType, _ p: pid_t) -> Bool {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if code == 54, let copy = event.copy() {
            let flags = event.flags
            let down =
                type == .keyDown
                || (type == .flagsChanged && flags.contains(.maskCommand)
                    && ((flags.rawValue & 0x10) != 0 || (flags.rawValue & 0x08) == 0))
            if !rightHeld && !down { return false }
            rightHeld = down
            if capsAsSpace { copy.flags.remove(.maskAlphaShift) }
            diag.right += 1
            send(copy, p)
            return true
        }
        if code == 57 && capsAsSpace {
            diag.capsEvents += 1
            if capsPress.consume(
                type, now: ProcessInfo.processInfo.systemUptime,
                repeatKey: type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            {
                sendSwitch(to: p)
            }
            return true
        }
        return false
    }
    private func earlyModifiers(
        _ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ ref: UnsafeMutableRawPointer?
    ) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            diag.record("MODIFIER_SESSION_FALLBACK")
            return pass
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        guard code == 54 || code == 57, event.getIntegerValueField(.eventSourceUserData) != marker,
            let p = pid, ownsKeyboard, special(event, type, p)
        else { return pass }
        diag.received += 1
        return nil
    }
    private(set) var timeoutStopped = false
    // Only retain currently held key codes to pair key-up events with their destination.
    private var held = Set<Int64>()
    private func send(_ event: CGEvent, _ p: pid_t) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        diag.posted += 1
        deliver(event, p)
    }
    private func releaseHeld() {
        if let p = pid, rightHeld, let up = CGEvent(keyboardEventSource: nil, virtualKey: 54, keyDown: false) {
            up.type = .flagsChanged
            up.flags = []
            send(up, p)
        }
        rightHeld = false
        if let p = pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == p {
            for key in held {
                if let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: false) {
                    up.flags = []
                    send(up, p)
                }
            }
        }
        held.removeAll()
        pid = nil
    }
    static func isEmergencyStop(_ type: CGEventType, _ key: Int64, _ flags: CGEventFlags) -> Bool {
        type == .keyDown && key == 53 && flags.contains([.maskControl, .maskAlternate])
    }

    private func callback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ ref: UnsafeMutableRawPointer?)
        -> Unmanaged<CGEvent>?
    {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            diag.record(type == .tapDisabledByTimeout ? "SYSTEM_TIMEOUT" : "SYSTEM_DISABLED")
            timeoutStopped = true
            releaseHeld()
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == marker { return pass }
        diag.received += 1
        let key = event.getIntegerValueField(.keyboardEventKeycode)

        guard let p = pid, ownsKeyboard
        else {
            diag.bypassed += 1
            return pass
        }
        if Self.isEmergencyStop(type, key, event.flags) {
            releaseHeld()
            DispatchQueue.main.async { [weak self] in self?.enabled = false }
            return nil
        }
        if special(event, type, p) { return nil }
        if type == .flagsChanged { return pass }
        guard let copy = event.copy() else { return pass }
        if type == .keyUp && !held.contains(key) { return pass }
        if type == .keyDown { held.insert(key) } else { held.remove(key) }
        if capsAsSpace { copy.flags.remove(.maskAlphaShift) }
        if type == .keyDown && key == 49 && copy.flags.contains(.maskControl) { diag.switches += 1 }
        if alternate && key == 49
            && copy.flags.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]) == .maskControl
        {
            copy.flags.insert(.maskShift)
        }
        send(copy, p)
        return nil
    }
    private func refresh() {
        var next: pid_t?
        if !enabled || timeoutStopped {
            reason = timeoutStopped ? "TAP_DISABLED" : "PAUSED"
        } else if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != bundle {
            reason = "IDLE"
        } else if standaloneRunning {
            reason = "STANDALONE"
        } else if !AXIsProcessTrusted() {
            reason = "AX_DENIED"
        } else if let p = target() {
            if tap == nil {
                let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) {
                    $0 | (1 << $1.rawValue)
                }
                tap = CGEvent.tapCreate(
                    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: mask, callback: { RemoteKeyboard.shared.callback($0, $1, $2, $3) },
                    userInfo: nil)
                if let t = tap {
                    let source = CFMachPortCreateRunLoopSource(nil, t, 0)
                    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                    tapSource = source
                    modifierTap = CGEvent.tapCreate(
                        tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                        eventsOfInterest: 1 << CGEventType.flagsChanged.rawValue,
                        callback: { RemoteKeyboard.shared.earlyModifiers($0, $1, $2, $3) }, userInfo: nil)
                    if let mt = modifierTap {
                        modifierSource = CFMachPortCreateRunLoopSource(nil, mt, 0)
                        CFRunLoopAddSource(CFRunLoopGetMain(), modifierSource, .commonModes)
                        diag.record("MODIFIER_HID")
                    } else {
                        diag.record("MODIFIER_SESSION_FALLBACK")
                    }
                }
            }
            if tap == nil { reason = "TAP_FAILED" } else { next = p }
        }
        if next != pid {
            if next != nil {
                diag.sessions += 1
                onTakeover?()
            }
            releaseHeld()
            capsPress = CapsPress()
            inputBefore = nil
            pid = next
        }
        if next == nil { removeTaps() }
        if next != nil { inputBefore = localInput() }
        expires = ProcessInfo.processInfo.systemUptime + 0.45
        diag.record(reason)
        if state != reason { state = reason; WinTrace.record("remote.state","state=\(reason)") }
        let counts = tr(
            "接管 \(diag.sessions) 次 · Caps \(diag.caps) 次 · 右 ⌘ 事件 \(diag.right) 次",
            "Sessions \(diag.sessions) · Caps \(diag.caps) · Right ⌘ events \(diag.right)")
        if summary != counts { summary = counts }
        if localResult != capsResult { localResult = capsResult }
    }
    private func removeTaps() {
        if let t = tap {
            if let source = tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(t)
            if let ms = modifierSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), ms, .commonModes) }
            if let mt = modifierTap { CFMachPortInvalidate(mt) }
            modifierSource = nil
            modifierTap = nil
            tapSource = nil
            tap = nil
        }
    }
}

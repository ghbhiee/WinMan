import Cocoa
import SwiftUI

/// Window identity is (bundle, process, CGWindowID), never title or current Z order.
final class SplitDock: ObservableObject {
    typealias Key = SplitPolicy.Key
    private static let defaultsKey = "SplitDockApps"
    @Published var selected = Set(UserDefaults.standard.stringArray(forKey: defaultsKey) ?? ["com.google.Chrome"])
    {
        didSet {
            UserDefaults.standard.set(Array(selected).sorted(), forKey: Self.defaultsKey)
            WinTrace.record("split.settings", "count=\(selected.count)")
            reload()
        }
    }
    @Published private(set) var liveCount = 0
    private(set) var policy = SplitPolicy()
    private var launched: [Int: Key] = [:]
    @Published var groupIcons = Settings.bool("GroupSplitIcons", default: true) {
        didSet { UserDefaults.standard.set(groupIcons, forKey:"GroupSplitIcons") }
    }
    private let grouping = DockGrouping()
    private var lastNewWindow = Date.distantPast
    private var children: [Int: Process] = [:]
    private var pipes: [Int: Pipe] = [:]
    private var retryAfter: [Int: Date] = [:]
    private var lastSeen: [Key] = []
    private var pending: [Key]?
    private var timer: Timer?
    private let scanQueue = DispatchQueue(label: "com.winman.dock.window-scan", qos: .utility)
    private var scanning = false
    private var stopped = false
    private var tick = 0
    weak var delegate: AppDelegate?
    init(_ delegate: AppDelegate) { self.delegate = delegate }

    func start() {
        UserDefaults.standard.removeObject(forKey: "HiddenWindowTiles")
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.scan() }
        scan()
    }
    func stop() {
        stopped = true
        timer?.invalidate()
        for slot in Array(children.keys) { retire(slot) }
    }
    private var allowed: Set<String> {
        selected.intersection(ManagedApps.load()).filter(SplitPolicy.eligible)
    }
    func reload() {
        let keep = allowed
        lastSeen = lastSeen.filter { keep.contains($0.app) }
        apply(lastSeen)
        scan()
    }
    func snapshot() {
        guard let d = delegate else { return }
        let tap = d.eventTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
        let tiles = d.dockMonitor.items.filter { $0.bundleID?.hasPrefix("com.winman.tile.") == true }.count
        WinTrace.record(
            "health",
            "ax=\(AXIsProcessTrusted()) tap=\(tap) dock=\(d.dockMonitor.isAvailable) items=\(d.dockMonitor.items.count) slots=\(policy.slots.count) processes=\(liveCount) dockTiles=\(tiles) preview=\(d.previewPanel?.isVisible == true) pending=\(d.previewPending != nil) remote=\(RemoteKeyboard.shared.state)"
        )
    }
    private func scan() {
        guard !stopped else { return }
        guard AXIsProcessTrusted() else {
            if !children.isEmpty { apply([]) }
            WinTrace.throttled("scan.ax_denied", seconds: 60)
            return
        }
        tick += 1
        if tick % 40 == 1 { snapshot() }
        guard !scanning else {
            WinTrace.throttled("scan.busy", seconds: 30)
            return
        }
        let enabled = allowed
        let monitored = tick % 40 == 1 ? enabled.union(["com.apple.finder", "com.google.Chrome"]) : enabled
        let apps = monitored.sorted().compactMap { id -> NSRunningApplication? in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                !$0.isTerminated && $0.activationPolicy == .regular
            }
        }
        scanning = true
        let heartbeat = tick % 40 == 1
        scanQueue.async { [weak self] in
            let tracker = WindowTracker()
            var result = [Key]()
            for app in apps {
                guard let id = app.bundleIdentifier else { continue }
                let windows = tracker.standardWindowsInStableOrder(for: app)
                let keys = windows.compactMap { w in
                    tracker.windowID(w).map { Key(app: id, pid: app.processIdentifier, window: $0) }
                }
                if heartbeat {
                    WinTrace.record(
                        "windows.snapshot",
                        "app=\(WinTrace.app(id)) count=\(keys.count) minimized=\(windows.filter(tracker.isMinimized).count) hidden=\(app.isHidden)"
                    )
                }
                if enabled.contains(id) { result.append(contentsOf: keys) }
            }
            let keys = result
            DispatchQueue.main.async {
                guard let self, !self.stopped else { return }
                self.scanning = false
                guard self.allowed == enabled else {
                    self.scan()
                    return
                }
                // One transient AX timeout must not destroy every live Dock icon.
                if !Set(self.lastSeen).isSubset(of: Set(keys)) && self.pending != keys {
                    self.pending = keys
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.19) { [weak self] in
                        guard let self, self.pending == keys else { return }
                        self.scan()
                    }
                    WinTrace.throttled(
                        "split.confirm_removal", "before=\(self.lastSeen.count) after=\(keys.count)", seconds: 10)
                    return
                }
                self.pending = nil
                self.lastSeen = keys
                self.apply(keys)
            }
        }
    }
    private func apply(_ keys: [Key]) {
        let old = policy
        policy.update(keys, reserveBlue: allowed.contains(SplitPolicy.chrome))
        let desired = policy.slots
        if old.slots != policy.slots || old.primary != policy.primary {
            WinTrace.record("split.reconcile", "windows=\(keys.count) tiles=\(policy.slots.count)")
        }
        for slot in Array(children.keys) where launched[slot] != desired[slot] {
            retire(slot)
            retryAfter[slot] = nil
        }
        for slot in desired.keys.sorted() {
            guard children[slot] == nil, let key = desired[slot],
                (retryAfter[slot] ?? .distantPast) <= Date()
            else { continue }
            spawn(slot, key)
        }
        if children.count != liveCount { liveCount = children.count }
        if groupIcons, let delegate, !RemoteKeyboard.shared.active, delegate.previewPanel?.isVisible != true {
            grouping.reconcile(slots: desired, dock: delegate.dockMonitor)
        }
    }
    private func spawn(_ slot: Int, _ key: Key) {
        let names = ["Blue", "Orange", "Purple", "Green", "Pink", "Teal"]
        let task = Process()
        task.executableURL = Bundle.main.bundleURL.appendingPathComponent(
            "Contents/Helpers/WinMan \(names[slot]).app/Contents/MacOS/WindowTile")
        task.arguments = [String(slot), key.app]
        task.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        task.standardOutput = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak task] handle in
            let bytes = handle.availableData
            guard !bytes.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                guard let self, let task, self.children[slot] === task, self.launched[slot] == key else {
                    return
                }
                if bytes.contains(2), key.app == SplitPolicy.chrome { self.openChromeWindow() }
                else if bytes.contains(3) { self.closeWindow(key) }
                else { self.activate(key, toggle: false) }
            }
        }
        task.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self, self.children[slot] === process else { return }
                self.retire(slot)
                self.retryAfter[slot] = Date().addingTimeInterval(3)
                WinTrace.record("tile.unexpected_exit", "slot=\(slot) status=\(process.terminationStatus)")
            }
        }
        do {
            try task.run()
            launched[slot] = key
            children[slot] = task
            pipes[slot] = pipe
            WinTrace.record("tile.start", "slot=\(slot) app=\(WinTrace.app(key.app))")
            refreshDock()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            retryAfter[slot] = Date().addingTimeInterval(30)
            WinTrace.record("tile.failed", "slot=\(slot) code=\((error as NSError).code)")
        }
    }
    private func retire(_ slot: Int) {
        launched[slot] = nil
        pipes.removeValue(forKey: slot)?.fileHandleForReading.readabilityHandler = nil
        if let child = children.removeValue(forKey: slot), child.isRunning { child.terminate() }
        liveCount = children.count
        WinTrace.record("tile.stop", "slot=\(slot)")
        if !stopped {
            refreshDock()
            for delay in [0.12, 0.55, 1.1] {
                DispatchQueue.main.asyncAfter(deadline: .now()+delay) { [weak self] in
                    guard let self, !self.stopped, self.children[slot] == nil, self.policy.slots[slot] == nil,
                          let delegate = self.delegate, !RemoteKeyboard.shared.active else { return }
                    self.grouping.clean(slot: slot, dock: delegate.dockMonitor)
                }
            }
        }
    }
    private func refreshDock() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            self?.delegate?.dockMonitor.sync(force: true)
        }
    }
    func key(for id: String?) -> Key? {
        guard let id else { return nil }
        if id.hasPrefix("com.winman.tile."), let slot = Int(id.dropFirst("com.winman.tile.".count)) {
            return policy.slots[slot]
        }
        guard policy.slots.contains(where: { $0.value.app == id && children[$0.key]?.isRunning == true }) else {
            return nil
        }
        return policy.primary[id]
    }
    func click(_ id: String?) -> Bool {
        guard let key = key(for: id) else { return false }
        // Keep AX operations off the synchronous event-tap callback.
        DispatchQueue.main.async { [weak self] in self?.activate(key, toggle: true) }
        return true
    }
    // Press Chrome's own File > New Window command. No global keystroke,
    // profile selection, URL access, or dependency on menu language.
    private func openChromeWindow() {
        guard Date().timeIntervalSince(lastNewWindow) > 0.7 else { return }
        lastNewWindow = Date()
        guard let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: SplitPolicy.chrome)
            .first(where: { !$0.isTerminated }) else {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SplitPolicy.chrome) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
            }
            return
        }
        if WindowCommand.newWindow(in: chrome) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.scan() }
        }
    }
    // The original Dock item belongs to the browser. Its native Quit would
    // terminate every window. Route plain right clicks to this per-window menu.
    func primaryMenuTarget(at point: CGPoint) -> Key? {
        // Cached rectangles can lag Dock animations. Resolve the actual item
        // under the pointer before offering a destructive menu command.
        var hit: AXUIElement?, value: CFTypeRef?, pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success,
              let hit, AXUIElementGetPid(hit,&pid) == .success,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock",
              AXUIElementCopyAttributeValue(hit,kAXURLAttribute as CFString,&value) == .success,
              let url = value as? URL else { return nil }
        return policy.primary.values.first(where: {
            NSRunningApplication(processIdentifier: $0.pid)?.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path
        })
    }
    func showPrimaryMenu(for key: Key, at point: CGPoint) {
        let id = key.app
        DispatchQueue.main.async { [weak self] in
            guard let self, self.policy.primary[id] == key, let screen = NSScreen.screens.first else { return }
            let menu = NSMenu()
            let action = SplitMenuAction { [weak self] tag in
                guard let self, self.policy.primary[id] == key else { return }
                if tag == 0 { self.activate(key, toggle: false) }
                if tag == 1, let app = NSRunningApplication(processIdentifier: key.pid), app.bundleIdentifier == id {
                    WindowCommand.newWindow(in: app)
                }
                if tag == 2 { self.closeWindow(key) }
            }
            for (tag, title) in [tr("显示窗口","Show Window"), tr("新建窗口","New Window"), tr("退出","Quit")].enumerated() {
                if tag == 2 { menu.addItem(.separator()) }
                let item = menu.addItem(withTitle: title, action: #selector(SplitMenuAction.run(_:)), keyEquivalent: "")
                item.tag = tag
                item.target = action
            }
            WinTrace.record("split.primary_menu","app=\(WinTrace.app(id))")
            let selected = withExtendedLifetime(action) {
                menu.popUp(positioning: nil, at: ScreenGeometry.appKitPoint(fromQuartz: point, primaryScreenFrame: screen.frame), in: nil)
            }
            WinTrace.record("split.menu_done","selected=\(selected)")
        }
    }
    private func closeWindow(_ key: Key) {
        guard !stopped, policy.primary[key.app] == key || policy.slots.values.contains(key) else { return }
        guard let tracker = delegate?.windowTracker,
              let app = NSRunningApplication(processIdentifier: key.pid), app.bundleIdentifier == key.app,
              let target = tracker.standardWindowsInStableOrder(for: app).first(where: { tracker.windowID($0) == key.window })
        else { scan(); return }
        let ok = tracker.closeWindow(target)
        WinTrace.record("tile.close_request", "app=\(WinTrace.app(key.app)) ok=\(ok)")
        if !ok { NSSound.beep() }
        DispatchQueue.main.asyncAfter(deadline: .now()+0.18) { [weak self] in self?.scan() }
    }
    private func activate(_ key: Key, toggle: Bool) {
        guard let d = delegate, let app = NSRunningApplication(processIdentifier: key.pid),
            app.bundleIdentifier == key.app, !app.isTerminated
        else { return }
        let tracker = d.windowTracker
        guard
            let w = tracker.standardWindowsInStableOrder(for: app).first(where: {
                tracker.windowID($0) == key.window
            })
        else {
            WinTrace.record("split.stale", "app=\(WinTrace.app(key.app))")
            scan()
            return
        }
        let minimize =
            toggle && d.isToggleEnabled && app.isActive && !app.isHidden && tracker.isFocused(w, in: app)
            && !tracker.isMinimized(w) && !tracker.isFullscreen(w)
        tracker.setLastActiveWindow(w, for: app)
        tracker.suppressFocusTracking(for: app)
        let ok = minimize ? tracker.minimizeWindow(w) : tracker.focusWindow(w, app: app)
        WinTrace.record(
            "split.click",
            "app=\(WinTrace.app(key.app)) primary=\(key == policy.primary[key.app]) minimize=\(minimize) ok=\(ok)")
        d.suppressPreviewAfterAction(for: 1)
    }
}

private final class SplitMenuAction: NSObject {
    let performAction: (Int) -> Void
    init(_ action: @escaping (Int) -> Void) { performAction = action }
    @objc func run(_ sender: NSMenuItem) { performAction(sender.tag) }
}

struct SplitMenu: View {
    @ObservedObject var split: SplitDock
    var body: some View {
        Menu {
            ForEach(ManagedApps.load().filter(SplitPolicy.eligible), id: \.self) { id in
                Toggle(
                    ManagedApps.displayName(for: id),
                    isOn: Binding(
                        get: { split.selected.contains(id) },
                        set: { if $0 { split.selected.insert(id) } else { split.selected.remove(id) } }
                    ))
            }
            Divider()
            Toggle(tr("空闲时自动归组", "Group icons when idle"), isOn: $split.groupIcons)
            Text(tr("额外图标 · \(split.liveCount) / 6", "Extra icons · \(split.liveCount) / 6"))
            Text(tr("在设置中添加应用，Finder 保持单图标", "Add apps in Settings. Finder stays grouped."))
        } label: {
            Label(tr("拆分 Dock 图标", "Split Dock Icons"), systemImage: "square.stack.3d.up")
        }
    }
}


// Resolve the app's own command instead of sending ⌘N to the frontmost app.
// A generic ⌘N may create a document or a folder, so require a window command.
enum WindowCommand {
    @discardableResult
    static func newWindow(in app: NSRunningApplication) -> Bool {
        guard !app.isTerminated else { return false }
        func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            AXUIElementCopyAttributeValue(e, key as CFString, &result)
            return result
        }
        func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, "AXChildren") as? [AXUIElement] ?? [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        let known = ["com.apple.finder", "com.apple.Safari", SplitPolicy.chrome].contains(app.bundleIdentifier ?? "")
        let titles = ["New Window", "New Finder Window", "新建窗口", "新建访达窗口", "新建 Finder 窗口", "新建視窗", "新增視窗"]
        var success = false
        if let bar = attr(ax,"AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() {
            let menus = children(bar as! AXUIElement)
            for top in menus.dropFirst(2).prefix(2) {
                guard let menu = children(top).first else { continue }
                let commands = children(menu)
                let target = commands.first(where: { titles.contains(attr($0,"AXTitle") as? String ?? "") })
                    ?? (known ? commands.first(where: {
                        (attr($0,"AXMenuItemCmdChar") as? String)?.uppercased() == "N"
                            && attr($0,"AXMenuItemCmdModifiers") as? Int == 0
                    }) : nil)
                if let target {
                    success = AXUIElementPerformAction(target,kAXPressAction as CFString) == .success
                    break
                }
            }
        }
        WinTrace.record("window.new","app=\(WinTrace.app(app.bundleIdentifier)) ok=\(success)")
        if !success { NSSound.beep() }
        return success
    }
}

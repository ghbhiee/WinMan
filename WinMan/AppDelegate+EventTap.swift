import Cocoa
import CoreGraphics
import ApplicationServices

// Event tap lifecycle plus left/right click handling. The tap runs on the main
// run loop; every handler here executes on the main thread.
extension AppDelegate {

    // MARK: - Event tap

    func setupEventTap() {
        eventTapRetryWorkItem?.cancel()
        eventTapRetryWorkItem = nil

        if let source = eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            eventTapSource = nil
        }
        if let tap = eventTap {
            CFMachPortInvalidate(tap)
            eventTap = nil
        }

        guard AXIsProcessTrusted() else {
            scheduleEventTapRetry()
            return
        }

        let eventMask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .tailAppendEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                let delegate = Unmanaged<AppDelegate>.fromOpaque(refcon!).takeUnretainedValue()
                return AppDelegate.eventTapCallback(proxy: proxy, type: type, event: event, delegate: delegate)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            WinManLog.app.error("Failed to create event tap")
            WinTrace.throttled("tap.create.failed",seconds:30)
            scheduleEventTapRetry()
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        WinTrace.record("tap.ready")
        self.eventTap = tap
        self.eventTapSource = source
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func scheduleEventTapRetry() {
        eventTapRetryWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.setupEventTap()
        }
        eventTapRetryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: workItem)
    }

    static func eventTapCallback(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent?,
        delegate: AppDelegate
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            delegate.pendingSplitMenu = nil
            delegate.swallowFillMouseUp = false
            WinTrace.record("tap.disabled","timeout=\(type == .tapDisabledByTimeout)")
            if let tap = delegate.eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if !CGEvent.tapIsEnabled(tap: tap) {
                    DispatchQueue.main.async { delegate.setupEventTap() }
                }
            }
            return nil
        }

        guard let event = event else { return nil }
        let location = event.location

        switch type {
        case .mouseMoved:
            if delegate.isPreviewEnabled {
                AppDelegate.handleMouseMoved(location: location, delegate: delegate)
            }
        case .rightMouseDown:
            delegate.pendingSplitMenu = nil
            AppDelegate.handleRightClick(location: location, delegate: delegate)
            if event.flags.intersection([.maskControl,.maskAlternate,.maskCommand,.maskShift]).isEmpty,
               !RemoteKeyboard.shared.ownsKeyboard,
               delegate.splitDock.liveCount > 0,
               delegate.dockMonitor.items.contains(where: { $0.rect.insetBy(dx: -60,dy: -60).contains(location) }),
               let key = delegate.splitDock.primaryMenuTarget(at: location) {
                delegate.pendingSplitMenu = (key,location)
                return nil
            }
        case .rightMouseUp:
            if let (key,origin) = delegate.pendingSplitMenu {
                delegate.pendingSplitMenu = nil
                if hypot(origin.x-location.x,origin.y-location.y) <= 12 {
                    delegate.splitDock.showPrimaryMenu(for: key, at: location)
                }
                return nil
            }
        case .leftMouseUp:
            if delegate.swallowFillMouseUp {
                delegate.swallowFillMouseUp = false
                return nil
            }
        case .leftMouseDown:
            delegate.swallowFillMouseUp = false
            if event.getIntegerValueField(.mouseEventClickState) == 2,
               event.flags.intersection([.maskControl,.maskAlternate,.maskCommand,.maskShift]) == .maskAlternate,
               !RemoteKeyboard.shared.ownsKeyboard, delegate.fillTitleBar(at: location) {
                delegate.swallowFillMouseUp = true
                return nil
            }
            delegate.clickGeneration &+= 1
            if delegate.isToggleEnabled || delegate.splitDock.liveCount > 0 {
                let suppress = AppDelegate.handleClick(location: location, delegate: delegate)
                if suppress { return nil }
            }
            delegate.rememberFrontmostWindowAfterUserClick()
        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 && delegate.swallowedKeyCodes.contains(code) { return nil }
            // Let the session tap deliver Option-Tab and number keys to Screen Sharing.
            if RemoteKeyboard.shared.ownsKeyboard { break }
            if AppDelegate.handlePreviewKeyDown(event: event, delegate: delegate) {
                delegate.swallowedKeyCodes.insert(event.getIntegerValueField(.keyboardEventKeycode))
                return nil
            }
            if AppDelegate.handleSwitcherKeyDown(event: event, delegate: delegate) {
                delegate.swallowedKeyCodes.insert(event.getIntegerValueField(.keyboardEventKeycode))
                return nil
            }
        case .keyUp:
            // Complete the swallow: an app must not receive a key-up for a
            // key-down it never saw.
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if delegate.swallowedKeyCodes.remove(code) != nil {
                return nil
            }
        case .flagsChanged:
            // Releasing Option while the switcher is open commits the selection.
            if delegate.windowSwitcher.isActive, !event.flags.contains(.maskAlternate) {
                delegate.windowSwitcher.commit()
            }
        default:
            break
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Option-Tab switcher keys

    private static let tabKeyCode: Int64 = 48
    private static let escapeKeyCode: Int64 = 53

    /// Virtual key codes of the digit keys (main row and keypad) → 1…9.
    private static let digitKeyCodes: [Int64: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9,
    ]

    /// While a preview row is open: Escape closes it, and a plain digit picks
    /// that card. Both are swallowed, so the frontmost app never sees the
    /// keystroke and its cursor/state stay untouched.
    static func handlePreviewKeyDown(event: CGEvent, delegate: AppDelegate) -> Bool {
        guard delegate.previewPanel?.isVisible == true,
              !delegate.windowSwitcher.isActive else { return false }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if keyCode == escapeKeyCode {
            delegate.suppressPreviewAfterAction(for: 1.0)
            return true
        }
        let plain = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
        if plain, !event.flags.contains(.maskShift), event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
           keyCode == 1 || (keyCode == 0 && (1...4).contains(delegate.previewItems.count)) {
            let arrange = keyCode == 0
            DispatchQueue.main.async { delegate.performListAction(arrange: arrange) }
            return true
        }
        if plain, let number = digitKeyCodes[keyCode] {
            return delegate.selectPreviewItem(number: number)
        }
        return false
    }

    /// Returns true when the key event belongs to the switcher and must be
    /// swallowed instead of reaching the frontmost app.
    static func handleSwitcherKeyDown(event: CGEvent, delegate: AppDelegate) -> Bool {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let reversed = event.flags.contains(.maskShift)

        if delegate.windowSwitcher.isActive {
            switch keyCode {
            case tabKeyCode:
                delegate.windowSwitcher.cycle(reversed: reversed)
                return true
            case escapeKeyCode:
                delegate.windowSwitcher.cancel()
                return true
            default:
                return false
            }
        }

        guard delegate.isSwitcherEnabled,
              keyCode == tabKeyCode,
              event.flags.contains(.maskAlternate),
              !event.flags.contains(.maskCommand),
              !event.flags.contains(.maskControl) else { return false }

        delegate.windowSwitcher.begin(reversed: reversed)
        return delegate.windowSwitcher.isActive
    }

    // MARK: - Click handling

    static func handleClick(location: CGPoint, delegate: AppDelegate) -> Bool {
        for dockItem in delegate.dockMonitor.items {
            guard dockItem.rect.contains(location) else { continue }
            // Folders, the Trash, and separators keep native Dock behavior.
            guard dockItem.isApplication else { return false }
            guard !delegate.skippedApps.contains(dockItem.name) else { return false }
            if let bundleID = dockItem.bundleID,
               delegate.skippedBundleIDs.contains(bundleID) { return false }
            guard AXIsProcessTrusted() else { return false }

            if delegate.splitDock.click(dockItem.bundleID) { return true }
            guard delegate.isToggleEnabled else { return false }
            let apps = NSWorkspace.shared.runningApplications
            guard let app = apps.first(where: { delegate.matches(app: $0, dockItem: dockItem) }) else {
                WinManLog.app.debug("No running app for: \(dockItem.name, privacy: .public)")
                return false
            }

            let isFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            if delegate.isManaged(app) {
                return handleManagedClick(app: app, isFrontmost: isFrontmost, delegate: delegate)
            }

            let orderedWindows = delegate.windowTracker.windowsInInteractionOrder(for: app)
            let freshWindow = isFrontmost && !app.isHidden
                ? delegate.windowTracker.currentFocusedWindow(for: app)
                : nil
            let window = freshWindow ?? orderedWindows.first
            let windowIsMinimized = window.map { delegate.windowTracker.isMinimized($0) } ?? false

            let action = DockClickPolicy.action(
                isFrontmost: isFrontmost,
                isAppHidden: app.isHidden,
                hasWindow: window != nil,
                windowIsMinimized: windowIsMinimized,
                windowIsFullscreen: window.map { delegate.windowTracker.isFullscreen($0) } ?? false
            )

            WinManLog.app.debug("\(app.localizedName ?? dockItem.name, privacy: .public) frontmost=\(isFrontmost) minimized=\(windowIsMinimized) action=\(String(describing: action), privacy: .public)")

            let handled: Bool
            switch action {
            case .passThrough:
                return false
            case .minimize:
                guard let window else { return false }
                delegate.windowTracker.setLastActiveWindow(window, for: app)
                handled = delegate.windowTracker.minimizeWindow(window)
            case .restore:
                guard let window else { return false }
                handled = delegate.windowTracker.restoreAndRaise(window, app: app)
                if handled {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        if let fresh = delegate.windowTracker.currentFocusedWindow(for: app) {
                            delegate.windowTracker.setLastActiveWindow(fresh, for: app)
                        }
                    }
                }
            }

            guard handled else {
                WinManLog.app.debug("Window operation failed; passing the Dock click through")
                return false
            }

            delegate.suppressPreviewAfterAction(for: 1.0)
            return true
        }
        return false
    }

    /// Single-view mode for allowlisted apps. The toggle target is the window
    /// WinMan last acted on (pinned via focus-tracking suppression), so a
    /// minimize followed by a click always brings back that same window, and
    /// focusing never drags the app's other windows forward.
    private static func handleManagedClick(
        app: NSRunningApplication,
        isFrontmost: Bool,
        delegate: AppDelegate
    ) -> Bool {
        let tracker = delegate.windowTracker
        // Last-active first, then global Z-order; standard windows only.
        let target = tracker.standardWindowsInInteractionOrder(for: app).first

        let action = ManagedClickPolicy.action(
            hasTarget: target != nil,
            targetIsMinimized: target.map(tracker.isMinimized) ?? false,
            targetIsFullscreen: target.map(tracker.isFullscreen) ?? false,
            targetIsFocused: target.map { tracker.isFocused($0, in: app) } ?? false,
            isFrontmost: isFrontmost,
            isAppHidden: app.isHidden
        )

        WinManLog.app.debug("[managed] \(app.localizedName ?? "?", privacy: .public) frontmost=\(isFrontmost) action=\(String(describing: action), privacy: .public)")

        WinTrace.record("dock.managed.action", "app=\(WinTrace.app(app.bundleIdentifier)) target=\(target != nil) action=\(String(describing: action)) frontmost=\(isFrontmost)")
        guard let target, action != .passThrough else { return false }

        // Pin the target before acting so the focus side effects of the action
        // (macOS focusing a sibling after a minimize) cannot replace it.
        tracker.setLastActiveWindow(target, for: app)
        tracker.suppressFocusTracking(for: app)

        let handled: Bool
        switch action {
        case .minimize:
            handled = tracker.minimizeWindow(target)
        case .restore, .focus:
            handled = tracker.focusWindow(target, app: app)
        case .passThrough:
            return false
        }

        WinTrace.record("dock.managed.result", "app=\(WinTrace.app(app.bundleIdentifier)) handled=\(handled)")
        guard handled else {
            WinManLog.app.debug("[managed] window operation failed; passing the Dock click through")
            return false
        }
        delegate.suppressPreviewAfterAction(for: 1.0)
        return true
    }

    func rememberFrontmostWindowAfterUserClick() {
        let sequence = clickGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self, sequence == self.clickGeneration,
                  let app = NSWorkspace.shared.frontmostApplication,
                  let window = self.windowTracker.currentFocusedWindow(for: app) else { return }
            self.windowTracker.setLastActiveWindow(window, for: app)
        }
    }

    // MARK: - Right-click handling

    static func handleRightClick(location: CGPoint, delegate: AppDelegate) {
        guard delegate.dockMonitor.items.contains(where: { $0.rect.contains(location) }) else { return }
        delegate.hoveredDockItem = nil
        // Suppress for 2s so preview doesn't appear over the context menu
        delegate.suppressPreviewAfterAction(for: 2.0)
    }
}

extension AppDelegate {
    private func fillTitleBar(at point: CGPoint) -> Bool {
        guard let primary = NSScreen.screens.first?.frame,
              let screen = NSScreen.screens.first(where: {
                  ScreenGeometry.appKitRect(fromQuartz: $0.frame, primaryScreenFrame: primary).contains(point)
              }) else { return false }
        let area = ScreenGeometry.appKitRect(fromQuartz: screen.visibleFrame, primaryScreenFrame: primary)
        return titleBarFill.handle(point, area: area)
    }
}

final class TitleBarFill {
    private let queue = DispatchQueue(label: "com.winman.fill", qos: .userInitiated)
    private struct Saved {
        let window: AXUIElement
        let before: CGRect
        let filled: CGRect
    }
    private var saved: [CGWindowID:Saved] = [:]

    private func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(e, key as CFString, &value)
        return value
    }
    private func element(_ e: AXUIElement, _ key: String) -> AXUIElement? {
        guard let v = attr(e,key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    private func frame(_ window: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let pos = attr(window,"AXPosition"), let size = attr(window,"AXSize"),
              CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(pos as! AXValue,.cgPoint,&p), AXValueGetValue(size as! AXValue,.cgSize,&s)
        else { return nil }
        return CGRect(origin: p,size: s)
    }
    // Only the second Option-click needs hit testing. Leave interactive controls alone.
    func handle(_ point: CGPoint, area: CGRect) -> Bool {
        let system = AXUIElementCreateSystemWide()
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
              let hit else { return false }
        AXUIElementSetMessagingTimeout(hit, 0.04)
        guard let role = attr(hit,"AXRole") as? String,
              ["AXWindow","AXToolbar","AXGroup","AXStaticText"].contains(role),
              let window = role == "AXWindow" ? hit : element(hit,"AXWindow") else { return false }
        AXUIElementSetMessagingTimeout(window,0.04)
        var id: CGWindowID = 0
        var writable = DarwinBoolean(false)
        guard attr(window,"AXSubrole") as? String == "AXStandardWindow",
              attr(window,"AXFullScreen") as? Bool != true,
              let before = frame(window), before.contains(point),
              _AXUIElementGetWindow(window,&id) == .success,
              AXUIElementIsAttributeSettable(window,kAXSizeAttribute as CFString,&writable) == .success,
              writable.boolValue else { return false }
        var parent = hit
        var toolbar = role == "AXToolbar"
        for _ in 0..<5 where !toolbar && !CFEqual(parent,window) {
            guard let next = element(parent,"AXParent") else { return false }
            AXUIElementSetMessagingTimeout(next,0.04)
            guard let kind = attr(next,"AXRole") as? String,
                  ["AXWindow","AXToolbar","AXGroup","AXSplitGroup"].contains(kind) else { return false }
            toolbar = kind == "AXToolbar"
            parent = next
        }
        guard toolbar || CFEqual(parent,window),
              TitleBarPolicy.allows(role: role,subrole: attr(hit,"AXSubrole") as? String ?? "",
                                    offset: point.y-before.minY, toolbar: toolbar) else { return false }
        queue.async { [id] in self.toggle(window,id:id,area:area) }
        return true
    }

    private func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX-b.minX) <= 2 && abs(a.minY-b.minY) <= 2 &&
        abs(a.width-b.width) <= 2 && abs(a.height-b.height) <= 2
    }
    private func toggle(_ window: AXUIElement, id: CGWindowID, area: CGRect) {
        AXUIElementSetMessagingTimeout(window,0.3)
        guard let before = frame(window), attr(window,"AXFullScreen") as? Bool != true else { return }
        let previous = saved.removeValue(forKey: id)
        let restore = previous.map { CFEqual($0.window,window) && near(before,$0.filled) && $0.before.intersects(area) } ?? false
        let target = restore ? previous!.before : area
        var p = target.origin, s = target.size
        guard let pos = AXValueCreate(.cgPoint,&p), let size = AXValueCreate(.cgSize,&s) else { return }
        func set(_ key: String, _ value: AXValue) {
            AXUIElementSetAttributeValue(window,key as CFString,value)
            Thread.sleep(forTimeInterval: 0.27)
        }
        // Shrink before moving back. Grow only after moving to the screen origin.
        if restore { set(kAXSizeAttribute,size) }
        set(kAXPositionAttribute,pos)
        if !restore { set(kAXSizeAttribute,size) }
        guard let after = frame(window) else { return }
        if !restore && !near(before,after) {
            if saved.count >= 128 { saved.removeValue(forKey: saved.keys.first!) }
            saved[id] = Saved(window: window, before: before, filled: after)
        }
        WinTrace.record("titlebar.fill","restore=\(restore) matched=\(near(after,target)) width=\(Int(after.width)) height=\(Int(after.height))")
    }
}

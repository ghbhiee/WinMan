import Cocoa
import Carbon

/// Dock has no public API for placing a running tile next to another app.
/// Only manipulate a verified WinMan helper, with the pointer and keyboard idle.
final class DockGrouping {
    private var busy = false
    private var retries: [String: Int] = [:]
    private var lastAttempt = Date.distantPast
    private var previousSlots: [Int: SplitPolicy.Key] = [:]
    private static let prefix = "com.winman.tile."
    private static let idleTypes: [CGEventType] = [
        .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown, .flagsChanged
    ]
    private static func idle() -> Bool {
        guard NSEvent.pressedMouseButtons == 0, !IsSecureEventInputEnabled(),
              NSEvent.modifierFlags.intersection([.shift,.control,.option,.command]).isEmpty,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.ScreenSharing",
              (CGSessionCopyCurrentDictionary() as? [String:Any])?[kCGSessionOnConsoleKey as String] as? Bool == true
        else { return false }
        return idleTypes.allSatisfy { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType:$0) > 2.2 }
    }

    private func verifiedTile(_ item: DockItem) -> AXUIElement? {
        guard let url = item.bundleURL, item.bundleID?.hasPrefix(Self.prefix) == true,
              url.deletingLastPathComponent().standardizedFileURL.path ==
                Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").standardizedFileURL.path,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first
        else { return nil }
        var hit: AXUIElement?
        let p = item.rect
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.midX),Float(p.midY),&hit) == .success,
              let hit else { return nil }
        var pid: pid_t = 0
        var value:CFTypeRef?
        guard AXUIElementGetPid(hit,&pid) == .success, pid == dock.processIdentifier,
              AXUIElementCopyAttributeValue(hit,kAXURLAttribute as CFString,&value) == .success,
              (value as? URL)?.standardizedFileURL.path == url.standardizedFileURL.path else { return nil }
        return hit
    }

    func reconcile(slots:[Int:SplitPolicy.Key],dock:DockMonitor) {
        if previousSlots != slots {
            previousSlots = slots
            retries.removeAll()
            dock.sync(force:true)
            return
        }
        guard !busy, dock.isAvailable, Date().timeIntervalSince(lastAttempt) > 5 else { return }
        let items = dock.items.filter(\.isApplication)
        let vertical = (items.map { $0.rect.midX }.max() ?? 0) - (items.map { $0.rect.midX }.min() ?? 0) < 90
        let sorted = items.sorted { vertical ? $0.rect.midY < $1.rect.midY : $0.rect.midX < $1.rect.midX }
        for slot in slots.keys.sorted() {
            guard let owner = slots[slot]?.app else { continue }
            let id = Self.prefix + String(slot)
            let previous = slots.keys.filter { $0 < slot && slots[$0]?.app == owner }.max()
            let before = previous.map { Self.prefix + String($0) } ?? owner
            guard let from = sorted.firstIndex(where:{$0.bundleID == id}),
                  let after = sorted.firstIndex(where:{$0.bundleID == before}), from != after + 1,
                  (retries[id] ?? 0) < 2, Self.idle() else { continue }
            let tile = sorted[from]
            let anchor = sorted[after].rect
            let source = CGPoint(x:tile.rect.midX,y:tile.rect.midY)
            let end = vertical ? CGPoint(x:anchor.midX,y:anchor.maxY) : CGPoint(x:anchor.maxX,y:anchor.midY)
            guard (vertical ? abs(source.x-end.x) : abs(source.y-end.y)) < 12,
                  verifiedTile(tile) != nil else { continue }
            retries[id,default:0] += 1
            drag(tile,from:source,to:end,dock:dock)
            return
        }
        // An inactive helper pinned by a previous drag is no longer a window.
        // Only use the Dock's own Remove from Dock action on our exact bundle.
        for item in sorted {
            guard let id = item.bundleID, id.hasPrefix(Self.prefix),
                  let slot = Int(id.dropFirst(Self.prefix.count)), slots[slot] == nil,
                  NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty,
                  (retries[id] ?? 0) < 2, Self.idle(), let element = verifiedTile(item) else { continue }
            retries[id,default:0] += 1
            removeInactive(element,id:id,dock:dock)
            return
        }
    }

    // Removal must not wait on the 5-second drag throttle or on idle typing.
    // Re-check both the process and AX item before touching a pinned helper.
    func clean(slot: Int, dock: DockMonitor) {
        let id = Self.prefix + String(slot)
        guard !busy, NSEvent.pressedMouseButtons == 0, !IsSecureEventInputEnabled(),
              NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty,
              let item = dock.items.first(where: { $0.bundleID == id }),
              let element = verifiedTile(item) else { return }
        removeInactive(element, id: id, dock: dock)
    }

    private func removeInactive(_ element: AXUIElement,id:String,dock:DockMonitor) {
        lastAttempt = Date()
        busy = true
        func children(_ element:AXUIElement) -> [AXUIElement] {
            var r:CFTypeRef?
            AXUIElementCopyAttributeValue(element,kAXChildrenAttribute as CFString,&r)
            return r as? [AXUIElement] ?? []
        }
        func title(_ element:AXUIElement) -> String {
            var r:CFTypeRef?
            AXUIElementCopyAttributeValue(element,kAXTitleAttribute as CFString,&r)
            return r as? String ?? ""
        }
        DispatchQueue.global(qos:.utility).async {
            AXUIElementSetMessagingTimeout(element,0.4)
            _ = AXUIElementPerformAction(element,kAXShowMenuAction as CFString)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18) { [self] in
            defer { busy = false; dock.sync(force:true) }
            guard let menu = children(element).first else { return }
            let direct = children(menu)
            let options = direct.first { ["Options","选项"].contains(title($0)) }
            let nested = options.flatMap { children($0).first }.map(children) ?? []
            let remove = (direct + nested).first { ["Remove from Dock","从程序坞中移除","从程序坞移除"].contains(title($0)) }
            if let remove, NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty,
               AXUIElementPerformAction(remove,kAXPressAction as CFString) == .success {
                WinTrace.record("dock.group.removed")
            } else {
                _ = AXUIElementPerformAction(menu,kAXCancelAction as CFString)
                WinTrace.record("dock.group.remove_unavailable")
            }
        }
    }

    private func drag(_ tile:DockItem,from:CGPoint,to:CGPoint,dock:DockMonitor) {
        guard let original = CGEvent(source:nil)?.location else { return }
        busy = true
        lastAttempt = Date()
        func post(_ type:CGEventType,_ point:CGPoint) {
            guard let event = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:.left) else { return }
            event.setIntegerValueField(.mouseEventClickState,value:1)
            event.post(tap:.cgSessionEventTap)
        }
        post(.mouseMoved,from)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.10) { [self] in
            guard let current = CGEvent(source:nil)?.location, hypot(current.x-from.x,current.y-from.y)<3,
                  verifiedTile(tile) != nil, NSEvent.pressedMouseButtons == 0 else {
                busy = false
                return
            }
            post(.leftMouseDown,from)
            func step(_ n:Int, _ last:CGPoint) {
                let point = CGEvent(source:nil)?.location ?? last
                let interrupted = hypot(point.x-last.x,point.y-last.y)>4
                if interrupted || n>24 {
                    post(.leftMouseUp,interrupted ? last : to)
                    WinTrace.record("dock.group.drag","interrupted=\(interrupted)")
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.12) {
                        if !interrupted, let p = CGEvent(source:nil)?.location, hypot(p.x-to.x,p.y-to.y)<4 {
                            CGWarpMouseCursorPosition(original)
                        }
                        self.busy = false
                        dock.sync(force:true)
                    }
                    return
                }
                let f = CGFloat(n)/24
                let p = CGPoint(x:from.x+(to.x-from.x)*f,y:from.y+(to.y-from.y)*f)
                post(.leftMouseDragged,p)
                DispatchQueue.main.asyncAfter(deadline:.now()+(n==24 ? 0.18 : 0.016)) { step(n+1,p) }
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.23) { step(1,from) }
        }
    }
}

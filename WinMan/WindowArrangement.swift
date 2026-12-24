import Foundation
import CoreGraphics
#if !ARRANGEMENT_GEOMETRY_ONLY
import AppKit
import ApplicationServices
#endif

enum WindowArrangement {
    /// Frames are in Quartz coordinates, ordered from back to front.
    static func frames(count: Int, in area: CGRect) -> [CGRect] {
        guard count > 0, area.width > 0, area.height > 0 else { return [] }
        guard count <= 4 else { return [] }
        let n = count
        let bounds = CGRect(x: area.midX - area.width * 0.35,
                            y: area.midY - area.height * 0.35,
                            width: area.width * 0.70, height: area.height * 0.70)
        let width = bounds.width * (n == 1 ? 1 : 0.55)
        let height = bounds.height * (n == 1 ? 1 : n == 2 ? 0.64 : n == 3 ? 0.46 : 0.48)
        func frame(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: bounds.minX + (bounds.width - width) * x,
                   y: bounds.minY + (bounds.height - height) * y,
                   width: width, height: height)
        }
        switch n {
        case 1: return [frame(0.5, 0.5)]
        case 2: return [frame(0, 0), frame(1, 1)]
        case 3: return [frame(0, 0.5), frame(1, 0), frame(1, 1)]
        default: return [frame(0, 0.17), frame(1, 0), frame(0, 1), frame(1, 0.83)]
        }
    }

    #if !ARRANGEMENT_GEOMETRY_ONLY
    /// Call from a background queue: accessibility requests can block.
    @discardableResult
    static func arrange(_ windows: [AXUIElement], app: NSRunningApplication,
                        tracker: WindowTracker, area: CGRect) -> Int {
        let eligible = windows.filter { tracker.isStandardWindow($0) && !tracker.isFullscreen($0) }
        let targets = frames(count: eligible.count, in: area)
        guard !targets.isEmpty else { return 0 }
        let activate = {
            if app.isHidden { app.unhide() }
            _ = app.activate(options: [])
        }
        if Thread.isMainThread { activate() } else { DispatchQueue.main.sync(execute: activate) }
        let bounds = targets.dropFirst().reduce(targets[0]) { $0.union($1) }
        func readFrame(_ window: AXUIElement) -> CGRect? {
            var pos: CFTypeRef?, size: CFTypeRef?
            var p = CGPoint.zero, s = CGSize.zero
            guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &pos) == .success,
                  AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
                  let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
                  AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s)
            else { return nil }
            return CGRect(origin: p, size: s)
        }
        func setSize(_ window: AXUIElement, _ size: CGSize) {
            var s = size
            guard let value = AXValueCreate(.cgSize, &s) else { return }
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
        func move(_ window: AXUIElement, _ origin: CGPoint) {
            var p = origin
            guard let value = AXValueCreate(.cgPoint, &p) else { return }
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
        var active: [(AXUIElement, CGRect)] = []
        for (window, frame) in zip(eligible, targets) {
            AXUIElementSetMessagingTimeout(window, 0.25)
            if tracker.isMinimized(window) {
                guard AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, false as CFTypeRef) == .success else { continue }
                // Some applications restore their old size asynchronously.
                Thread.sleep(forTimeInterval: 0.1)
            }
            move(window, frame.origin)
            active.append((window, frame))
        }
        // Safari can finish a position animation by restoring the previous size.
        // Separate the phases for the whole group and verify after settling.
        Thread.sleep(forTimeInterval: 0.28)
        for (window, frame) in active { setSize(window, frame.size) }
        Thread.sleep(forTimeInterval: 0.28)
        var retried = false
        for (window, frame) in active {
            guard let actual = readFrame(window) else { continue }
            if abs(actual.width - frame.width) > 1 || abs(actual.height - frame.height) > 1 {
                setSize(window, frame.size)
                retried = true
            }
        }
        if retried { Thread.sleep(forTimeInterval: 0.28) }
        var arranged = 0
        for (window, frame) in active {
            guard let actual = readFrame(window) else { continue }
            let xRange = actual.width <= bounds.width + 1 ? bounds : area
            let yRange = actual.height <= bounds.height + 1 ? bounds : area
            let origin = CGPoint(x: max(xRange.minX, min(frame.minX, xRange.maxX - actual.width)),
                                 y: max(yRange.minY, min(frame.minY, yRange.maxY - actual.height)))
            if abs(origin.x - actual.minX) > 1 || abs(origin.y - actual.minY) > 1 {
                move(window, origin)
            }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        Thread.sleep(forTimeInterval: 0.28)
        var group = CGRect.null
        for (window, _) in active {
            guard let actual = readFrame(window) else { continue }
            group = group.union(actual)
            if bounds.insetBy(dx: -1, dy: -1).contains(actual) { arranged += 1 }
        }
        if !group.isNull {
            WinTrace.record("arrange.verify", "windows=\(active.count) inside=\(arranged) width=\(Int(group.width)) height=\(Int(group.height)) retry=\(retried)")
        }
        return arranged
    }
    #endif
}

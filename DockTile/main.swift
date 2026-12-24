import AppKit

// This process owns only its own Dock tile. No AX permissions or user content.
// Its private stdout pipe notifies WinMan if a native click bypasses the event tap.
final class Tile: NSObject, NSApplicationDelegate {
    let owner = getppid()
    var ready = false
    var last = -Double.infinity
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.count == 3, owner > 1,
            NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == "com.winman.app",
            let slot = Int(CommandLine.arguments[1]),
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: CommandLine.arguments[2])
        else {
            NSApp.terminate(nil)
            return
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let colors: [NSColor] = [
            .systemBlue, .systemOrange, .systemPurple, .systemGreen, .systemPink, .systemTeal,
        ]
        let shape = slot % colors.count
        let marked = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            icon.draw(in: rect)
            let badge = NSBezierPath(ovalIn: NSRect(x: 147, y: 6, width: 99, height: 99))
            colors[shape].setFill()
            badge.fill()
            NSColor.white.setStroke()
            badge.lineWidth = 7
            badge.stroke()
            NSColor.white.setFill()
            let glyph = NSBezierPath()
            switch shape {
            case 0: glyph.appendOval(in: NSRect(x: 176, y: 35, width: 41, height: 41))
            case 1:
                glyph.move(to: NSPoint(x: 196, y: 84))
                glyph.line(to: NSPoint(x: 224, y: 56))
                glyph.line(to: NSPoint(x: 196, y: 28))
                glyph.line(to: NSPoint(x: 168, y: 56))
                glyph.close()
            case 2: glyph.appendRoundedRect(NSRect(x: 175, y: 34, width: 43, height: 43), xRadius: 6, yRadius: 6)
            case 3:
                glyph.move(to: NSPoint(x: 196, y: 83))
                glyph.line(to: NSPoint(x: 224, y: 35))
                glyph.line(to: NSPoint(x: 168, y: 35))
                glyph.close()
            case 4:
                glyph.appendRect(NSRect(x: 171, y: 49, width: 51, height: 13))
                glyph.appendRect(NSRect(x: 190, y: 30, width: 13, height: 51))
            default: glyph.appendRoundedRect(NSRect(x: 169, y: 49, width: 55, height: 14), xRadius: 6, yRadius: 6)
            }
            glyph.fill()
            return true
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = marked
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.ready = true }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            if getppid() != self.owner { NSApp.terminate(nil) }
        }
    }
    private var menuOpened = -Double.infinity
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Only a recent Dock menu Quit may request a window close. Parent
        // retirement, crashes, logout and orphan cleanup are never close requests.
        guard getppid() == owner, ProcessInfo.processInfo.systemUptime - menuOpened < 60,
              let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEQuitApplication,
              event.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason)) == nil else { return .terminateNow }
        menuOpened = -Double.infinity
        closeWindow()
        return .terminateCancel
    }
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        menuOpened = ProcessInfo.processInfo.systemUptime
        guard CommandLine.arguments.count == 3 else { return nil }
        let menu = NSMenu()
        let zh = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        if CommandLine.arguments[2] == "com.google.Chrome" {
            let item = menu.addItem(withTitle: zh ? "新建窗口" : "New Window", action:#selector(newChromeWindow), keyEquivalent:"")
            item.target = self
        }
        return menu
    }
    private func closeWindow() {
        last = ProcessInfo.processInfo.systemUptime
        FileHandle.standardOutput.write(Data([3]))
    }
    @objc func newChromeWindow() {
        last = ProcessInfo.processInfo.systemUptime
        FileHandle.standardOutput.write(Data([2]))
    }
    func report() {
        let now = ProcessInfo.processInfo.systemUptime
        guard ready, now - last > 0.18 else { return }
        last = now
        FileHandle.standardOutput.write(Data([1]))
    }
    func applicationDidBecomeActive(_ notification: Notification) { report() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        report()
        return false
    }
}
let app = NSApplication.shared
let tile = Tile()
app.delegate = tile
app.run()

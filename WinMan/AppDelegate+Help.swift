import Cocoa

// The scrollable bilingual help window.
extension AppDelegate {

    func openHelp() {
        if let window = helpWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            let window = makeHelpWindow()
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.helpWindow = window
        }
    }

    private func makeHelpWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 620),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = tr("WinMan 使用帮助", "WinMan Help")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.level = .floating
        window.minSize = NSSize(width: 520, height: 440)

        let textView = NSTextView(frame: window.contentLayoutRect)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 24, height: 22)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        textView.textStorage?.setAttributedString(makeHelpText())

        let scrollView = NSScrollView(frame: window.contentLayoutRect)
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        window.contentView = scrollView

        return window
    }

    private func makeHelpText() -> NSAttributedString {
        let text = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = 7
        paragraph.lineSpacing = 2

        func append(_ value: String, font: NSFont, color: NSColor = .labelColor) {
            text.append(NSAttributedString(
                string: value,
                attributes: [
                    .font: font,
                    .foregroundColor: color,
                    .paragraphStyle: paragraph,
                ]
            ))
        }

        func section(_ title: String) {
            append("\n\(title)\n", font: .boldSystemFont(ofSize: 15))
        }

        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "Unknown"

        append(tr("WinMan 使用帮助\n", "WinMan Help\n"), font: .boldSystemFont(ofSize: 24))
        append(tr("版本 \(version) · 让 macOS Dock 图标像 Windows 任务栏一样切换窗口。\n",
                  "Version \(version) · Make macOS Dock icons toggle windows like the Windows taskbar.\n"),
               font: .systemFont(ofSize: 13),
               color: .secondaryLabelColor)

        section(tr("基本操作", "Basics"))
        append(tr("""
        • 点击当前前台应用的 Dock 图标：最小化最近使用的窗口。
        • 再次点击该图标：恢复上次活动或最小化的窗口。
        • ⌥Tab 打开全局窗口切换器（含最小化窗口）：按住 ⌥ 连续 Tab 循环，
          ⇧⌥Tab 反向，松开 ⌥ 切换到所选窗口，Esc 取消。
        • 全屏窗口保留 macOS 原生 Dock 行为，不会被 WinMan 强制最小化。
        """, """
        • Click the frontmost app's Dock icon: minimize its most recent window.
        • Click the icon again: restore the last active or minimized window.
        • ⌥Tab opens a global window switcher (including minimized windows):
          keep holding ⌥ and press Tab to cycle, ⇧⌥Tab to go backwards,
          release ⌥ to switch, Esc to cancel.
        • Full-screen windows keep native macOS Dock behavior.
        """), font: .systemFont(ofSize: 13))

        section(tr("单视图模式（白名单应用）", "Single-view mode (allowlisted apps)"))
        append(tr("""
        • 悬停图标查看紧凑列表。点标题打开窗口，右侧按钮可最小化、恢复或关闭。
        • 「全部最小化」只处理本应用的非全屏窗口。右键标题可选「只留此窗口」。
        • 1–9 直接选择窗口，Esc 或右上角 × 收起列表。多显示器时标注副屏名。
        • 两个以上窗口时，列表底部可新建窗口。排列范围为可用宽高的 70%，受应用最小尺寸限制。
        • 拆分时右键「退出」只关闭对应窗口。按住 Shift 右键主图标可打开系统菜单。
        • ⌥ 双击标题栏空白处铺满可用桌面，再次执行还原。
        • 列表显示时按 A 错落排列 1–4 个窗口，按 S 全部最小化。
        • 拆分图标不显示列表。右键 Chrome 图标可新建窗口。空闲时自动归组会短暂移动指针。
        """, """
        • Hover to list windows. Click a title to focus it, or use the row controls to minimize, restore or close.
        • Minimize All affects only this app's non-full-screen windows. Right-click a title to keep only that window.
        • Keys 1–9 select a window. Esc or the header × dismisses the list. Secondary display names appear inline.
        • New Window appears for multiple windows. Arrange targets 70% of usable width and height, subject to app minimums.
        • Quit on a split icon closes its window. Shift-right-click the primary icon for the system menu.
        • Option-double-click empty title bar space to fill the desktop or restore.
        • With the list visible, press A to arrange 1–4 windows or S to minimize all.
        • Split icons skip the list. Right-click Chrome icons for New Window. Auto-grouping briefly moves the pointer.
        """), font: .systemFont(ofSize: 13))

        section(tr("远程键盘", "Remote Keyboard"))
        append(tr("""
        在苹果「屏幕共享」中启用「显示 → 键盘控制远程设备」，进入全屏并保持前台。
        WinMan 图标变为键盘箭头时，⌥Tab 和预览数字键让给远端。Caps Lock 默认发送
        ⌃空格。⌃⌥Esc 关闭转发，可从 WinMan 菜单的「远程键盘」重新启用。
        诊断日志记录状态和计数，不保存输入内容。安全输入或离开全屏时恢复本地处理。
        """, """
        In Screen Sharing, enable View → Keyboard Controls Remote Device and enter full screen.
        The keyboard icon indicates that WinMan yields ⌥Tab and preview digits to Screen Sharing.
        Caps Lock sends ⌃Space by default. ⌃⌥Esc disables forwarding. Re-enable it in Remote Keyboard.
        Diagnostics store states and counts only. Secure input or leaving full screen restores local handling.
        """), font: .systemFont(ofSize: 13))

        section(tr("权限", "Permissions"))
        append(tr("""
        • 辅助功能：必须，用于读取 Dock 图标位置以及读取和改变窗口状态。

        如果点击没有反应，请先通过菜单栏的「设置向导」确认 WinMan 已授权。
        更换签名身份时可能需要最后重新授权一次；以后使用相同签名编译不会反复失效。
        """, """
        • Accessibility: required — reads Dock icon positions and manages windows.

        If clicks do nothing, open the Setup Guide from the menu bar and confirm
        WinMan is authorized. A signing identity change may require one final
        re-authorization; the same identity will not keep invalidating grants.
        """), font: .systemFont(ofSize: 13))

        section(tr("设置", "Settings"))
        append(tr("""
        可单独关闭 Dock 点击切换或悬停预览，也可以调整悬停延迟，
        还可以选择只有一个窗口时也显示预览。
        “登录时自动启动”由用户自行开启，WinMan 不再在每次启动时强制注册登录项。
        """, """
        Dock click toggling and hover previews can be disabled independently,
        the hover delay is adjustable, and previews can optionally appear even
        for a single window. "Launch at login" is entirely user-controlled.
        """), font: .systemFont(ofSize: 13))

        section(tr("故障排查", "Troubleshooting"))
        append(tr("""
        • 菜单栏「检查更新…」可从 GitHub Releases 获取新版本并一键安装。
        • 权限正常但功能失效：退出并重新打开 WinMan。
        • Dock 移动、缩放或自动隐藏后：移动鼠标几秒，WinMan 会自动刷新图标位置。
        • 从 GitHub 首次下载的未公证版本：可在 Finder 中右键应用并选择“打开”。
        """, """
        • "Check for Updates…" in the menu bar fetches the latest GitHub
          release and installs it in place.
        • Permissions look fine but nothing happens: quit and reopen WinMan.
        • After moving or resizing the Dock: move the mouse for a few seconds
          and WinMan refreshes icon positions automatically.
        • First launch of a non-notarized GitHub download: right-click the app
          in Finder and choose Open.
        """), font: .systemFont(ofSize: 13))

        section(tr("作者与项目", "Author & Project"))
        append(tr("作者：Guohongbo\n联系：guohongbo@outlook.com\nGitHub：",
                  "Author: Guohongbo\nContact: guohongbo@outlook.com\nGitHub: "),
               font: .systemFont(ofSize: 13))
        text.append(NSAttributedString(
            string: githubURL.absoluteString,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .link: githubURL,
                .foregroundColor: NSColor.linkColor,
                .paragraphStyle: paragraph,
            ]
        ))
        append("\n", font: .systemFont(ofSize: 13))
        return text
    }
}

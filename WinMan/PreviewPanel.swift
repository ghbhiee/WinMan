import Cocoa
import SwiftUI
import CoreGraphics

struct WindowPreviewItem: Identifiable {
    let id: String
    let element: AXUIElement
    let title: String
    var isMinimized: Bool
    var windowID: CGWindowID?
    /// The window a Dock click will act on — shown with a blue title.
    var isLastActive: Bool = false
    /// Secondary display name when the window is not on the built-in screen.
    var screenLabel: String? = nil
    /// 1-based position in the row, shown before the title.
    var index: Int = 0
}

/// NSHostingView delivers the first click in a non-key window to the view.
/// Without this, AppKit spends that click on making the panel key and the
/// card's tap gesture never fires — the "click does nothing the first time"
/// bug after the panel has been idle.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

class PreviewPanel: NSPanel {
    private var anchor: CGRect?
    private var previousLayout: (columns: Int, size: CGSize)?
    private var hostingView: NSHostingView<PreviewPanelView>?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.nonactivatingPanel, .borderless, .hudWindow],
            backing: .buffered,
            defer: false
        )
        self.level = .popUpMenu
        self.isOpaque = false
        self.backgroundColor = NSColor.clear
        self.hasShadow = true
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        // Never take key status for a click; clicks go straight to the cards.
        self.becomesKeyOnlyIfNeeded = true
    }

    func show(
        for app: NSRunningApplication,
        windows: [WindowPreviewItem],
        nearDockRect dockRect: NSRect,
        onNewWindow: @escaping () -> Void,
        onArrange: @escaping () -> Void,
        onMinimizeAll: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        onSelect: @escaping (AXUIElement, NSRunningApplication) -> Void,
        onCloseWindow: @escaping (WindowPreviewItem) -> Void,
        onMinimizeWindow: @escaping (WindowPreviewItem) -> Void,
        onMinimizeOthers: @escaping (WindowPreviewItem) -> Void
    ) {
        let screens = NSScreen.screens
        guard let primaryScreenFrame = screens.first?.frame else { return }

        let appKitDockRect = ScreenGeometry.appKitRect(
            fromQuartz: dockRect,
            primaryScreenFrame: primaryScreenFrame
        )
        let screenFrames = screens.map(\.frame)
        guard let screenFrame = ScreenGeometry.screenFrame(
            containing: appKitDockRect,
            screenFrames: screenFrames
        ) else { return }

        let fresh = ScreenGeometry.listLayout(count: windows.count, screen: screenFrame.size)
        // Do not move the close buttons while clearing rows in the same column layout.
        let layout = isVisible && anchor == dockRect && previousLayout?.columns == fresh.columns && (previousLayout?.size.height ?? 0) >= fresh.size.height
            ? (previousLayout ?? fresh) : fresh
        previousLayout = layout
        anchor = dockRect
        let panelSize = layout.size
        let frame = ScreenGeometry.previewFrame(
            panelSize: panelSize,
            dockRect: appKitDockRect,
            screenFrame: screenFrame,
            gap: 2
        )
        self.setFrame(frame, display: false)

        let view = PreviewPanelView(
            columns: layout.columns,
            name: app.localizedName ?? "",
            finder: app.bundleIdentifier == "com.apple.finder",
            onNewWindow: onNewWindow,
            onArrange: onArrange,
            onMinimizeAll: onMinimizeAll,
            onDismiss: onDismiss,
            windows: windows,

            onSelect: { element in onSelect(element, app) },
            onCloseWindow: onCloseWindow,
            onMinimizeWindow: onMinimizeWindow,
            onMinimizeOthers: onMinimizeOthers
        )

        if let hv = hostingView {
            hv.rootView = view
            hv.frame = NSRect(origin: .zero, size: frame.size)
        } else {
            let hv = FirstMouseHostingView(rootView: view)
            hv.sizingOptions = []
            hv.frame = NSRect(origin: .zero, size: frame.size)
            self.contentView = hv
            self.hostingView = hv
        }

        self.orderFrontRegardless()
    }

    func dismiss() {
        self.orderOut(nil)
    }
}

// MARK: - SwiftUI views

struct PreviewPanelView: View {
    let columns: Int
    let name: String
    let finder: Bool
    let onNewWindow: () -> Void
    let onArrange: () -> Void
    let onMinimizeAll: () -> Void
    let onDismiss: () -> Void
    let windows: [WindowPreviewItem]
    let onSelect: (AXUIElement) -> Void
    let onCloseWindow: (WindowPreviewItem) -> Void
    let onMinimizeWindow: (WindowPreviewItem) -> Void
    let onMinimizeOthers: (WindowPreviewItem) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(String(windows.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if (1...4).contains(windows.count) {
                    Button(action: onArrange) {
                        Label(tr("错落排列", "Arrange") + "  A", systemImage: "rectangle.on.rectangle")
                            .font(.system(size: 12)).fixedSize()
                    }.buttonStyle(.plain).help(tr("错落排列窗口，保留标题栏", "Stagger windows with accessible title bars"))
                }
                Button(action: onMinimizeAll) {
                    Label(tr("全部最小化", "Minimize All") + "  S", systemImage: "minus.rectangle.on.rectangle")
                        .font(.system(size: 12)).fixedSize()
                }.buttonStyle(.plain).help(tr("最小化此应用的所有非全屏窗口", "Minimize all non-full-screen windows of this app"))
                Divider().frame(height: 14)
                ListAction(icon: "xmark", title: tr("收起列表", "Dismiss list"), action: onDismiss)
            }.padding(.horizontal, 12).frame(height: 39)
            Divider()
            ScrollView(.vertical) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 1) {
                    ForEach(windows) { item in
                        WindowListRow(item: item, finder: finder, select: { onSelect(item.element) },
                                      toggle: { onMinimizeWindow(item) }, close: { onCloseWindow(item) },
                                      isolate: { onMinimizeOthers(item) })
                    }
                }.padding(.horizontal, 7).padding(.vertical, 6)
            }
            if windows.count > 1 {
                Divider()
                Button(action: onNewWindow) {
                    HStack(spacing: 9) {
                        Image(systemName: "plus").font(.system(size: 13, weight: .medium))
                        Text(tr("新建窗口", "New Window")).font(.system(size: 13))
                        Spacer()
                    }.padding(.horizontal, 16).frame(height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .help(tr("在此应用中新建窗口", "Open a new window in this app"))
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
    }
}

private struct WindowListRow: View {
    let item: WindowPreviewItem
    let finder: Bool
    let select, toggle, close, isolate: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: select) {
                HStack(spacing: 6) {
                    Text(item.index <= 9 ? String(item.index) : "").font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary).frame(width: 12)
                    Image(systemName: finder ? "folder.fill" : "macwindow")
                        .foregroundColor(item.isMinimized ? .secondary : .accentColor)
                    Text(item.title.isEmpty ? tr("窗口", "Window") : item.title)
                        .font(.system(size: 13, weight: item.isLastActive ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let label = item.screenLabel {
                        Text(label).lineLimit(1).font(.caption2).frame(maxWidth: 65).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(item.title)
            .contextMenu {
                Button(tr("只留此窗口", "Keep Only This Window"), action: isolate)
                Button(item.isMinimized ? tr("恢复", "Restore") : tr("最小化", "Minimize"), action: toggle)
                Button(tr("关闭窗口", "Close Window"), action: close)
            }
            ListAction(icon: item.isMinimized ? "arrow.up.right.square" : "minus",
                       title: item.isMinimized ? tr("恢复", "Restore") : tr("最小化", "Minimize"), action: toggle)
            ListAction(icon: "xmark.circle", title: tr("关闭窗口", "Close Window"), destructive: true, action: close)
        }
        .padding(.leading, 6).padding(.trailing, 4).frame(height: 32)
        .background(hovered ? Color.primary.opacity(0.09) : (item.isLastActive ? Color.accentColor.opacity(0.13) : .clear),
                    in: RoundedRectangle(cornerRadius: 7))
        .onHover { hovered = $0 }
    }
}

private struct ListAction: View {
    let icon: String
    let title: String
    var destructive = false
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundColor(hovered ? (destructive ? .red : .primary) : .secondary)
                .frame(width: 24, height: 24)
                .background(hovered ? Color.primary.opacity(0.09) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .onHover { hovered = $0 }
    }
}

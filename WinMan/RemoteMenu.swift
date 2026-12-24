import SwiftUI

struct RemoteMenu: View {
    @ObservedObject var remote = RemoteKeyboard.shared
    var body: some View {
        Menu {
            Text(remote.status)
            Toggle(tr("全屏时转发键盘", "Forward keys in full screen"), isOn: $remote.enabled)
            if remote.timeoutStopped {
                Button(tr("恢复监听", "Resume forwarding")) { remote.resume() }
            }
            Toggle(tr("用 Caps Lock 切换输入法", "Switch input with Caps Lock"), isOn: $remote.capsAsSpace)
            Toggle(tr("远端使用 ⌃⇧空格", "Use ⌃⇧Space on remote Mac"), isOn: $remote.alternate)
            Divider()
            Text(remote.summary)
            Text(tr("Caps 后本机输入法 · ", "Local input after Caps · ") + remote.localResult)
            Button(tr("打开诊断日志", "Open diagnostic log")) { remote.openLog() }
            Button(tr("输入监控设置", "Input Monitoring settings")) {
                if let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                {
                    NSWorkspace.shared.open(url)
                }
            }
            Text(tr("⌃⌥Esc 关闭转发", "⌃⌥Esc disables forwarding"))
        } label: {
            Label {
                Text(tr("远程键盘", "Remote Keyboard"))
            } icon: {
                Image(nsImage: RemoteKeySymbol.menuIcon(active: remote.active))
            }
        }
    }
}

struct WinManMenuIcon: View {
    @ObservedObject var remote = RemoteKeyboard.shared
    var body: some View {
        if remote.active {
            Image(nsImage: RemoteKeySymbol.menuIcon(active: true)).accessibilityLabel("WinMan")
        } else {
            Image(systemName: "rectangle.3.group").accessibilityLabel("WinMan")
        }
    }
}

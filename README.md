# WinMan

[中文](README.md) | [English](README_EN.md)

WinMan 是一个轻量级 macOS 菜单栏窗口管理工具，让 Dock 图标具有类似 Windows
任务栏的点击行为。

## 拆分 Dock 图标

菜单栏 → Split Dock Icons（拆分 Dock 图标）可逐个开关，默认拆分 Google Chrome。其他应用先在设置里加入白名单。拆分的应用不显示悬浮列表。原图标不带标记，后续窗口分别带颜色和形状。点击各自的图标切换显示和最小化。右键 Chrome 图标可新建普通窗口。辅助图标可能出现在 ⌘Tab 中，所有应用合计最多六个额外图标。

开启 Group icons when idle（空闲时自动归组）时，WinMan 等待键鼠空闲，确认 Dock 项确实属于自身的辅助程序后，模拟原生拖动来归组。短暂移动指针，完成后尝试还原。关闭窗口后通过系统菜单移除空闲的辅助图标。Dock 隐藏、系统限制修改或鼠标操作打断时可能无法归组。关闭开关会停止后续自动整理，不会撤销已经固定的位置。

## 紧凑列表

拆分时右键「退出」请求关闭对应窗口，取消关闭时保留图标。Shift 加右键主图标可打开原生菜单。

⌥ 双击标题栏空白处可铺满当前显示器的可用区域，再次使用可还原。普通双击保持原样。

Finder 始终合并。至少两个窗口时列表底部提供「新建窗口」。排列时整组窗口居中，目标宽高各不超过可用区域的 70%，受应用最小尺寸限制。悬停未拆分的白名单应用图标，点击标题打开窗口，行尾可最小化、恢复或关闭，右键标题可只留该窗口。前九项支持数字键。窗口数为 1–4 时，点「错落排列」或按 A 可在当前屏幕可用区域内恢复、缩放并错开窗口。点「全部最小化」或按 S 最小化当前应用的非全屏标准窗口。两键只在列表可见时生效，Esc 收起列表。

## 故障记录

菜单栏 → Record Snapshot & Open Logs（记录现场并打开日志）可立即记录监听、Dock 可用性、窗口预览和辅助进程状态。遇到故障时尽量在重启前使用。日志位于 `~/Library/Logs/WinMan/events.log`，使用 UTC 时间，单份约 2 MiB，最多保留七份历史记录。只记录事件类别、计数和动作结果，不记录文件夹名、窗口标题、网页或输入内容。远程键盘详细日志沿用原目录。

排查时对照 health 的 tap、dock、slots、processes、dockTiles，windows.snapshot 的窗口数，以及 dock.managed、split.click、preview 和 tracker.last_active.stale。启动瞬间 Dock 还在异步刷新，首条 health 中的 dock=false 不代表长期故障。

## 远程键盘（原 RemoteKeyPass）

从 WinMan 菜单栏的「远程键盘」启用或关闭全屏转发。苹果「屏幕共享」需使用英文或简体中文菜单，在「显示」中勾选「键盘控制远程设备」。进入原生全屏并保持前台后，菜单栏图标变为键盘箭头。WinMan 暂时让出 ⌥Tab 和预览数字键。退出全屏、失去前台焦点或进入安全输入时恢复本地处理。

Caps Lock 默认发送 ⌃空格，右 ⌘ 按原顺序转发。仅当远端设置为 ⌃⇧空格时才打开相应选项。⌃⌥Esc 关闭远程转发，不退出 WinMan。配置会保留。不要同时运行独立版，否则 WinMan 让出转发。开发或更新时沿用 WinMan 的签名身份，不再单独构建 RemoteKeyPass。

菜单可打开 `~/Library/Logs/RemoteKeyPass/session.log`。只记录状态、计数和本机输入源是否改变，不记录输入内容、主机名或窗口标题。图标和投递计数不能证明远端收到了按键，系统保留键、驱动和更早的监听器可能仍在本机响应。

## 为什么做 WinMan

macOS 一直有一套与 Windows 很不一样的窗口管理方式。很难简单地说哪一种更合理：
macOS 更强调“应用”和“多文档”，Windows 则更倾向于让窗口本身成为直接操作对象。
但作为一个使用 Windows 多年、现在仍然需要每天同时使用两个平台的人，我经常无法
适应 macOS 的这套交互。

`Cmd-M` 只负责最小化一个窗口，`Cmd-H` 隐藏的是整个应用；Dock 中通常只有应用图标，
而不是每个窗口的入口。我理解这背后的多文档模型，但理解它并不意味着这种操作就能
满足我的实际需要。

我更喜欢一种“所见即所得”的方式：

- 点击 Dock 图标，显示窗口。
- 再次点击同一个图标，收起窗口。
- 同一个按钮可以连续点击，在显示和最小化之间切换。

这不只是 Windows 的习惯，也是很多互联网产品里常见的开关式交互。用户不需要把鼠标
移到窗口左上角，也不必打开右键菜单寻找窗口，就可以在原位置快速浏览、收起，再打开
窗口。WinMan 想解决的就是这件很小、但每天会重复很多次的事情。

多文档应用确实让问题更复杂。WinMan 目前通过悬停预览展示多个窗口，这是对 macOS
应用模型的一种折中，但效果还不能说完美：窗口被快速创建或关闭时，系统的
Accessibility 状态可能有短暂延迟，最近活动窗口的判断和预览顺序偶尔会不够理想。

项目早期还尝试过把同一个应用的多个文档分别显示成多个 Dock 图标，希望像 Windows
任务栏一样直接点击每个窗口。但这种方式与 macOS 的应用生命周期、焦点切换和 Dock
模型冲突较多，产生的问题比解决的问题更多，因此最终移除了。

WinMan 并不是要证明 Windows 比 macOS 更正确，也不是要把 macOS 完全改造成
Windows。它只是为同时使用两个平台、偏好直接窗口切换的人，补上一种可选且一致的
操作方式。

## 功能

- 点击前台应用的 Dock 图标，最小化最近活动窗口。
- 再次点击同一图标，恢复上次活动或最小化的窗口。
- 悬停在多窗口应用图标上，显示可点击的窗口预览。
- Finder 专用恢复逻辑，兼容 `Cmd-M`、黄色按钮和 Dock 点击最小化。
- 记住多窗口应用最近使用的窗口。
- 支持底部、顶部、左侧和右侧 Dock，以及多显示器坐标。
- 用户可配置悬停延迟、关闭预览和选择是否登录时启动。

## 系统要求

- macOS 13 Ventura 或更高版本。
- Apple Silicon 或 Intel Mac。

## 安装和更新

[下载 WinMan 1.4.0 通用版 DMG](https://github.com/ghbhiee/WinMan/releases/download/v1.4.0/WinMan-1.4.0-universal.dmg)，把 WinMan 拖入 Applications。1.3.0 正式版及更早版本需要手动升级一次。此后点击菜单栏「检查更新…」，确认后下载、校验并安装新版。

使用 Hongbo Dev 自签名，尚未获得 Apple 公证。若首次打开受阻，请核对发布来源与 SHA256SUMS.txt，确认信任后在「系统设置 → 隐私与安全性」中选择「仍要打开」。

## 权限

WinMan 使用以下 macOS 权限：

- 辅助功能：管理、最小化和恢复窗口，属于必需权限。
- 自动化：通过 System Events 读取 Dock 图标位置并管理 Finder，属于必需权限。
- 紧凑列表不需要屏幕录制权限。

应用的 Bundle ID 固定为 `com.winman.app`。开发者本机使用同一 Apple 签名证书
编译后，权限身份保持稳定，不会再因为每次 ad-hoc 签名产生新的 CDHash 而反复失效。
从旧的 ad-hoc 构建切换到稳定签名构建时，可能需要最后重新授权一次。

## 构建

```bash
git clone https://github.com/ghbhiee/WinMan.git
cd WinMan
./scripts/test.sh
xcodebuild -project WinMan.xcodeproj -scheme WinMan -configuration Debug build
```

工程默认使用作者的 Apple Development Team。其他开发者可以在 Xcode Signing
设置中选择自己的 Team，或在命令行覆盖 `DEVELOPMENT_TEAM`。

生成 Universal Release：

```bash
./scripts/build-release.sh
```

使用 Developer ID 和公证：

```bash
WINMAN_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
WINMAN_TEAM_ID="TEAMID" \
WINMAN_NOTARY_PROFILE="notary-profile" \
./scripts/build-release.sh
```

## 隐私

WinMan 不上传窗口标题、截图或使用数据，不包含分析服务。窗口列表不再截取窗口图像。应用中的网络链接仅用于打开 GitHub 项目页面。

## 已知限制

- 窗口识别使用私有 AX 符号 `_AXUIElementGetWindow`，因此当前不以
  Mac App Store 为发布目标。
- 某些应用不提供标准 Accessibility 窗口属性；操作失败时 WinMan 会放行原生
  Dock 点击。
- 未公证构建的首次启动仍受 Gatekeeper 限制。

## 作者

作者：Guohongbo

联系邮箱：guohongbo@outlook.com

GitHub：[ghbhiee/WinMan](https://github.com/ghbhiee/WinMan)

## License

Copyright (c) 2026 Guohongbo. All rights reserved. 详见 [LICENSE](LICENSE)。

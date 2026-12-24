import Cocoa
import Security

/// Manual "check for updates" against the GitHub Releases feed. Downloads the
/// universal ZIP of a newer release, verifies its signature, swaps the bundle
/// in place after the app quits, and relaunches it.
final class Updater {
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/ghbhiee/WinMan/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/ghbhiee/WinMan/releases/latest")!

    struct Release {
        let version: String
        let notes: String
        let pageURL: URL
        let zipURL: URL?
    }

    /// Called when a verified update is staged; the host must quit so the
    /// bundle can be replaced.
    var quitForInstall: (() -> Void)?

    private var isBusy = false

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    // MARK: - Check

    func checkForUpdates() {
        guard !isBusy else { return }
        isBusy = true

        var request = URLRequest(url: Self.latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBusy = false
                guard error == nil, let data, let release = Self.parseRelease(data) else {
                    self.showError(tr("无法获取更新信息。", "Could not fetch release information."),
                                   detail: error?.localizedDescription)
                    return
                }
                if SemanticVersion.compare(release.version, self.currentVersion) > 0 {
                    self.offer(release)
                } else {
                    let alert = NSAlert()
                    alert.messageText = tr("已是最新版本", "You're up to date")
                    alert.informativeText = tr("当前版本 \(self.currentVersion) 就是最新发布的版本。",
                                               "Version \(self.currentVersion) is the latest release.")
                    alert.addButton(withTitle: tr("好", "OK"))
                    NSApp.activate(ignoringOtherApps: true)
                    alert.runModal()
                }
            }
        }.resume()
    }

    static func parseRelease(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let zip = assets.first { ($0["name"] as? String)?.hasSuffix("-universal.zip") == true }
            .flatMap { $0["browser_download_url"] as? String }
            .flatMap(URL.init(string:))
        return Release(
            version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
            notes: json["body"] as? String ?? "",
            pageURL: page,
            zipURL: zip
        )
    }

    // MARK: - Offer / install

    private func offer(_ release: Release) {
        let alert = NSAlert()
        alert.messageText = tr("发现新版本 \(release.version)", "Version \(release.version) is available")
        var notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes.count > 700 { notes = String(notes.prefix(700)) + "…" }
        alert.informativeText = tr("当前版本 \(currentVersion)。\n\n", "You have \(currentVersion).\n\n") + notes
        if release.zipURL != nil {
            alert.addButton(withTitle: tr("下载并安装", "Download & Install"))
        }
        alert.addButton(withTitle: tr("查看发布页", "View Release Page"))
        alert.addButton(withTitle: tr("稍后", "Later"))
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()

        switch (response, release.zipURL) {
        case (.alertFirstButtonReturn, .some(let zip)):
            install(from: zip, version: release.version)
        case (.alertFirstButtonReturn, .none), (.alertSecondButtonReturn, .some):
            NSWorkspace.shared.open(release.pageURL)
        default:
            break
        }
    }

    private func install(from zipURL: URL, version: String) {
        isBusy = true
        let notice = NSAlert()
        notice.messageText = tr("正在下载 \(version)…", "Downloading \(version)…")
        notice.informativeText = tr("下载完成并校验签名后，WinMan 会自动退出、替换并重新启动。",
                                    "After the download is verified, WinMan will quit, replace itself, and relaunch.")
        notice.addButton(withTitle: tr("好", "OK"))
        notice.runModal()

        URLSession.shared.downloadTask(with: zipURL) { [weak self] tempURL, response, error in
            guard let self else { return }
            // URLSession removes its temporary file when this callback returns.
            let result = Result { () throws -> URL in
                if let error { throw error }
                guard let tempURL, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return try self.stage(zipAt: tempURL, version: version)
            }
            DispatchQueue.main.async {
                self.isBusy = false
                switch result {
                case .success(let app): self.replaceAndRelaunch(with: app)
                case .failure(let error):
                    self.showError(tr("下载或校验失败，已保留当前版本。", "Download or verification failed. Your version was kept."),
                                   detail: error.localizedDescription)
                }
            }
        }.resume()
    }

    /// Unpack the ZIP into a private temp dir and verify the bundle before
    /// anything touches the installed copy.
    func stage(zipAt zipURL: URL, version: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("winman-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: dir) } }
        let zipCopy = dir.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: zipURL, to: zipCopy)

        try run("/usr/bin/ditto", ["-x", "-k", zipCopy.path, dir.path])
        let app = dir.appendingPathComponent("WinMan.app")
        guard let bundle = Bundle(url: app), app.resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().appendingPathComponent("WinMan.app").path
        else { throw UpdateError.noBundle }
        guard bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
              SemanticVersion.compare(version,currentVersion) > 0 else { throw UpdateError.bundleMismatch }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        // Require the running build's designated requirement, including its signer.
        var current: SecStaticCode?, candidate: SecStaticCode?, requirement: SecRequirement?
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL,flags,&current) == errSecSuccess,
              let current, SecCodeCopyDesignatedRequirement(current,flags,&requirement) == errSecSuccess,
              let requirement, SecStaticCodeCreateWithPath(app as CFURL,flags,&candidate) == errSecSuccess,
              let candidate, SecStaticCodeCheckValidity(candidate,flags,requirement) == errSecSuccess
        else { throw UpdateError.signatureMismatch }
        keep = true
        return app
    }

    static let swapScript = """
    while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
    cd / || exit 1
    /bin/mv "$2" "$3/previous.app" || { /usr/bin/open "$2"; exit 1; }
    if /bin/mv "$3/new.app" "$2" && /usr/bin/open "$2"; then
        /bin/rm -rf "$3"
    else
        if [ -e "$2" ]; then /bin/mv "$2" "$3/failed.app" || exit 1; fi
        /bin/mv "$3/previous.app" "$2" && /usr/bin/open "$2"
        exit 1
    fi
    """

    private func replaceAndRelaunch(with staged: URL) {
        let dest = Bundle.main.bundleURL
        let work = dest.deletingLastPathComponent().appendingPathComponent(".winman-update-" + UUID().uuidString)
        let copy = work.appendingPathComponent("new.app")
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            do {
                try run("/usr/bin/ditto", [staged.path, copy.path])
                try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", copy.path])
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", Self.swapScript, "sh", String(ProcessInfo.processInfo.processIdentifier), dest.path, work.path]
                try process.run()
            } catch {
                try? FileManager.default.removeItem(at: work)
                throw error
            }
        } catch {
            showError(tr("无法安装。请将应用移到可写的应用程序目录。", "Move WinMan to a writable Applications folder."),
                      detail: error.localizedDescription)
            return
        }
        quitForInstall?()
    }

    // MARK: - Helpers

    private enum UpdateError: LocalizedError {
        case noBundle, bundleMismatch, signatureMismatch, toolFailed(String, Int32)
        var errorDescription: String? {
            switch self {
            case .noBundle: return "No .app bundle found in the archive."
            case .bundleMismatch: return "Unexpected application or version."
            case .signatureMismatch: return "The signing identity does not match this installation."
            case .toolFailed(let tool, let code): return "\(tool) exited with status \(code)."
            }
        }
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.toolFailed((tool as NSString).lastPathComponent, process.terminationStatus)
        }
    }

    private func showError(_ message: String, detail: String?) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail ?? ""
        alert.alertStyle = .warning
        alert.addButton(withTitle: tr("好", "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

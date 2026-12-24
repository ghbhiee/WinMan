import Foundation

// Only fixed state labels and cumulative counters. No key codes, text, app names or hostnames.
final class RemoteDiagnostics {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/RemoteKeyPass")
    var file: URL { dir.appendingPathComponent("session.log") }
    let queue = DispatchQueue(label: "com.winman.app.remote.diagnostics")
    var received = 0, posted = 0, bypassed = 0, switches = 0, sessions = 0
    var capsEvents = 0, caps = 0, right = 0
    var last = ""
    var lastTime = 0.0
    var error = false
    init() {
        do {
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { self.error = true }
    }
    func record(_ reason: String, force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || reason != last || (now - lastTime >= 5 && reason == "ACTIVE") else { return }
        last = reason
        lastTime = now
        let line =
            "\(ISO8601DateFormatter().string(from:Date())) \(reason) sessions=\(sessions) events=\(received) postAttempts=\(posted) shortcuts=\(switches) capsEvents=\(capsEvents) capsSent=\(caps) rightCmdEdges=\(right) bypassed=\(bypassed)\n"
        queue.async { [self] in
            let fm = FileManager.default
            do {
                if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 262144 {
                    let previous = dir.appendingPathComponent("previous.log")
                    if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                    try fm.moveItem(at: file, to: previous)
                }
                if !fm.fileExists(atPath: file.path) {
                    guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    else { throw CocoaError(.fileWriteUnknown) }
                }
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(line.utf8))
            } catch { DispatchQueue.main.async { self.error = true } }
        }
    }
}

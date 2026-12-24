import Cocoa

// Only bounded event categories and counts. Never pass titles, URLs or typed content.
enum WinTrace {
    static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Logs/WinMan")
    private static let queue = DispatchQueue(label: "com.winman.trace", qos: .utility)
    private static let stamp = ISO8601DateFormatter()
    private static var previous: [String: Double] = [:]
    private static var prepared = false
    static func app(_ id: String?) -> String {
        switch id {
        case "com.google.Chrome": return "chrome"
        case "com.apple.finder": return "finder"
        case "com.apple.Safari": return "safari"
        case "com.apple.ScreenSharing": return "screenSharing"
        default: return id?.hasPrefix("com.winman.tile.") == true ? "tile" : "other"
        }
    }
    static func record(_ event: String, _ details: String = "") { throttled(event, details, seconds: 0) }
    static func throttled(_ event: String, _ details: String = "", seconds: Double) {
        let date = Date()
        queue.async {
            let t = ProcessInfo.processInfo.systemUptime
            if seconds > 0 {
                let key = event + ":" + (details.split(separator: " ").first.map(String.init) ?? "")
                guard t - (previous[key] ?? -.infinity) >= seconds else { return }
                if previous.count > 512 { previous.removeAll() }
                previous[key] = t
            }
            let fm = FileManager.default
            let file = directory.appendingPathComponent("events.log")
            do {
                if !prepared {
                    try fm.createDirectory(
                        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    prepared = true
                }
                if let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes >= 2 * 1024 * 1024
                {
                    for i in (1...7).reversed() {
                        let dst = directory.appendingPathComponent("events.\(i).log")
                        let src = i == 1 ? file : directory.appendingPathComponent("events.\(i-1).log")
                        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                        if fm.fileExists(atPath: src.path) { try fm.moveItem(at: src, to: dst) }
                    }
                }
                if !fm.fileExists(atPath: file.path) {
                    guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    else { throw CocoaError(.fileWriteUnknown) }
                }
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data("\(stamp.string(from:date)) \(event) \(details)\n".utf8))
            } catch {
                prepared = false
                NSLog("WinMan diagnostic write failed (%ld)", (error as NSError).code)
            }
        }
    }
    static func flush() { queue.sync {} }
}

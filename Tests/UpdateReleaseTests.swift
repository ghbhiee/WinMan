import Cocoa

/// Run from a signed test bundle with a lower version than the release.
@main
struct UpdateReleaseTests {
    static func main() {
        do { try verify() } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func verify() throws {
        let updater = Updater()
        let args = CommandLine.arguments
        let json = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        guard let release = Updater.parseRelease(json), let zip = release.zipURL,
              zip.lastPathComponent == "WinMan-\(release.version)-universal.zip",
              SemanticVersion.compare(release.version, updater.currentVersion) > 0 else {
            throw URLError(.cannotParseResponse)
        }
        print("Update detected: \(updater.currentVersion) -> \(release.version), \(zip.lastPathComponent)")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: args[2]), to: temp)
        let app = try updater.stage(zipAt: temp, version: release.version)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        print("Verified bundle, version and signing requirement")
        let script = URL(fileURLWithPath: args[3])
        try Updater.swapScript.write(to: script, atomically: true, encoding: .utf8)
    }
}

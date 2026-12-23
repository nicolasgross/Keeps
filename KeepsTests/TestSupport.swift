import Foundation
@testable import Keeps

/// Shared fixtures for unit tests.
enum TestSupport {
    /// Creates a unique temporary directory for a test.
    static func makeTemporaryDirectory(_ name: String = "KeepsTests") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    /// Compares file URLs after normalizing `/private` symlink prefixes.
    static func pathsMatch(_ lhs: URL, _ rhs: URL) -> Bool {
        func normalizedPath(_ url: URL) -> String {
            let path = url.standardizedFileURL.path
            if path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp/") {
                return String(path.dropFirst("/private".count))
            }
            return path
        }
        return normalizedPath(lhs) == normalizedPath(rhs)
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes a small file, creating parent directories as needed.
    @discardableResult
    static func writeFile(at url: URL, contents: String = "data") throws -> URL {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// Creates an isolated `UserDefaults` suite for tests that touch settings.
    static func makeDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "KeepsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    static func makeShot(
        baseName: String,
        source: URL = URL(fileURLWithPath: "/Volumes/CARD"),
        jpegSize: Int64? = 1_000,
        rawSize: Int64? = 2_000,
        hasJPEG: Bool = true,
        hasRAW: Bool = true
    ) -> Shot {
        Shot(
            source: source,
            baseName: baseName,
            jpeg: hasJPEG
                ? PhotoFile(
                    url: source.appendingPathComponent("\(baseName).JPG"),
                    kind: .jpeg,
                    fileSize: jpegSize
                )
                : nil,
            raw: hasRAW
                ? PhotoFile(
                    url: source.appendingPathComponent("\(baseName).CR3"),
                    kind: .raw,
                    fileSize: rawSize
                )
                : nil
        )
    }

    /// Polls until `condition` is true or the timeout elapses.
    static func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}

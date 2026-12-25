import Foundation

/// Saves Keeps in a file on the Mac, so they survive quitting and pulling out
/// a card. Nothing is ever written to the card.
nonisolated struct KeepsStore {
    nonisolated struct SavedFile: Codable {
        let name: String
        let size: Int64?
        let modificationDate: Date?
    }

    nonisolated struct SavedShot: Codable {
        /// Relative to the source, so a renamed card still matches; "" is its root.
        let folder: String
        let baseName: String
        let variant: String
        let files: [SavedFile]
        let mode: ImportMode?
    }

    nonisolated struct SavedSource: Codable {
        var lastSeen: Date
        var shots: [SavedShot]
    }

    /// Saved Keeps by source key.
    typealias Content = [String: SavedSource]

    /// Keeps’ folder in Application Support.
    static let supportDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        .appendingPathComponent("Keeps", isDirectory: true)

    static let standard = KeepsStore(fileURL: supportDirectory.appendingPathComponent("Keeps.json"))

    /// How long the Keeps of a card that is not inserted again are remembered.
    static let retention: TimeInterval = 90 * 24 * 60 * 60

    let fileURL: URL

    /// A missing file loads as empty. Throws when there is one that can't be
    /// read, because it is damaged or from a newer version.
    func load() throws -> Content {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        }
        return try JSONDecoder().decode(Content.self, from: data)
    }

    /// Renames a file that can't be read, so that saving doesn't overwrite it.
    /// Returns its new location.
    func setAside() throws -> URL {
        let time = Date.now.formatted(
            Date.ISO8601FormatStyle(timeZone: .current)
                .year().month().day().dateTimeSeparator(.space)
                .time(includingFractionalSeconds: false).timeSeparator(.omitted)
        )
        let newURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("Keeps unreadable \(time).json")
        try FileManager.default.moveItem(at: fileURL, to: newURL)
        return newURL
    }

    func save(_ content: Content) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(content).write(to: fileURL, options: .atomic)
    }

    // MARK: Sources

    /// Key of a folder, which is only known by its path.
    static func folderKey(_ url: URL) -> String {
        "folder:\(url.path)"
    }

    /// Key of a mounted card. The volume UUID stays the same when the card is
    /// renamed and tells apart cards that mount at the same path.
    static func volumeKey(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey])
        guard let uuid = values?.volumeUUIDString else { return folderKey(url) }
        return "volume:\(uuid)"
    }

    /// The path that scanned files of `source` start with: scans resolve
    /// symlinks such as /var, so it can differ from `source.path`.
    static func rootPath(of source: URL) -> String {
        let values = try? source.resourceValues(forKeys: [.canonicalPathKey])
        return values?.canonicalPath ?? source.path
    }

    /// `folder` relative to `root`, "" for the root itself and nil when it is
    /// not inside it.
    static func relativePath(of folder: String, in root: String) -> String? {
        // A source that is gone can't be resolved, so ignore the /private prefix.
        func plain(_ path: String) -> String {
            path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        }
        let folder = plain(folder)
        let root = plain(root)
        if folder == root { return "" }
        guard folder.hasPrefix(root + "/") else { return nil }
        return String(folder.dropFirst(root.count + 1))
    }

    // MARK: Shots

    /// What to save for `shot`, found in the source at `rootPath`.
    static func savedShot(_ shot: Shot, mode: ImportMode?, rootPath: String) -> SavedShot {
        SavedShot(
            // Kept absolute rather than losing the shot.
            folder: relativePath(of: shot.id.folder, in: rootPath) ?? shot.id.folder,
            baseName: shot.baseName,
            variant: shot.id.variant,
            files: shot.files.map {
                SavedFile(name: $0.url.lastPathComponent, size: $0.fileSize, modificationDate: $0.modificationDate)
            },
            mode: mode
        )
    }

    /// Turns saved shots back into shots by checking only their files. Returns
    /// nil when the source can't be read now, so its entry must be left alone.
    static func shots(from saved: SavedSource, in source: URL) -> [(shot: Shot, mode: ImportMode?)]? {
        func isReadable() -> Bool {
            (try? FileManager.default.contentsOfDirectory(atPath: source.path)) != nil
        }
        guard isReadable() else { return nil }
        let root = URL(fileURLWithPath: rootPath(of: source), isDirectory: true)

        let shots = saved.shots.compactMap { savedShot -> (shot: Shot, mode: ImportMode?)? in
            let folder = if savedShot.folder.isEmpty {
                root
            } else if savedShot.folder.hasPrefix("/") {
                URL(fileURLWithPath: savedShot.folder, isDirectory: true)
            } else {
                root.appendingPathComponent(savedShot.folder, isDirectory: true)
            }

            // Every file still there is included with its current size and date,
            // so an edited JPEG is not left out next to an unchanged RAW.
            var files: [PhotoFile] = []
            var isSamePhoto = false
            for savedFile in savedShot.files {
                let url = folder.appendingPathComponent(savedFile.name, isDirectory: false)
                var isUnchecked = false
                do {
                    _ = try FileManager.default.attributesOfItem(atPath: url.path)
                } catch CocoaError.fileReadNoPermission {
                    isUnchecked = true
                } catch {
                    continue
                }
                guard var file = CardScanner.photoFile(at: url) else { continue }
                // Without permission the file may well be unchanged, so it is
                // taken as saved rather than forgotten.
                if isUnchecked {
                    file = PhotoFile(
                        url: url,
                        kind: file.kind,
                        fileSize: savedFile.size,
                        modificationDate: savedFile.modificationDate
                    )
                }
                files.append(file)
                if file.fileSize == savedFile.size,
                   datesMatch(file.modificationDate, savedFile.modificationDate) {
                    isSamePhoto = true
                }
            }
            guard isSamePhoto else { return nil }

            let shot = Shot(
                source: source,
                baseName: savedShot.baseName,
                jpeg: files.first { $0.kind == .jpeg },
                raw: files.first { $0.kind == .raw },
                video: files.first { $0.kind == .video },
                variant: savedShot.variant
            )
            return (shot, savedShot.mode)
        }
        // A card pulled out during the check would look like deleted files.
        return isReadable() ? shots : nil
    }

    /// FAT and exFAT cards store local time, so macOS reports their dates
    /// shifted by whole time zone steps (multiples of 15 minutes, at most
    /// 26 hours) after travelling or a daylight saving change.
    static func datesMatch(_ lhs: Date?, _ rhs: Date?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        let difference = abs(lhs.timeIntervalSince(rhs))
        let step: TimeInterval = 15 * 60
        let tolerance: TimeInterval = 2
        let remainder = difference.truncatingRemainder(dividingBy: step)
        return difference <= 26 * 60 * 60 + tolerance && min(remainder, step - remainder) <= tolerance
    }
}

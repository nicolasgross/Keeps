import AppKit
import Foundation

/// Errors that prevent a card or folder from being scanned.
nonisolated enum CardScannerError: LocalizedError {
    case missingSource(URL)
    case notDirectory(URL)
    case unreadableSource(URL, detail: String)

    var errorDescription: String? {
        switch self {
        case .missingSource(let url):
            "“\(url.lastPathComponent)” no longer exists at \(url.path)."
        case .notDirectory(let url):
            "“\(url.lastPathComponent)” is not a folder or volume."
        case .unreadableSource(let url, let detail):
            "Could not read “\(url.lastPathComponent)”: \(detail)"
        }
    }
}

/// Photos and videos found on a card or folder.
nonisolated struct CardScanResult: Sendable {
    var files: [PhotoFile] = []
    /// Subfolders left out because the app has no permission to read them.
    var skippedFolders: [URL] = []
}

/// Finds removable volumes (SD cards) and scans them for photos and videos.
/// The card is only ever read from — nothing is written back to it.
nonisolated enum CardScanner {
    /// A volume that looks like a camera card (contains a DCIM folder).
    static func isCameraVolume(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("DCIM").path)
    }

    /// External/removable volumes only (SD cards, USB sticks).
    static func isExternal(_ url: URL) -> Bool {
        if let removable = try? url.resourceValues(forKeys: [.volumeIsRemovableKey]).volumeIsRemovable {
            return removable
        }
        return isCameraVolume(url)
    }

    /// Mounted volumes under /Volumes, best candidates first.
    static func candidateVolumes() -> [URL] {
        let volumesURL = URL(fileURLWithPath: "/Volumes")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: volumesURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let isDirectory = { (url: URL) -> Bool in
            var value: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &value)
            return exists && value.boolValue
        }

        // Only external/removable storage — internal disks and Recovery
        // stay out of the way. Volumes with a DCIM folder come first.
        return entries
            .filter { isDirectory($0) && Self.isExternal($0) }
            .sorted { a, b in
                let aHasDCIM = isCameraVolume(a)
                let bHasDCIM = isCameraVolume(b)
                if aHasDCIM != bHasDCIM { return aHasDCIM }
                return a.lastPathComponent < b.lastPathComponent
            }
    }

    /// The file at `url` with its size and date, or nil when it is neither a
    /// photo nor a video.
    static func photoFile(at url: URL) -> PhotoFile? {
        guard let kind = PhotoFile.kind(forExtension: url.pathExtension) else { return nil }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return PhotoFile(
            url: url,
            kind: kind,
            fileSize: values?.fileSize.map { Int64($0) },
            modificationDate: values?.contentModificationDate
        )
    }

    /// Sony keeps thumbnails and low-resolution copies of its videos in these
    /// folders. They are not the user's own files.
    private static func isCameraHelperFolder(_ url: URL) -> Bool {
        ["THMBNL", "SUB"].contains(url.lastPathComponent.uppercased())
            && url.deletingLastPathComponent().lastPathComponent.uppercased() == "M4ROOT"
            && (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    /// Recursively collects photo and video files on a volume, throwing
    /// a descriptive error when the volume is missing or cannot be read.
    /// Subfolders without read permission are skipped and reported. Any other
    /// error (such as a card pulled out mid-scan) fails the scan, so a partial
    /// result is never mistaken for deleted photos.
    nonisolated static func scanPhotos(on volume: URL) throws -> CardScanResult {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: volume.path, isDirectory: &isDirectory) else {
            throw CardScannerError.missingSource(volume)
        }
        guard isDirectory.boolValue else {
            throw CardScannerError.notDirectory(volume)
        }
        guard FileManager.default.isReadableFile(atPath: volume.path) else {
            throw CardScannerError.unreadableSource(volume, detail: "Permission denied.")
        }

        var result = CardScanResult()
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: volume,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles],
            errorHandler: { url, error in
                let isSource = url.standardizedFileURL.path == volume.standardizedFileURL.path
                if !isSource, (error as? CocoaError)?.code == .fileReadNoPermission {
                    result.skippedFolders.append(url)
                    return true
                }
                enumerationError = error
                return false
            }
        ) else {
            throw CardScannerError.unreadableSource(volume, detail: "Could not open the folder.")
        }

        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            if isCameraHelperFolder(url) {
                enumerator.skipDescendants()
            } else if let file = photoFile(at: url) {
                result.files.append(file)
            }
        }

        if let enumerationError {
            throw CardScannerError.unreadableSource(
                volume,
                detail: enumerationError.localizedDescription
            )
        }

        // Sort by base name so RAW+JPEG pairs of a shot sit next to each other.
        result.files.sort { $0.baseName < $1.baseName }
        return result
    }
}

/// Listens for NSWorkspace mount, unmount and rename notifications so the app
/// reacts when a card is inserted or ejected. Callbacks run on the main queue.
@MainActor
final class VolumeMonitor {
    var onVolumesChanged: (() -> Void)?
    private let center: NotificationCenter
    private var observers: [NSObjectProtocol] = []

    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.center = center
    }

    func start() {
        stop()
        let names: [Notification.Name] = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onVolumesChanged?()
                }
            }
        }
    }

    func stop() {
        for observer in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
    }
}

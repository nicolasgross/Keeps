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

/// Finds removable volumes (SD cards) and scans them for photos.
/// The card is only ever read from — nothing is written back to it.
nonisolated enum CardScanner {
    static let photoExtensions: Set<String> = PhotoFile.photoExtensions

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
                let aHasDCIM = FileManager.default.fileExists(atPath: a.appendingPathComponent("DCIM").path)
                let bHasDCIM = FileManager.default.fileExists(atPath: b.appendingPathComponent("DCIM").path)
                if aHasDCIM != bHasDCIM { return aHasDCIM }
                return a.lastPathComponent < b.lastPathComponent
            }
    }

    /// Recursively collects JPEG and RAW photo files on a volume, throwing
    /// a descriptive error when the volume is missing or cannot be read.
    nonisolated static func scanPhotos(on volume: URL) throws -> [PhotoFile] {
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

        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: volume,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            throw CardScannerError.unreadableSource(volume, detail: "Could not open the folder.")
        }

        var files: [PhotoFile] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            let ext = url.pathExtension.lowercased()
            guard photoExtensions.contains(ext) else { continue }
            let kind: PhotoFile.Kind = PhotoFile.jpegExtensions.contains(ext) ? .jpeg : .raw
            let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { Int64($0) }
            files.append(PhotoFile(url: url, kind: kind, fileSize: fileSize))
        }

        if let enumerationError {
            throw CardScannerError.unreadableSource(
                volume,
                detail: enumerationError.localizedDescription
            )
        }

        // Sort by base name so RAW+JPEG pairs of a shot sit next to each other.
        return files.sorted { $0.baseName < $1.baseName }
    }
}

/// Polls /Volumes so the app reacts when a card is inserted or ejected.
final class VolumeMonitor {
    private var timer: DispatchSourceTimer?
    var onVolumesChanged: (() -> Void)?

    func start() {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 2.0)
        timer.setEventHandler { [weak self] in
            self?.onVolumesChanged?()
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }
}

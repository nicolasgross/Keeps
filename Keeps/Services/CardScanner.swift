import Foundation

/// Finds removable volumes (SD cards) and scans them for photos.
/// The card is only ever read from — nothing is written back to it.
enum CardScanner {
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

    /// Recursively collects JPEG and RAW photo files on a volume.
    nonisolated static func scanPhotos(on volume: URL) -> [PhotoFile] {
        guard let enumerator = FileManager.default.enumerator(
            at: volume,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var files: [PhotoFile] = []
        for case let url as URL in enumerator {
            let ext = url.pathExtension.lowercased()
            guard photoExtensions.contains(ext) else { continue }
            let kind: PhotoFile.Kind = PhotoFile.jpegExtensions.contains(ext) ? .jpeg : .raw
            let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { Int64($0) }
            files.append(PhotoFile(url: url, kind: kind, fileSize: fileSize))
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

import AppKit

/// A single file copy in an export operation.
struct PhotoExportItem: Sendable {
    let source: URL
    let fileName: String
}

/// A file that could not be exported, and why.
struct PhotoExportFailure: Sendable, Identifiable {
    let id = UUID()
    let fileName: String
    let reason: String
}

/// Outcome of copying selected files to a user-chosen folder.
struct PhotoExportResult: Sendable {
    let destination: URL
    let exportedFiles: [String]
    let failedFiles: [PhotoExportFailure]
    var cancelled = false
    /// Files never attempted because the export was cancelled.
    var skippedCount = 0

    var exportedCount: Int { exportedFiles.count }
    var failedCount: Int { failedFiles.count }
    var requestedCount: Int { exportedCount + failedCount + skippedCount }
}

/// Finder and pasteboard actions for a shot's photo files.
enum PhotoFileActions {
    /// Opens Finder with the given files selected.
    static func showInFinder(_ files: [PhotoFile]) {
        let urls = files.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Copies the POSIX paths of the given files to the pasteboard.
    static func copyPaths(_ files: [PhotoFile]) {
        let paths = files.map(\.url.path).joined(separator: "\n")
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths, forType: .string)
    }

    /// Presents the standard open panel for choosing one or more photo folders.
    @MainActor
    static func choosePhotoFolders() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Presents the standard open panel for choosing an export destination.
    @MainActor
    static func chooseExportFolder(fileCount: Int) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export"
        panel.message = "Choose a folder to copy \(fileCount.counted("file")) into."
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Copies the given files into `directory`, preserving names and adding
    /// a numeric suffix when needed so two sources never overwrite each other.
    /// A shot's RAW and JPEG always get the same suffix, and files of different
    /// shots never end up looking like a pair.
    /// Cancelling the calling task stops before copying the next file.
    static func export(
        _ files: [PhotoFile],
        to directory: URL,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> PhotoExportResult {
        let items = files.map {
            PhotoExportItem(source: $0.url, fileName: $0.url.lastPathComponent)
        }
        let cancellation = CancellationFlag()
        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                PhotoExportWorker.exportItems(
                    items,
                    to: directory,
                    progress: progress,
                    isCancelled: { cancellation.isCancelled }
                )
            }.value
        } onCancel: {
            cancellation.cancel()
        }
    }
}

/// Performs file copies off the main actor.
nonisolated private enum PhotoExportWorker {
    static func exportItems(
        _ items: [PhotoExportItem],
        to directory: URL,
        progress: (@Sendable (Int, Int) -> Void)?,
        isCancelled: @Sendable () -> Bool
    ) -> PhotoExportResult {
        let fileManager = FileManager.default
        let total = items.count
        var completed = 0
        var exportedFiles: [String] = []
        var failedFiles: [PhotoExportFailure] = []
        let names = destinationNames(for: items, in: directory, fileManager: fileManager)
        var wasCancelled = false

        for (item, name) in zip(items, names) {
            if isCancelled() {
                wasCancelled = true
                break
            }
            let destination = directory.appendingPathComponent(name)
            do {
                try fileManager.copyItem(at: item.source, to: destination)
                exportedFiles.append(destination.lastPathComponent)
            } catch {
                failedFiles.append(PhotoExportFailure(
                    fileName: item.fileName,
                    reason: error.localizedDescription
                ))
            }
            completed += 1
            progress?(completed, total)
        }

        return PhotoExportResult(
            destination: directory,
            exportedFiles: exportedFiles,
            failedFiles: failedFiles,
            cancelled: wasCancelled,
            skippedCount: total - completed
        )
    }

    /// Chooses the exported name of every item, one shot at a time.
    private static func destinationNames(
        for items: [PhotoExportItem],
        in directory: URL,
        fileManager: FileManager
    ) -> [String] {
        struct ShotKey: Hashable {
            let folder: String
            let base: String
        }
        func base(_ index: Int) -> String { (items[index].fileName as NSString).deletingPathExtension }
        func ext(_ index: Int) -> String { (items[index].fileName as NSString).pathExtension }

        var shots: [ShotKey: [Int]] = [:]
        var order: [ShotKey] = []
        for index in items.indices {
            let key = ShotKey(
                folder: items[index].source.deletingLastPathComponent().path,
                base: base(index)
            )
            if shots[key] == nil { order.append(key) }
            shots[key, default: []].append(index)
        }

        var names = items.map(\.fileName)
        var usedBases: Set<String> = []
        for key in order {
            var pending = shots[key] ?? []
            while !pending.isEmpty {
                // Names differing only in case (A.jpg, A.JPG) would collide on
                // most Mac disks, so the second one gets its own suffix.
                var seen: Set<String> = []
                let group = pending.filter { seen.insert(ext($0).lowercased()).inserted }
                pending.removeAll { group.contains($0) }

                var candidate = key.base
                var suffix = 2
                func fileName(_ index: Int) -> String {
                    ext(index).isEmpty ? candidate : "\(candidate).\(ext(index))"
                }
                while usedBases.contains(candidate.lowercased())
                    || group.contains(where: {
                        fileManager.fileExists(atPath: directory.appendingPathComponent(fileName($0)).path)
                    }) {
                    candidate = "\(key.base) \(suffix)"
                    suffix += 1
                }
                usedBases.insert(candidate.lowercased())
                for index in group {
                    names[index] = fileName(index)
                }
            }
        }
        return names
    }
}

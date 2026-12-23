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

    var exportedCount: Int { exportedFiles.count }
    var failedCount: Int { failedFiles.count }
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

    /// Copies the given files into `directory`, preserving names and adding
    /// a numeric suffix when needed so two sources never overwrite each other.
    static func export(
        _ files: [PhotoFile],
        to directory: URL,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> PhotoExportResult {
        let items = files.map {
            PhotoExportItem(source: $0.url, fileName: $0.url.lastPathComponent)
        }
        return await Task.detached(priority: .userInitiated) {
            PhotoExportWorker.exportItems(items, to: directory, progress: progress)
        }.value
    }
}

/// Performs file copies off the main actor.
nonisolated private enum PhotoExportWorker {
    static func exportItems(
        _ items: [PhotoExportItem],
        to directory: URL,
        progress: (@Sendable (Int, Int) -> Void)?
    ) -> PhotoExportResult {
        let fileManager = FileManager.default
        let total = items.count
        var completed = 0
        var exportedFiles: [String] = []
        var failedFiles: [PhotoExportFailure] = []
        var reservedNames: Set<String> = []

        for item in items {
            let destination = uniqueDestinationURL(
                in: directory,
                fileName: item.fileName,
                reserved: &reservedNames,
                fileManager: fileManager
            )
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
            failedFiles: failedFiles
        )
    }

    private static func uniqueDestinationURL(
        in directory: URL,
        fileName: String,
        reserved: inout Set<String>,
        fileManager: FileManager
    ) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = fileName
        var index = 2

        func isTaken(_ name: String) -> Bool {
            reserved.contains(name.lowercased())
                || fileManager.fileExists(atPath: directory.appendingPathComponent(name).path)
        }

        while isTaken(candidate) {
            candidate = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            index += 1
        }
        reserved.insert(candidate.lowercased())
        return directory.appendingPathComponent(candidate)
    }
}

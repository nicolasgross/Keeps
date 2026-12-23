import Photos
import AppKit

/// Result of importing a batch of files into Photos.
struct PhotoImportResult: Sendable {
    let albumTitle: String
    let importedFiles: [String]
    let rejectedFiles: [String]
    var cancelled = false

    var importedCount: Int { importedFiles.count }
    var rejectedCount: Int { rejectedFiles.count }
    var hasIssues: Bool { !rejectedFiles.isEmpty }
}

/// Stages of a Photos import, reported to the UI for progress feedback.
nonisolated enum PhotoImportPhase: Sendable {
    /// Files are being queued as Photos asset creation requests.
    case addingFiles
    /// All files are queued; Photos is committing them to the library.
    /// This cannot be cancelled and may take a few seconds for large files.
    case savingToLibrary
}

/// Imports selected photo files into the Photos library, into a dedicated
/// album so they are easy to find (and iCloud Photos syncs them from there).
enum PhotoImporterError: LocalizedError {
    case libraryNotAvailable

    var errorDescription: String? {
        switch self {
        case .libraryNotAvailable:
            "Photos access was not granted. Enable Keeps in System Settings > Privacy & Security > Photos, then try importing again."
        }
    }
}

nonisolated enum PhotoImporter {
    static let defaultAlbumTitle = "Keeps"

    /// Imports the given files into `albumTitle`. Reports progress as
    /// (completed, total, phase) and returns which files succeeded or were
    /// rejected. Cancelling the calling task stops processing remaining files
    /// while they are being queued; the Photos commit itself cannot be
    /// cancelled.
    static func importFiles(
        _ files: [PhotoFile],
        albumTitle: String,
        progress: (@Sendable (Int, Int, PhotoImportPhase) -> Void)? = nil
    ) async throws -> PhotoImportResult {
        let cancellation = CancellationFlag()

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            // Album lookup/creation needs full Photos access. Asking for
            // read-write once avoids a second prompt after add-only access.
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard status == .authorized || status == .limited else {
                throw PhotoImporterError.libraryNotAvailable
            }
            try Task.checkCancellation()

            let trimmedTitle = albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveAlbumTitle = trimmedTitle.isEmpty ? defaultAlbumTitle : trimmedTitle

            let total = files.count
            var completed = 0
            var importedFiles: [String] = []
            var rejectedFiles: [String] = []
            var wasCancelled = false

            try await PHPhotoLibrary.shared().performChanges {
                if cancellation.isCancelled {
                    wasCancelled = true
                    return
                }

                var placeholders: [PHObjectPlaceholder] = []
                for file in files {
                    if cancellation.isCancelled {
                        wasCancelled = true
                        break
                    }
                    let name = file.url.lastPathComponent
                    let readable = FileManager.default.isReadableFile(atPath: file.url.path)
                    if readable,
                       let request = PHAssetChangeRequest
                        .creationRequestForAssetFromImage(atFileURL: file.url),
                       let placeholder = request.placeholderForCreatedAsset {
                        placeholders.append(placeholder)
                        importedFiles.append(name)
                    } else {
                        rejectedFiles.append(name)
                    }
                    completed += 1
                    progress?(completed, total, .addingFiles)
                }

                guard !placeholders.isEmpty else { return }
                // Everything is queued; the transaction now commits to the
                // Photos library, which can take a while with no granular
                // progress available from Photos.
                progress?(completed, total, .savingToLibrary)

                // Find (or create) the destination album only when there is
                // something to add, so cancelling early creates no empty album.
                let albumRequest: PHAssetCollectionChangeRequest
                let fetch = PHAssetCollection.fetchAssetCollections(
                    with: .album,
                    subtype: .any,
                    options: nil
                )
                var existing: PHAssetCollection?
                fetch.enumerateObjects { collection, _, stop in
                    if collection.localizedTitle == effectiveAlbumTitle {
                        existing = collection
                        stop.pointee = true
                    }
                }
                if let existing {
                    albumRequest = PHAssetCollectionChangeRequest(for: existing)!
                } else {
                    albumRequest = PHAssetCollectionChangeRequest
                        .creationRequestForAssetCollection(withTitle: effectiveAlbumTitle)
                }
                // addAssets expects an NSFastEnumeration; NSArray bridges Swift arrays.
                albumRequest.addAssets(placeholders as NSArray)
            }

            return PhotoImportResult(
                albumTitle: effectiveAlbumTitle,
                importedFiles: importedFiles,
                rejectedFiles: rejectedFiles,
                cancelled: wasCancelled || cancellation.isCancelled
            )
        } onCancel: {
            cancellation.cancel()
        }
    }
}

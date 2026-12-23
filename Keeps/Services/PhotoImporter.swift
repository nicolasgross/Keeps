import Photos
import AppKit

/// Result of importing a batch of files into Photos.
struct PhotoImportResult: Sendable {
    let albumTitle: String
    let importedFiles: [String]
    let rejectedFiles: [String]

    var importedCount: Int { importedFiles.count }
    var rejectedCount: Int { rejectedFiles.count }
    var hasIssues: Bool { !rejectedFiles.isEmpty }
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
    /// (completed, total) and returns which files succeeded or were rejected.
    static func importFiles(
        _ files: [PhotoFile],
        albumTitle: String,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> PhotoImportResult {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoImporterError.libraryNotAvailable
        }

        let trimmedTitle = albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveAlbumTitle = trimmedTitle.isEmpty ? defaultAlbumTitle : trimmedTitle

        let total = files.count
        var completed = 0
        var importedFiles: [String] = []
        var rejectedFiles: [String] = []

        try await PHPhotoLibrary.shared().performChanges {
            // Find (or create) the destination album.
            let albumRequest: PHAssetCollectionChangeRequest
            let fetch = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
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

            var placeholders: [PHObjectPlaceholder] = []
            for file in files {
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
                progress?(completed, total)
            }

            if !placeholders.isEmpty {
                // addAssets expects an NSFastEnumeration; NSArray bridges Swift arrays.
                albumRequest.addAssets(placeholders as NSArray)
            }
        }

        return PhotoImportResult(
            albumTitle: effectiveAlbumTitle,
            importedFiles: importedFiles,
            rejectedFiles: rejectedFiles
        )
    }
}

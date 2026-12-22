import Photos
import AppKit

/// Imports selected photo files into the Photos library, into a dedicated
/// album so they are easy to find (and iCloud Photos syncs them from there).
enum PhotoImporterError: LocalizedError {
    case libraryNotAvailable
    case rejectedFiles([String])

    var errorDescription: String? {
        switch self {
        case .libraryNotAvailable:
            "Photos access was not granted. Enable it in System Settings > Privacy & Security > Photos."
        case .rejectedFiles(let names):
            "Photos could not import: \(names.joined(separator: ", ")). These files may be corrupt or unsupported."
        }
    }
}

nonisolated enum PhotoImporter {
    static let albumTitle = "Keeps"

    /// Imports the given files. Reports progress as (completed, total).
    /// Throws if authorization is missing or files cannot be imported.
    static func importFiles(_ files: [PhotoFile],
                            progress: (@Sendable (Int, Int) -> Void)? = nil) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoImporterError.libraryNotAvailable
        }

        let total = files.count
        var completed = 0
        var rejected: [String] = []

        try await PHPhotoLibrary.shared().performChanges {
            // Find (or create) the destination album.
            let albumRequest: PHAssetCollectionChangeRequest
            let fetch = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            var existing: PHAssetCollection?
            fetch.enumerateObjects { collection, _, stop in
                if collection.localizedTitle == albumTitle {
                    existing = collection
                    stop.pointee = true
                }
            }
            if let existing {
                albumRequest = PHAssetCollectionChangeRequest(for: existing)!
            } else {
                albumRequest = PHAssetCollectionChangeRequest
                    .creationRequestForAssetCollection(withTitle: albumTitle)
            }

            var placeholders: [PHObjectPlaceholder] = []
            for file in files {
                if let request = PHAssetChangeRequest
                    .creationRequestForAssetFromImage(atFileURL: file.url),
                   let placeholder = request.placeholderForCreatedAsset {
                    placeholders.append(placeholder)
                } else {
                    rejected.append(file.url.lastPathComponent)
                }
                completed += 1
                progress?(completed, total)
            }

            if !placeholders.isEmpty {
                // addAssets expects an NSFastEnumeration; NSArray bridges Swift arrays.
                albumRequest.addAssets(placeholders as NSArray)
            }
        }

        if !rejected.isEmpty {
            throw PhotoImporterError.rejectedFiles(rejected)
        }
    }
}

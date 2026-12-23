import Photos

/// Result of importing a batch of files into Photos.
struct PhotoImportResult: Sendable {
    let albumTitle: String
    let importedFiles: [String]
    /// Files that were not imported, with the reason when Photos gave one.
    let rejectedFiles: [String]
    var cancelled = false
    /// Why imported files are in the library but not in the album, if so.
    var albumError: String? = nil
    /// Files never attempted because the import was cancelled.
    var skippedCount = 0
    /// URLs of the files that were added to the library.
    var importedURLs: Set<URL> = []

    var importedCount: Int { importedFiles.count }
    var rejectedCount: Int { rejectedFiles.count }
    var requestedCount: Int { importedCount + rejectedCount + skippedCount }
    var hasIssues: Bool { !rejectedFiles.isEmpty || albumError != nil }
}

/// Stages of a Photos import, reported to the UI for progress feedback.
nonisolated enum PhotoImportPhase: Sendable {
    /// Files are being added to the library in small batches.
    case addingFiles
    /// The imported files are being added to the album. Cannot be cancelled.
    case savingToLibrary
}

/// Imports selected photo files into the Photos library, into a dedicated
/// album so they are easy to find (and iCloud Photos syncs them from there).
nonisolated enum PhotoImporterError: LocalizedError {
    case libraryNotAvailable
    case albumNotWritable(String)
    case importedAssetsNotFound

    var errorDescription: String? {
        switch self {
        case .libraryNotAvailable:
            "Photos access was not granted. Enable Keeps in System Settings > Privacy & Security > Photos, then try importing again."
        case .albumNotWritable(let title):
            "Photos does not allow adding to the album “\(title)”. Choose another destination album in Settings."
        case .importedAssetsNotFound:
            "The imported photos could not be found in the library."
        }
    }
}

/// The Photos operations an import needs; replaceable in tests.
nonisolated protocol PhotoImportLibrary: Sendable {
    /// Throws when an album with this title exists but cannot be added to.
    func checkAlbum(titled title: String) throws
    /// Adds the files in one all-or-nothing transaction. Returns one entry per
    /// file: the new asset's identifier, or nil if Photos can't use the file.
    func addAssets(at urls: [URL]) async throws -> [String?]
    /// Adds assets to the titled album, creating it when there is none.
    func addAssets(_ identifiers: [String], toAlbumTitled title: String) async throws
}

nonisolated enum PhotoImporter {
    static let defaultAlbumTitle = "Keeps"

    /// Files per Photos transaction. Small enough that cancelling is quick
    /// and that a rejected batch is cheap to retry file by file.
    static let batchSize = 10

    /// Asks for Photos access, then imports the files into `albumTitle`.
    static func importFiles(
        _ files: [PhotoFile],
        albumTitle: String,
        progress: (@Sendable (Int, Int, PhotoImportPhase) -> Void)? = nil
    ) async throws -> PhotoImportResult {
        try Task.checkCancellation()
        // Album lookup/creation needs full Photos access. Asking for
        // read-write once avoids a second prompt after add-only access.
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw PhotoImporterError.libraryNotAvailable
        }
        return try await importFiles(
            files,
            albumTitle: albumTitle,
            into: SystemPhotoLibrary(),
            progress: progress
        )
    }

    /// Imports the given files into `albumTitle`. Reports progress as
    /// (completed, total, phase) and returns which files succeeded or were
    /// rejected. Cancelling the calling task stops before the next batch;
    /// files already imported are still added to the album.
    static func importFiles(
        _ files: [PhotoFile],
        albumTitle: String,
        into library: some PhotoImportLibrary,
        progress: (@Sendable (Int, Int, PhotoImportPhase) -> Void)? = nil
    ) async throws -> PhotoImportResult {
        try Task.checkCancellation()
        let trimmedTitle = albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmedTitle.isEmpty ? defaultAlbumTitle : trimmedTitle
        // Check first, so an unusable album doesn't leave stray imports behind.
        try library.checkAlbum(titled: title)

        var identifiers: [String] = []
        var importedFiles: [String] = []
        var importedURLs: Set<URL> = []
        var rejectedFiles: [String] = []
        var wasCancelled = false

        func record(_ batch: [PhotoFile], _ results: [String?]) {
            for (file, identifier) in zip(batch, results) {
                let name = file.url.lastPathComponent
                if let identifier {
                    identifiers.append(identifier)
                    importedFiles.append(name)
                    importedURLs.insert(file.url)
                } else {
                    rejectedFiles.append(name)
                }
            }
            progress?(importedFiles.count + rejectedFiles.count, files.count, .addingFiles)
        }

        importing: for start in stride(from: 0, to: files.count, by: batchSize) {
            if Task.isCancelled {
                wasCancelled = true
                break
            }
            let batch = Array(files[start..<min(start + batchSize, files.count)])
            do {
                record(batch, try await library.addAssets(at: batch.map(\.url)))
            } catch {
                // One bad file fails its whole transaction, so nothing from this
                // batch was added. Retry singly to find it and keep the rest.
                for file in batch {
                    if Task.isCancelled {
                        wasCancelled = true
                        break importing
                    }
                    do {
                        record([file], try await library.addAssets(at: [file.url]))
                    } catch {
                        rejectedFiles.append("\(file.url.lastPathComponent) — \(error.localizedDescription)")
                        progress?(importedFiles.count + rejectedFiles.count, files.count, .addingFiles)
                    }
                }
            }
        }

        // Only touch the album when there is something to add, so cancelling
        // early creates no empty album.
        var albumError: String?
        if !identifiers.isEmpty {
            progress?(importedFiles.count + rejectedFiles.count, files.count, .savingToLibrary)
            do {
                try await library.addAssets(identifiers, toAlbumTitled: title)
            } catch {
                albumError = error.localizedDescription
            }
        }

        return PhotoImportResult(
            albumTitle: title,
            importedFiles: importedFiles,
            rejectedFiles: rejectedFiles,
            cancelled: wasCancelled,
            albumError: albumError,
            skippedCount: files.count - importedFiles.count - rejectedFiles.count,
            importedURLs: importedURLs
        )
    }

    /// What is known about an existing album with the requested title.
    struct AlbumCandidate: Equatable {
        let isShared: Bool
        let canAddPhotos: Bool
    }

    /// Picks the album to import into: the user's own album first, then a
    /// shared one. Returns nil when a new album should be created, and throws
    /// when albums with the title exist but none of them accepts photos.
    static func albumIndex(among candidates: [AlbumCandidate], title: String) throws -> Int? {
        if candidates.isEmpty { return nil }
        if let own = candidates.firstIndex(where: { $0.canAddPhotos && !$0.isShared }) { return own }
        if let shared = candidates.firstIndex(where: \.canAddPhotos) { return shared }
        throw PhotoImporterError.albumNotWritable(title)
    }
}

/// The user's real Photos library.
nonisolated private struct SystemPhotoLibrary: PhotoImportLibrary {
    func checkAlbum(titled title: String) throws {
        _ = try album(titled: title)
    }

    func addAssets(at urls: [URL]) async throws -> [String?] {
        var identifiers: [String?] = []
        try await PHPhotoLibrary.shared().performChanges {
            identifiers = urls.map { url in
                guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
                return PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)?
                    .placeholderForCreatedAsset?.localIdentifier
            }
        }
        return identifiers
    }

    func addAssets(_ identifiers: [String], toAlbumTitled title: String) async throws {
        let album = try album(titled: title)
        // Fetch results have their own order; restore the import order.
        var assetsByID: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            .enumerateObjects { asset, _, _ in assetsByID[asset.localIdentifier] = asset }
        let assets = identifiers.compactMap { assetsByID[$0] }
        guard assets.count == identifiers.count else {
            throw PhotoImporterError.importedAssetsNotFound
        }

        var albumWasUnavailable = false
        try await PHPhotoLibrary.shared().performChanges {
            let request: PHAssetCollectionChangeRequest?
            if let album {
                request = PHAssetCollectionChangeRequest(for: album)
            } else {
                request = .creationRequestForAssetCollection(withTitle: title)
            }
            guard let request else {
                albumWasUnavailable = true
                return
            }
            // addAssets expects an NSFastEnumeration; NSArray bridges Swift arrays.
            request.addAssets(assets as NSArray)
        }
        if albumWasUnavailable {
            throw PhotoImporterError.albumNotWritable(title)
        }
    }

    private func album(titled title: String) throws -> PHAssetCollection? {
        var matches: [PHAssetCollection] = []
        // Ask for shared albums explicitly as well, so they are always found.
        for subtype in [PHAssetCollectionSubtype.any, .albumCloudShared] {
            PHAssetCollection.fetchAssetCollections(with: .album, subtype: subtype, options: nil)
                .enumerateObjects { collection, _, _ in
                    if collection.localizedTitle == title, !matches.contains(collection) {
                        matches.append(collection)
                    }
                }
        }
        // Changing an album that doesn't permit it raises an exception, so
        // only albums that report support for adding are ever used.
        let candidates = matches.map {
            PhotoImporter.AlbumCandidate(
                isShared: $0.assetCollectionSubtype == .albumCloudShared,
                canAddPhotos: $0.canPerform(.addContent)
            )
        }
        return try PhotoImporter.albumIndex(among: candidates, title: title).map { matches[$0] }
    }
}

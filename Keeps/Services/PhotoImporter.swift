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

/// One photo or video to create in the library.
nonisolated struct PhotoImportItem: Sendable {
    /// A single file, or a RAW+JPEG (or HEIF) pair with the JPEG or HEIF first.
    let files: [PhotoFile]
}

/// Stages of a Photos import, reported to the UI for progress feedback.
nonisolated enum PhotoImportPhase: Sendable {
    /// Files are being added to the library in small batches.
    case addingFiles
    /// The imported files are being added to the album. Cannot be cancelled.
    case savingToLibrary
}

/// Imports selected photo and video files into the Photos library, into a dedicated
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
            "Photos does not allow adding to the album “\(title)”. Choose another album."
        case .importedAssetsNotFound:
            "The imported photos could not be found in the library."
        }
    }
}

/// The Photos operations an import needs; replaceable in tests.
nonisolated protocol PhotoImportLibrary: Sendable {
    /// Asks for access to the library; throws when it is not granted.
    func requestAccess() async throws
    /// Titles of the albums that photos can be added to, sorted as Finder
    /// sorts names. Needs access.
    func albumTitles() -> [String]
    /// Throws when an album with this title exists but cannot be added to.
    func checkAlbum(titled title: String) throws
    /// Adds the items in one all-or-nothing transaction. Returns one entry per
    /// item: the new asset's identifier, or nil if Photos can't use a file of it.
    func addAssets(at items: [PhotoImportItem]) async throws -> [String?]
    /// Adds assets to the titled album, creating it when there is none.
    func addAssets(_ identifiers: [String], toAlbumTitled title: String) async throws
}

nonisolated enum PhotoImporter {
    static let defaultAlbumTitle = "Keeps"

    /// An album title without surrounding whitespace, the form in which
    /// titles are compared and created.
    static func trimmed(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The album an entered or stored title stands for: a blank one means “Keeps”.
    static func albumTitle(from title: String) -> String {
        let title = trimmed(title)
        return title.isEmpty ? defaultAlbumTitle : title
    }

    /// Items per Photos transaction. Small enough that cancelling is quick
    /// and that a rejected batch is cheap to retry file by file.
    static let batchSize = 10

    /// Splits the items into transactions, keeping their order. Videos can be
    /// many GB, so each gets one of its own to keep progress and Cancel useful.
    private static func batches(_ items: [PhotoImportItem]) -> [[PhotoImportItem]] {
        var batches: [[PhotoImportItem]] = []
        var photos: [PhotoImportItem] = []
        func closePhotoBatch() {
            guard !photos.isEmpty else { return }
            batches.append(photos)
            photos = []
        }
        for item in items {
            if item.files.contains(where: { $0.kind == .video }) {
                closePhotoBatch()
                batches.append([item])
            } else {
                photos.append(item)
                if photos.count == batchSize {
                    closePhotoBatch()
                }
            }
        }
        closePhotoBatch()
        return batches
    }

    /// Asks for access to the library, then imports the given items into
    /// `albumTitle`. Reports progress as
    /// (completed, total, phase), counting files, and returns which files
    /// succeeded or were rejected. A pair Photos refuses is retried file by
    /// file until one of them is added. Cancelling the calling task stops
    /// before the next batch; files already imported are still added to the album.
    static func importFiles(
        _ items: [PhotoImportItem],
        albumTitle: String,
        into library: some PhotoImportLibrary,
        progress: (@Sendable (Int, Int, PhotoImportPhase) -> Void)? = nil
    ) async throws -> PhotoImportResult {
        try Task.checkCancellation()
        try await library.requestAccess()
        try Task.checkCancellation()
        let title = self.albumTitle(from: albumTitle)
        // Check first, so an unusable album doesn't leave stray imports behind.
        try library.checkAlbum(titled: title)

        let fileCount = items.reduce(0) { $0 + $1.files.count }
        var identifiers: [String] = []
        var importedFiles: [String] = []
        var importedURLs: Set<URL> = []
        var rejectedFiles: [String] = []
        var wasCancelled = false

        func report(_ phase: PhotoImportPhase) {
            progress?(importedFiles.count + rejectedFiles.count, fileCount, phase)
        }

        func accept(_ item: PhotoImportItem, as identifier: String) {
            identifiers.append(identifier)
            importedFiles += item.files.map(\.url.lastPathComponent)
            importedURLs.formUnion(item.files.map(\.url))
        }

        func reject(_ file: PhotoFile, because error: Error?) {
            let name = file.url.lastPathComponent
            rejectedFiles.append(error.map { "\(name) — \($0.localizedDescription)" } ?? name)
        }

        // Records what a transaction said about one item.
        func record(_ item: PhotoImportItem, _ identifier: String?, error: Error? = nil) async {
            if let identifier {
                accept(item, as: identifier)
            } else if item.files.count == 1 {
                reject(item.files[0], because: error)
            } else {
                await importSingly(item, pairError: error)
            }
        }

        // Keeps the usable file of a refused pair: tries its files in order and
        // stops at the first success, so nothing is added twice. Cancelling
        // leaves the files not tried yet unattempted.
        func importSingly(_ pair: PhotoImportItem, pairError: Error?) async {
            var isImported = false
            for file in pair.files {
                if !isImported, Task.isCancelled {
                    wasCancelled = true
                    return
                }
                let single = PhotoImportItem(files: [file])
                var identifier: String?
                var failure = pairError
                if !isImported {
                    do {
                        identifier = try await library.addAssets(at: [single]).first ?? nil
                    } catch {
                        failure = pairError ?? error
                    }
                }
                if let identifier {
                    accept(single, as: identifier)
                    isImported = true
                } else {
                    reject(file, because: failure)
                }
            }
        }

        importing: for batch in batches(items) {
            if Task.isCancelled {
                wasCancelled = true
                break
            }
            do {
                let results = try await library.addAssets(at: batch)
                for (item, identifier) in zip(batch, results) {
                    await record(item, identifier)
                }
                report(.addingFiles)
            } catch {
                // An item that had a transaction to itself is not tried again.
                if batch.count == 1 {
                    await record(batch[0], nil, error: error)
                    report(.addingFiles)
                    continue
                }
                // One bad file fails its whole transaction, so nothing from this
                // batch was added. Retry singly to find it and keep the rest.
                for item in batch {
                    if Task.isCancelled {
                        wasCancelled = true
                        break importing
                    }
                    do {
                        await record(item, try await library.addAssets(at: [item]).first ?? nil)
                    } catch {
                        await record(item, nil, error: error)
                    }
                    report(.addingFiles)
                }
            }
        }

        // Only touch the album when there is something to add, so cancelling
        // early creates no empty album.
        var albumError: String?
        if !identifiers.isEmpty {
            report(.savingToLibrary)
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
            skippedCount: fileCount - importedFiles.count - rejectedFiles.count,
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
nonisolated struct SystemPhotoLibrary: PhotoImportLibrary {
    func requestAccess() async throws {
        // Album lookup/creation needs full Photos access. Asking for
        // read-write once avoids a second prompt after add-only access.
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw PhotoImporterError.libraryNotAvailable
        }
    }

    func albumTitles() -> [String] {
        let titles = albums()
            .filter { $0.canPerform(.addContent) }
            .map { PhotoImporter.trimmed($0.localizedTitle ?? "") }
            .filter { !$0.isEmpty }
        return Set(titles).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func checkAlbum(titled title: String) throws {
        _ = try album(titled: title)
    }

    func addAssets(at items: [PhotoImportItem]) async throws -> [String?] {
        var identifiers: [String?] = []
        try await PHPhotoLibrary.shared().performChanges {
            identifiers = items.map { item in
                let urls = item.files.map(\.url)
                guard urls.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else { return nil }
                let request: PHAssetChangeRequest?
                if urls.count == 1 {
                    request = item.files[0].kind == .video
                        ? .creationRequestForAssetFromVideo(atFileURL: urls[0])
                        : .creationRequestForAssetFromImage(atFileURL: urls[0])
                } else {
                    // Resources are copied by default, so the card keeps its files.
                    let pair = PHAssetCreationRequest.forAsset()
                    pair.addResource(with: .photo, fileURL: urls[0], options: nil)
                    pair.addResource(with: .alternatePhoto, fileURL: urls[1], options: nil)
                    request = pair
                }
                return request?.placeholderForCreatedAsset?.localIdentifier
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

    /// Every album of the user, including shared ones.
    private func albums() -> [PHAssetCollection] {
        var albums: [PHAssetCollection] = []
        // Ask for shared albums explicitly as well, so they are always found.
        for subtype in [PHAssetCollectionSubtype.any, .albumCloudShared] {
            PHAssetCollection.fetchAssetCollections(with: .album, subtype: subtype, options: nil)
                .enumerateObjects { collection, _, _ in
                    if !albums.contains(collection) {
                        albums.append(collection)
                    }
                }
        }
        return albums
    }

    private func album(titled title: String) throws -> PHAssetCollection? {
        let matches = albums().filter { PhotoImporter.trimmed($0.localizedTitle ?? "") == title }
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

import Foundation
import Observation

/// Central app state: the current card, its shots, pick marks,
/// per-shot import overrides, and the import workflow.
@Observable
final class GalleryModel {
    /// Keys for persisted settings, shared between `init()` and property observers.
    private enum DefaultsKey {
        static let defaultImportMode = "defaultImportMode"
        static let albumTitle = "albumTitle"
        static let folderSources = "folderSources"
        static let sortOrder = "sortOrder"
        static let sortAscending = "sortAscending"
        static let thumbnailSize = "thumbnailSize"
        static let thumbnailFormat = "thumbnailFormat"
    }

    // MARK: Settings

    /// Default import mode for new shots. Persisted across launches.
    var defaultImportMode: ImportMode = .both {
        didSet {
            UserDefaults.standard.set(defaultImportMode.rawValue, forKey: DefaultsKey.defaultImportMode)
        }
    }

    /// Destination album in Photos. Persisted across launches.
    var albumTitle: String = PhotoImporter.defaultAlbumTitle {
        didSet {
            UserDefaults.standard.set(albumTitle, forKey: DefaultsKey.albumTitle)
        }
    }

    /// Album name actually used for imports, falling back to “Keeps” when
    /// the field is empty or only whitespace.
    var effectiveAlbumTitle: String {
        let trimmed = albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? PhotoImporter.defaultAlbumTitle : trimmed
    }

    /// Gallery ordering, persisted across launches.
    var sortOrder: SortOrder = .name {
        didSet {
            UserDefaults.standard.set(sortOrder.rawValue, forKey: DefaultsKey.sortOrder)
        }
    }

    /// Sort direction, persisted across launches.
    var sortAscending: Bool = true {
        didSet {
            UserDefaults.standard.set(sortAscending, forKey: DefaultsKey.sortAscending)
        }
    }

    /// Supported range for the gallery thumbnail width, in points.
    static let thumbnailSizeRange: ClosedRange<Double> = 100...400

    /// Gallery thumbnail width in points; cell height follows a 3:2 ratio.
    /// Persisted across launches.
    var thumbnailSize: Double = 225 {
        didSet {
            UserDefaults.standard.set(thumbnailSize, forKey: DefaultsKey.thumbnailSize)
        }
    }

    /// File used for thumbnails when a shot has both JPEG and RAW.
    /// Persisted across launches; JPEG is the default.
    var thumbnailFormat: ThumbnailFormat = .jpeg {
        didSet {
            UserDefaults.standard.set(thumbnailFormat.rawValue, forKey: DefaultsKey.thumbnailFormat)
        }
    }

    // MARK: Navigation & notices

    /// Whether the sidebar is showing the Selected Photos overview instead
    /// of a card or folder. Kept in the model so menu commands can navigate.
    var showingSelectedPhotos = false

    /// Whether the Help sheet is presented.
    var showsHelp = false

    /// Brief, non-modal success/status message shown as a toast.
    var statusNotice: StatusNotice?
    private var statusNoticeTask: Task<Void, Never>?

    // MARK: Card state

    private let volumeMonitor = VolumeMonitor()
    var volumes: [URL] = []
    var selectedVolume: URL?
    /// Folders the user picked as alternative photo sources.
    var folderSources: [URL] = [] {
        didSet {
            UserDefaults.standard.set(
                folderSources.map(\.path),
                forKey: DefaultsKey.folderSources
            )
        }
    }
    var shots: [Shot] = []
    var shotDates: [Shot.ID: Date] = [:]
    var isScanning = false
    var isRefreshing = false
    /// Human-readable reason the selected card or folder could not be read.
    var scanError: String?
    private var scanTask: Task<Void, Never>?
    private var datesTask: Task<Void, Never>?

    /// Every shot scanned this session, across all cards and folders,
    /// so selections from other locations stay available when switching.
    private var knownShots: [Shot.ID: Shot] = [:]

    // MARK: Curation state (per session, never written to the card)

    /// Shots marked with a heart, across all scanned locations.
    var pickedShots: Set<Shot.ID> = []

    /// Per-shot import mode overrides; shots without an entry use the default.
    var modeOverrides: [Shot.ID: ImportMode] = [:]

    // MARK: Gallery selection (session UI state)

    /// Shots selected in the thumbnail grid.
    var gallerySelectedShotIDs: Set<Shot.ID> = []
    /// The active shot used as the starting point for keyboard navigation.
    var galleryCurrentShotID: Shot.ID?
    /// Fixed anchor for Shift-click and Shift-arrow range selection.
    var gallerySelectionAnchorID: Shot.ID?

    // MARK: Import state

    var isImporting = false
    var importCompleted = 0
    var importTotal = 0
    var importPhase: PhotoImportPhase = .addingFiles
    var importError: String?
    var importResult: PhotoImportResult?
    var lastImportSummary: String?
    private var importTask: Task<Void, Never>?

    var isExporting = false
    var exportCompleted = 0
    var exportTotal = 0
    var exportResult: PhotoExportResult?
    private var exportTask: Task<Void, Never>?

    /// True while an import or export is running.
    var isTransferring: Bool { isImporting || isExporting }

    init() {
        if let stored = UserDefaults.standard.string(forKey: DefaultsKey.defaultImportMode),
           let mode = ImportMode(rawValue: stored) {
            defaultImportMode = mode
        }
        if let storedAlbum = UserDefaults.standard.string(forKey: DefaultsKey.albumTitle) {
            albumTitle = storedAlbum
        }
        let paths = UserDefaults.standard.stringArray(forKey: DefaultsKey.folderSources) ?? []
        folderSources = paths.map { URL(fileURLWithPath: $0) }
        if let stored = UserDefaults.standard.string(forKey: DefaultsKey.sortOrder),
           let order = SortOrder(rawValue: stored) {
            sortOrder = order
        }
        sortAscending = UserDefaults.standard.object(forKey: DefaultsKey.sortAscending) as? Bool ?? true
        let storedSize = UserDefaults.standard.object(forKey: DefaultsKey.thumbnailSize) as? Double ?? 225
        thumbnailSize = min(max(storedSize, Self.thumbnailSizeRange.lowerBound),
                            Self.thumbnailSizeRange.upperBound)
        if let storedFormat = UserDefaults.standard.string(forKey: DefaultsKey.thumbnailFormat),
           let format = ThumbnailFormat(rawValue: storedFormat) {
            thumbnailFormat = format
        }
    }

    /// Shots in the current sort order and direction. Shots whose date
    /// has not loaded yet always fall to the end, regardless of direction.
    var sortedShots: [Shot] {
        let asc = sortAscending
        return shots.sorted { a, b in
            switch sortOrder {
            case .name:
                return asc ? a.baseName < b.baseName : a.baseName > b.baseName
            case .date:
                switch (shotDates[a.id], shotDates[b.id]) {
                case let (x?, y?):
                    if x != y { return asc ? x < y : x > y }
                    return a.baseName < b.baseName
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    return a.baseName < b.baseName
                }
            }
        }
    }

    // MARK: Folder sources

    private func addFolderSource(_ url: URL) {
        guard !folderSources.contains(url) else { return }
        folderSources.append(url)
    }

    /// Adds one or more chosen folders and selects the first one.
    func addFolderSources(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        for url in urls {
            addFolderSource(url)
        }
        showingSelectedPhotos = false
        selectVolume(urls[0])
    }

    /// Whether a persisted folder source no longer exists or is not a folder.
    func isFolderMissing(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return !exists || !isDirectory.boolValue
    }

    func removeFolderSource(_ url: URL) {
        folderSources.removeAll { $0 == url }
        removePicks(from: [url])
        if selectedVolume == url {
            selectVolume(nil)
        }
    }

    /// Drops picks and per-shot overrides from locations that are gone.
    private func removePicks(from sources: [URL]) {
        let removed = pickedShots.filter { shotID in
            sources.contains { shotID.source == $0 }
        }
        for id in removed {
            pickedShots.remove(id)
            modeOverrides[id] = nil
        }
    }

    // MARK: Volumes

    func startMonitoring() {
        ThumbnailService.maintainCacheIfNeeded()
        refreshVolumes()
        volumeMonitor.onVolumesChanged = { [weak self] in
            self?.refreshVolumes()
        }
        volumeMonitor.start()
    }

    func stopMonitoring() {
        volumeMonitor.stop()
    }

    func refreshVolumes() {
        let newVolumes = CardScanner.candidateVolumes()
        guard newVolumes != volumes else { return }
        let ejectedVolumes = volumes.filter { !newVolumes.contains($0) }
        volumes = newVolumes

        // If the open card was ejected, reset the session
        // (folder sources are not volumes and stay selectable).
        if let selectedVolume,
           !newVolumes.contains(selectedVolume),
           !folderSources.contains(selectedVolume) {
            selectVolume(nil)
        }

        // Picks from an ejected card or removed folder can no longer be imported.
        removePicks(from: ejectedVolumes)

        // Open a camera card automatically when nothing is selected,
        // so inserting the SD card is all the user has to do.
        if selectedVolume == nil,
           let camera = newVolumes.first(where: CardScanner.isCameraVolume) {
            selectVolume(camera)
        }
    }

    // MARK: Scanning

    func selectVolume(_ volume: URL?) {
        selectedVolume = volume
        shots = []
        scanError = nil
        clearGallerySelection()
        // Picks, mode overrides and cached dates are intentionally kept:
        // the user can curate across several cards and folders before importing.
        scanTask?.cancel()
        scanTask = nil
        datesTask?.cancel()
        datesTask = nil
        isRefreshing = false
        guard let volume else {
            isScanning = false
            return
        }

        isScanning = true
        scanTask = Task { [weak self] in
            await self?.scan(volume)
        }
    }

    /// Re-scans the selected card or folder for files added or removed
    /// since it was opened, keeping the current gallery visible meanwhile.
    func refreshSelectedSource() {
        refreshVolumes()
        guard let volume = selectedVolume, !isScanning, !isRefreshing else { return }

        isRefreshing = true
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            await self?.scan(volume)
        }
    }

    private enum ScanOutcome: Sendable {
        case success([PhotoFile])
        case failure(String)
    }

    private func scan(_ volume: URL) async {
        let outcome = await Task.detached(priority: .userInitiated) { () -> ScanOutcome in
            do {
                return .success(try CardScanner.scanPhotos(on: volume))
            } catch {
                return .failure(error.localizedDescription)
            }
        }.value
        guard !Task.isCancelled, selectedVolume == volume else { return }

        isScanning = false
        isRefreshing = false
        scanTask = nil

        switch outcome {
        case .success(let scanned):
            scanError = nil
            let grouped = Self.groupShots(scanned, source: volume)
            shots = grouped
            for shot in grouped {
                knownShots[shot.id] = shot
            }
            reconcileSource(volume, with: grouped)
            loadDates(for: grouped, source: volume)
        case .failure(let message):
            datesTask?.cancel()
            datesTask = nil
            scanError = message
            shots = []
        }
        pruneGallerySelection()
    }

    /// Drops picks, overrides and cached metadata for shots that no longer
    /// exist in a re-scanned source.
    private func reconcileSource(_ source: URL, with grouped: [Shot]) {
        let currentIDs = Set(grouped.map(\.id))
        let staleIDs = knownShots.keys.filter { $0.source == source && !currentIDs.contains($0) }
        for id in staleIDs {
            knownShots[id] = nil
            pickedShots.remove(id)
            modeOverrides[id] = nil
            shotDates[id] = nil
        }
    }

    /// Groups scanned files into shots (one JPEG + one RAW per base name).
    static func groupShots(_ files: [PhotoFile], source: URL) -> [Shot] {
        let grouped = Dictionary(grouping: files, by: \.baseName)
        return grouped.keys.sorted().map { key in
            let group = grouped[key]!
            return Shot(
                source: source,
                baseName: key,
                jpeg: group.first { $0.kind == .jpeg },
                raw: group.first { $0.kind == .raw }
            )
        }
    }

    /// Fetches capture dates for all shots in the background. A newer scan or
    /// source switch cancels the previous batch so stale dates are not written.
    private func loadDates(for shots: [Shot], source: URL) {
        datesTask?.cancel()
        datesTask = Task { [weak self] in
            await withTaskGroup(of: (Shot.ID, Date?).self) { group in
                for shot in shots {
                    guard let file = shot.thumbnailFile else { continue }
                    group.addTask {
                        (shot.id, await MetadataService.captureDate(for: file))
                    }
                }
                for await (id, date) in group {
                    guard !Task.isCancelled,
                          let self,
                          let date,
                          self.selectedVolume == source else { continue }
                    self.shotDates[id] = date
                }
            }
        }
    }

    // MARK: Picks & modes

    func isPicked(_ shot: Shot) -> Bool {
        pickedShots.contains(shot.id)
    }

    func togglePick(_ shot: Shot) {
        if pickedShots.contains(shot.id) {
            pickedShots.remove(shot.id)
        } else {
            pickedShots.insert(shot.id)
        }
    }

    /// The import mode for a shot: its override if valid for the files
    /// present, else the default if valid, else the only available mode.
    func effectiveMode(for shot: Shot) -> ImportMode {
        let available = shot.availableModes
        if let override = modeOverrides[shot.id], available.contains(override) {
            return override
        }
        if available.contains(defaultImportMode) {
            return defaultImportMode
        }
        return available.first ?? .both
    }

    func setModeOverride(_ mode: ImportMode?, for shot: Shot) {
        if let mode {
            modeOverrides[shot.id] = mode
        } else {
            modeOverrides[shot.id] = nil
        }
    }

    // MARK: Gallery selection

    /// Selects only `shot` in the thumbnail grid.
    func selectGalleryShot(_ shot: Shot) {
        gallerySelectedShotIDs = [shot.id]
        galleryCurrentShotID = shot.id
        gallerySelectionAnchorID = shot.id
    }

    /// Toggles one shot in the selection (Command-click).
    func toggleGallerySelection(_ shot: Shot) {
        if gallerySelectedShotIDs.contains(shot.id) {
            gallerySelectedShotIDs.remove(shot.id)
            if galleryCurrentShotID == shot.id {
                galleryCurrentShotID = gallerySelectionAnchorID.flatMap {
                    gallerySelectedShotIDs.contains($0) ? $0 : nil
                } ?? sortedShots.first { gallerySelectedShotIDs.contains($0.id) }?.id
            }
            if let anchor = gallerySelectionAnchorID,
               !gallerySelectedShotIDs.contains(anchor) {
                gallerySelectionAnchorID = galleryCurrentShotID
            }
        } else {
            gallerySelectedShotIDs.insert(shot.id)
            galleryCurrentShotID = shot.id
            if gallerySelectionAnchorID == nil {
                gallerySelectionAnchorID = shot.id
            }
        }
    }

    /// Selects the contiguous range from the anchor to `shot` (Shift-click).
    func extendGallerySelection(to shot: Shot) {
        let shots = sortedShots
        guard let targetIndex = shots.firstIndex(where: { $0.id == shot.id }) else { return }
        let anchorID = gallerySelectionAnchorID ?? galleryCurrentShotID ?? shot.id
        let anchorIndex = shots.firstIndex(where: { $0.id == anchorID }) ?? targetIndex
        gallerySelectionAnchorID = shots[anchorIndex].id
        let bounds = min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)
        gallerySelectedShotIDs = Set(shots[bounds].map(\.id))
        galleryCurrentShotID = shot.id
    }

    /// Selects every shot in the current source (⌘A).
    func selectAllGalleryShots() {
        let shots = sortedShots
        guard let first = shots.first else { return }
        gallerySelectedShotIDs = Set(shots.map(\.id))
        if let current = galleryCurrentShotID,
           gallerySelectedShotIDs.contains(current) {
            gallerySelectionAnchorID = current
        } else {
            galleryCurrentShotID = first.id
            gallerySelectionAnchorID = first.id
        }
    }

    /// Moves the active shot by `delta` positions in the sorted grid.
    /// With `extending`, keeps the anchor and extends the selection range.
    /// Returns false when there is nowhere to move.
    @discardableResult
    func moveGallerySelection(by delta: Int, extending: Bool) -> Bool {
        let shots = sortedShots
        guard let first = shots.first else { return false }
        guard let currentID = galleryCurrentShotID,
              let currentIndex = shots.firstIndex(where: { $0.id == currentID }) else {
            selectGalleryShot(first)
            return true
        }
        let targetIndex = currentIndex + delta
        guard shots.indices.contains(targetIndex) else { return false }
        let targetID = shots[targetIndex].id

        if extending {
            let anchorID = gallerySelectionAnchorID ?? currentID
            let anchorIndex = shots.firstIndex(where: { $0.id == anchorID }) ?? currentIndex
            gallerySelectionAnchorID = shots[anchorIndex].id
            let bounds = min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)
            gallerySelectedShotIDs = Set(shots[bounds].map(\.id))
            galleryCurrentShotID = targetID
        } else {
            gallerySelectedShotIDs = [targetID]
            galleryCurrentShotID = targetID
            gallerySelectionAnchorID = targetID
        }
        return true
    }

    /// Toggles picks for all selected gallery shots. If every selected shot
    /// is already picked, unpicks them all; otherwise (including a mixed
    /// selection) picks them all.
    func togglePickForGallerySelection() {
        let shots = sortedShots.filter { gallerySelectedShotIDs.contains($0.id) }
        guard !shots.isEmpty else { return }
        let allPicked = shots.allSatisfy { pickedShots.contains($0.id) }
        for shot in shots {
            if allPicked {
                pickedShots.remove(shot.id)
            } else {
                pickedShots.insert(shot.id)
            }
        }
    }

    private func clearGallerySelection() {
        gallerySelectedShotIDs.removeAll()
        galleryCurrentShotID = nil
        gallerySelectionAnchorID = nil
    }

    /// Drops selected shots that are no longer in the current source.
    private func pruneGallerySelection() {
        let valid = Set(shots.map(\.id))
        gallerySelectedShotIDs.formIntersection(valid)
        if let current = galleryCurrentShotID, !valid.contains(current) {
            galleryCurrentShotID = sortedShots.first {
                gallerySelectedShotIDs.contains($0.id)
            }?.id
        }
        if let anchor = gallerySelectionAnchorID, !valid.contains(anchor) {
            gallerySelectionAnchorID = galleryCurrentShotID
        }
        if gallerySelectedShotIDs.isEmpty {
            clearGallerySelection()
        }
    }

    /// Every picked shot across all locations, grouped by source name.
    var pickedShotList: [Shot] {
        pickedShots.compactMap { knownShots[$0] }.sorted { a, b in
            if a.source != b.source {
                let order = a.source.lastPathComponent.localizedStandardCompare(b.source.lastPathComponent)
                if order != .orderedSame {
                    return order == .orderedAscending
                }
                return a.source.path < b.source.path
            }
            return a.baseName.localizedStandardCompare(b.baseName) == .orderedAscending
        }
    }

    /// Files to import for the given shots: every file whose kind matches
    /// the shot's effective import mode.
    func filesToImport(from shots: [Shot]) -> [PhotoFile] {
        shots.flatMap { shot -> [PhotoFile] in
            let mode = effectiveMode(for: shot)
            return shot.files.filter { mode.wants($0.kind) }
        }
    }

    /// Files to import for every picked shot across all locations.
    var filesToImport: [PhotoFile] {
        filesToImport(from: pickedShotList)
    }

    var pickedCount: Int {
        pickedShots.count
    }

    func clearPicks() {
        pickedShots.removeAll()
    }

    // MARK: Notices

    /// Shows a brief, non-modal status toast that clears itself automatically.
    func showStatusNotice(_ message: String, kind: StatusNotice.Kind = .success) {
        statusNoticeTask?.cancel()
        let notice = StatusNotice(message: message, kind: kind)
        statusNotice = notice
        statusNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            if self.statusNotice?.id == notice.id {
                self.statusNotice = nil
            }
        }
    }

    // MARK: Import

    func importSelected() {
        guard !isTransferring else { return }
        let toImport = filesToImport
        guard !toImport.isEmpty else { return }
        let album = effectiveAlbumTitle

        isImporting = true
        importError = nil
        importResult = nil
        lastImportSummary = nil
        importCompleted = 0
        importTotal = toImport.count
        importPhase = .addingFiles

        importTask = Task { [weak self] in
            do {
                let result = try await PhotoImporter.importFiles(
                    toImport,
                    albumTitle: album
                ) { completed, total, phase in
                    Task { @MainActor in
                        self?.importCompleted = completed
                        self?.importTotal = total
                        self?.importPhase = phase
                    }
                }
                guard let self else { return }
                self.finishImport(with: result, requestedCount: toImport.count)
            } catch is CancellationError {
                self?.finishCancelledImport()
            } catch {
                self?.finishFailedImport(error)
            }
        }
    }

    /// Cancels an in-progress import before the next file is added.
    func cancelImport() {
        importTask?.cancel()
    }

    private func finishImport(with result: PhotoImportResult, requestedCount: Int) {
        isImporting = false
        importTask = nil

        if result.cancelled {
            handleCancelledImport(result)
            return
        }

        if result.hasIssues {
            importResult = result
            lastImportSummary = "Imported \(result.importedCount) of \(requestedCount) files to \(result.albumTitle) (\(result.rejectedCount) rejected)."
        } else {
            importResult = nil
            lastImportSummary = "Imported \(result.importedCount) files to \(result.albumTitle)."
            let fileWord = result.importedCount == 1 ? "file" : "files"
            showStatusNotice(
                "Successfully imported \(result.importedCount) \(fileWord) to “\(result.albumTitle)” in Photos."
            )
        }
    }

    private func finishCancelledImport() {
        isImporting = false
        importTask = nil
        handleCancelledImport(nil)
    }

    private func finishFailedImport(_ error: Error) {
        isImporting = false
        importTask = nil
        importError = error.localizedDescription
    }

    private func handleCancelledImport(_ result: PhotoImportResult?) {
        if let result, result.importedCount > 0 {
            let total = result.importedCount + result.rejectedCount
            lastImportSummary = "Import canceled after importing \(result.importedCount) of \(total) files to \(result.albumTitle)."
            showStatusNotice(
                "Import canceled. Added \(result.importedCount) of \(total) files to “\(result.albumTitle)”.",
                kind: .cancellation
            )
        } else {
            lastImportSummary = "Import canceled."
            showStatusNotice("Import canceled.", kind: .cancellation)
        }
    }

    // MARK: Export

    /// Copies the files of all picked shots into `directory`.
    func exportSelected(to directory: URL) {
        guard !isTransferring else { return }
        let files = filesToImport
        guard !files.isEmpty else { return }

        isExporting = true
        exportCompleted = 0
        exportTotal = files.count
        exportResult = nil

        exportTask = Task { [weak self] in
            let result = await PhotoFileActions.export(files, to: directory) { completed, total in
                Task { @MainActor in
                    self?.exportCompleted = completed
                    self?.exportTotal = total
                }
            }
            guard let self else { return }
            self.finishExport(with: result)
        }
    }

    /// Cancels an in-progress export before the next file is copied.
    func cancelExport() {
        exportTask?.cancel()
    }

    private func finishExport(with result: PhotoExportResult) {
        isExporting = false
        exportTask = nil

        if result.cancelled {
            if result.exportedCount > 0 {
                let total = result.exportedCount + result.failedCount
                showStatusNotice(
                    "Export canceled. Copied \(result.exportedCount) of \(total) files to “\(result.destination.lastPathComponent)”.",
                    kind: .cancellation
                )
            } else {
                showStatusNotice("Export canceled.", kind: .cancellation)
            }
            return
        }

        if result.failedCount > 0 {
            exportResult = result
        } else {
            let fileWord = result.exportedCount == 1 ? "file" : "files"
            showStatusNotice(
                "Exported \(result.exportedCount) \(fileWord) to “\(result.destination.lastPathComponent)”."
            )
        }
    }
}

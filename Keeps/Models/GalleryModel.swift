import Foundation
import Observation

/// Central app state: the current card, its shots, pick marks,
/// per-shot import overrides, and the import workflow.
@Observable
final class GalleryModel {
    /// Keys for persisted settings, shared between `init()` and property observers.
    private enum DefaultsKey {
        static let defaultImportMode = "defaultImportMode"
        static let importsPairsSeparately = "importsPairsSeparately"
        static let albumTitle = "albumTitle"
        static let folderSources = "folderSources"
        static let sortOrder = "sortOrder"
        static let sortAscending = "sortAscending"
        static let thumbnailSize = "thumbnailSize"
        static let thumbnailFormat = "thumbnailFormat"
        static let isSidebarHidden = "isSidebarHidden"
    }

    /// User defaults backing persisted settings; injectable for tests.
    private let defaults: UserDefaults

    // MARK: Settings

    /// Default import mode for new shots. Persisted across launches.
    var defaultImportMode: ImportMode = .both {
        didSet {
            defaults.set(defaultImportMode.rawValue, forKey: DefaultsKey.defaultImportMode)
        }
    }

    /// Whether RAW+JPEG (or HEIF) goes into Photos as two photos instead of one.
    /// Persisted across launches.
    var importsPairsSeparately = true {
        didSet {
            defaults.set(importsPairsSeparately, forKey: DefaultsKey.importsPairsSeparately)
        }
    }

    /// Album in Photos chosen last: imports go there, and the import sheet
    /// preselects it. Persisted across launches.
    private(set) var albumTitle: String = PhotoImporter.defaultAlbumTitle {
        didSet {
            defaults.set(albumTitle, forKey: DefaultsKey.albumTitle)
        }
    }

    /// Gallery ordering, persisted across launches.
    var sortOrder: SortOrder = .name {
        didSet {
            defaults.set(sortOrder.rawValue, forKey: DefaultsKey.sortOrder)
            sortedShotsCache = nil
        }
    }

    /// Sort direction, persisted across launches.
    var sortAscending: Bool = true {
        didSet {
            defaults.set(sortAscending, forKey: DefaultsKey.sortAscending)
            sortedShotsCache = nil
        }
    }

    /// Which shots the gallery shows. Not persisted, so that a forgotten
    /// filter never hides files after a relaunch.
    var mediaFilter: MediaFilter = .all {
        didSet {
            sortedShotsCache = nil
            pruneGallerySelection()
        }
    }

    /// Narrows the gallery to kept or not kept shots, together with
    /// `mediaFilter`. Not persisted, for the same reason.
    var keepFilter: KeepFilter = .all {
        didSet {
            sortedShotsCache = nil
            pruneGallerySelection()
        }
    }

    /// Whether any filter may hide shots.
    var isFiltering: Bool { mediaFilter != .all || keepFilter != .all }

    /// Supported range for the gallery thumbnail width, in points.
    static let thumbnailSizeRange: ClosedRange<Double> = 100...400

    /// Gallery thumbnail width in points; cell height follows a 3:2 ratio.
    /// Persisted across launches.
    var thumbnailSize: Double = 225 {
        didSet {
            defaults.set(thumbnailSize, forKey: DefaultsKey.thumbnailSize)
        }
    }

    /// File used for thumbnails when a shot has both JPEG (or HEIF) and RAW.
    /// Persisted across launches; JPEG is the default.
    var thumbnailFormat: ThumbnailFormat = .jpeg {
        didSet {
            defaults.set(thumbnailFormat.rawValue, forKey: DefaultsKey.thumbnailFormat)
        }
    }

    // MARK: Navigation & notices

    /// Whether the sidebar is showing the Selected Photos overview instead
    /// of a card or folder. Kept in the model so menu commands can navigate.
    /// Switching screens clears the gallery selection and closes the viewer.
    var showingSelectedPhotos = false {
        didSet {
            guard showingSelectedPhotos != oldValue else { return }
            clearGallerySelection()
            openShotID = nil
        }
    }

    /// Shot open in the viewer, in either grid. Cleared when the card or
    /// folder changes; a refresh keeps it open.
    var openShotID: Shot.ID? {
        didSet {
            if openShotID == nil {
                guard viewerPicks != nil else { return }
                viewerPicks = nil
                // Picks changed in the viewer may hide selected shots now.
                pruneGallerySelection()
            } else if viewerPicks == nil {
                viewerPicks = pickedShots
            }
        }
    }
    /// The picks as they were when the viewer opened. `keepFilter` goes by
    /// these until it closes, so keeping the shown photo doesn't remove it.
    private var viewerPicks: Set<Shot.ID>? {
        didSet {
            if keepFilter != .all { sortedShotsCache = nil }
        }
    }
    /// Whether the user has hidden the sidebar. Persisted across launches,
    /// because macOS also restores a sidebar that only the viewer had hidden.
    var isSidebarHidden = false {
        didSet {
            defaults.set(isSidebarHidden, forKey: DefaultsKey.isSidebarHidden)
        }
    }
    /// Whether the viewer shows the photo info sidebar.
    var showsPhotoInfo = false

    /// Viewer actions that menu commands can send to the open viewer.
    private(set) var viewerRequest: ViewerRequest?
    private var lastViewerRequestID = 0

    /// Undo for pick and folder changes, set by the window's undo manager.
    @ObservationIgnored weak var undoManager: UndoManager?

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
            defaults.set(
                folderSources.map(\.path),
                forKey: DefaultsKey.folderSources
            )
        }
    }
    var shots: [Shot] = [] {
        didSet { sortedShotsCache = nil }
    }
    var shotDates: [Shot.ID: Date] = [:] {
        didSet {
            if sortOrder == .date { sortedShotsCache = nil }
        }
    }
    /// Last result of `sortedShots`, which is read many times per key press.
    /// Cleared when its inputs change and rebuilt on the next read.
    @ObservationIgnored private var sortedShotsCache: [Shot]?
    var isScanning = false
    var isRefreshing = false
    /// Human-readable reason the selected card or folder could not be read.
    var scanError: String?
    /// Set when the selected source was read but some folders were skipped.
    var scanWarning: String?
    private var scanTask: Task<Void, Never>?
    private var datesTask: Task<Void, Never>?
    private static let maxConcurrentDateReads = 4

    /// Every shot scanned or restored this session, across all cards and folders,
    /// so selections from other locations stay available when switching.
    private var knownShots: [Shot.ID: Shot] = [:]

    // MARK: Curation state (saved on the Mac, never written to the card)

    /// Shots marked with a heart, across all scanned locations.
    var pickedShots: Set<Shot.ID> = [] {
        didSet {
            if keepFilter != .all, viewerPicks == nil { sortedShotsCache = nil }
            scheduleKeepsSave()
        }
    }

    /// Per-shot import mode overrides; shots without an entry use the default.
    var modeOverrides: [Shot.ID: ImportMode] = [:] {
        didSet { scheduleKeepsSave() }
    }

    // MARK: Saved Keeps

    /// Nil when Keeps are not persisted.
    private var keepsStore: KeepsStore?
    /// Set when the saved Keeps couldn't be read, until the user has seen it.
    var unreadableKeeps: UnreadableKeeps?
    /// Contents of the store file.
    @ObservationIgnored private var savedKeeps: KeepsStore.Content = [:]
    /// Sources whose saved Keeps are in `pickedShots`. Only their entries are
    /// ever rewritten, so a source that is not available never loses its entry.
    @ObservationIgnored private var loadedSources: Set<URL> = []
    /// Sources being checked right now, with the key being restored.
    @ObservationIgnored private var restoringSources: [URL: String] = [:]
    /// Keys of the mounted cards; they can't be read after ejecting.
    @ObservationIgnored private var volumeKeys: [URL: String] = [:]
    @ObservationIgnored private var keepsSaveTask: Task<Void, Never>?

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
    /// Set while the import sheet asks for the album.
    var importChoice: ImportChoice?
    /// True while Photos is asked for access and albums, before the sheet.
    private var isPreparingImportChoice = false
    private var importTask: Task<Void, Never>?

    var isExporting = false
    var exportCompleted = 0
    var exportTotal = 0
    var exportResult: PhotoExportResult?
    private var exportTask: Task<Void, Never>?

    /// True while an import or export is running.
    var isTransferring: Bool { isImporting || isExporting }

    /// True from asking for the import sheet until it is gone.
    var isChoosingImportAlbum: Bool { isPreparingImportChoice || importChoice != nil }

    /// Whether the transfer sheet is up: with the album choice, the progress
    /// of an import or export, or what went wrong with it.
    var isShowingTransferSheet: Bool {
        importChoice != nil || isTransferring
            || importError != nil || importResult != nil || exportResult != nil
    }

    /// Whether the sheet can come up to ask for the album.
    private var canShowImportChoice: Bool {
        !isShowingTransferSheet && !filesToImport.isEmpty
    }

    /// Where imports go; tests pass a stand-in for Photos.
    private let photoLibrary: any PhotoImportLibrary

    init(
        defaults: UserDefaults = .standard,
        keepsStore: KeepsStore? = nil,
        photoLibrary: any PhotoImportLibrary = SystemPhotoLibrary()
    ) {
        self.defaults = defaults
        self.keepsStore = keepsStore
        self.photoLibrary = photoLibrary
        if let stored = defaults.string(forKey: DefaultsKey.defaultImportMode),
           let mode = ImportMode(rawValue: stored) {
            defaultImportMode = mode
        }
        isSidebarHidden = defaults.bool(forKey: DefaultsKey.isSidebarHidden)
        importsPairsSeparately = defaults.object(forKey: DefaultsKey.importsPairsSeparately) as? Bool ?? true
        if let storedAlbum = defaults.string(forKey: DefaultsKey.albumTitle) {
            albumTitle = PhotoImporter.albumTitle(from: storedAlbum)
        }
        let paths = defaults.stringArray(forKey: DefaultsKey.folderSources) ?? []
        // Without `isDirectory`, the URL of a card that is not mounted now
        // would not equal the volume URL it gets later.
        folderSources = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let stored = defaults.string(forKey: DefaultsKey.sortOrder),
           let order = SortOrder(rawValue: stored) {
            sortOrder = order
        }
        sortAscending = defaults.object(forKey: DefaultsKey.sortAscending) as? Bool ?? true
        let storedSize = defaults.object(forKey: DefaultsKey.thumbnailSize) as? Double ?? 225
        thumbnailSize = min(max(storedSize, Self.thumbnailSizeRange.lowerBound),
                            Self.thumbnailSizeRange.upperBound)
        if let storedFormat = defaults.string(forKey: DefaultsKey.thumbnailFormat),
           let format = ThumbnailFormat(rawValue: storedFormat) {
            thumbnailFormat = format
        }
        let cutoff = Date.now.addingTimeInterval(-KeepsStore.retention)
        let folderKeys = Set(folderSources.map(KeepsStore.folderKey))
        savedKeeps = loadSavedKeeps().filter {
            $0.value.lastSeen >= cutoff || folderKeys.contains($0.key)
        }
    }

    /// Reads the Keeps file. One that can't be read is never overwritten: it is
    /// set aside, or else nothing is saved until the next launch.
    private func loadSavedKeeps() -> KeepsStore.Content {
        guard let keepsStore else { return [:] }
        do {
            return try keepsStore.load()
        } catch {
            if let newURL = try? keepsStore.setAside() {
                unreadableKeeps = UnreadableKeeps(fileURL: newURL, isSetAside: true)
            } else {
                unreadableKeeps = UnreadableKeeps(fileURL: keepsStore.fileURL, isSetAside: false)
                self.keepsStore = nil
            }
            return [:]
        }
    }

    /// Shots that pass both filters, in the current sort order and
    /// direction. Shots whose date has not loaded yet always fall to the end,
    /// regardless of direction.
    var sortedShots: [Shot] {
        // Read every input even on a cache hit: observation only tracks what
        // is read, and SwiftUI views would otherwise stop updating.
        let shots = shots
        let filter = mediaFilter
        let keepFilter = keepFilter
        // Not read without a Keeps filter, so that keeping updates no list.
        let picks = keepFilter == .all ? [] : viewerPicks ?? pickedShots
        let asc = sortAscending
        let order = sortOrder
        let dates = order == .date ? shotDates : [:]
        if let sortedShotsCache { return sortedShotsCache }

        let filtered = shots.filter { filter.includes($0) && keepFilter.includes($0, picks: picks) }
        let sorted: [Shot]
        switch order {
        case .name:
            sorted = filtered.sorted { a, b in
                asc ? a.baseName < b.baseName : a.baseName > b.baseName
            }
        case .date:
            // Look up each date once; hashing shot IDs is the expensive part.
            let dated = filtered.map { (shot: $0, date: dates[$0.id]) }
            sorted = dated.sorted { a, b in
                switch (a.date, b.date) {
                case let (x?, y?):
                    if x != y { return asc ? x < y : x > y }
                    return a.shot.baseName < b.shot.baseName
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    return a.shot.baseName < b.shot.baseName
                }
            }.map(\.shot)
        }
        sortedShotsCache = sorted
        return sorted
    }

    /// The list on screen, which gallery selection and menu commands act on:
    /// the picks on the Selected Photos screen, else the filtered, sorted gallery.
    var visibleShots: [Shot] {
        showingSelectedPhotos ? pickedShotList : sortedShots
    }

    /// The list on screen before picks or files change, for
    /// `pruneGallerySelection`. Empty where keeping never removes a shot.
    private var orderBeforeChange: [Shot] {
        showingSelectedPhotos || keepFilter != .all ? visibleShots : []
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

    /// Removes a folder source with its picks and overrides, also the saved
    /// ones. Undo puts it back.
    func removeFolderSource(_ url: URL) {
        let index = folderSources.firstIndex(of: url)
        let previousOrder = orderBeforeChange
        let savedPicks = pickedShots.filter { $0.source == url }
        let savedOverrides = modeOverrides.filter { $0.key.source == url }
        let key = sourceKey(for: url)
        let savedEntry = savedKeeps[key]

        savedKeeps[key] = nil
        if let index {
            folderSources.remove(at: index)
        }
        removePicks(from: [url])
        if selectedVolume == url {
            // The Keeps screen stays open and shows no source.
            selectVolume(showingSelectedPhotos ? nil : index.flatMap(sourceToShow(afterRemovingFolderAt:)))
        }
        pruneGallerySelection(previousOrder: previousOrder)

        // A URL that was never a folder source has nothing to put back.
        guard let index else { return }
        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreFolderSource(
                url, at: index, picks: savedPicks, overrides: savedOverrides, savedEntry: savedEntry
            )
        }
        undoManager?.setActionName("Remove Folder")
    }

    /// The closest available card or folder above the removed one in the
    /// sidebar, otherwise the closest folder below it.
    private func sourceToShow(afterRemovingFolderAt index: Int) -> URL? {
        let above = volumes + folderSources[..<index]
        return (above.reversed() + folderSources[index...]).first { !isFolderMissing($0) }
    }

    /// Shows the first available card or folder in the sidebar when none is
    /// selected, so the start screen only appears when there is nothing to show.
    /// The Keeps screen stays open.
    private func selectFirstSourceIfNeeded() {
        guard selectedVolume == nil, !showingSelectedPhotos else { return }
        let first = (volumes + folderSources).first { source in
            // Reading from a card would keep it from being ejected.
            !ejectingVolumes.contains { isFolder(source.path, onVolume: $0) } && !isFolderMissing(source)
        }
        if let first {
            selectVolume(first)
        }
    }

    /// Undo of `removeFolderSource`: puts the folder back, and only selects it
    /// when nothing else is selected.
    private func restoreFolderSource(
        _ url: URL,
        at index: Int,
        picks: Set<Shot.ID>,
        overrides: [Shot.ID: ImportMode],
        savedEntry: KeepsStore.SavedSource?
    ) {
        guard !folderSources.contains(url) else { return }
        folderSources.insert(url, at: min(index, folderSources.count))
        savedKeeps[sourceKey(for: url)] = savedEntry
        let previousOrder = orderBeforeChange
        pickedShots.formUnion(picks)
        pruneGallerySelection(previousOrder: previousOrder)
        modeOverrides.merge(overrides) { _, saved in saved }
        // A folder that was never restored has no picks to put back yet.
        restoreKeeps()
        selectFirstSourceIfNeeded()

        undoManager?.registerUndo(withTarget: self) { model in
            model.removeFolderSource(url)
        }
        undoManager?.setActionName("Remove Folder")
    }

    /// Drops picks and per-shot overrides from locations that are gone.
    private func removePicks(from sources: [URL]) {
        pickedShots = pickedShots.filter { !sources.contains($0.source) }
        // Unpicked shots can have overrides too. Leaving them behind would
        // apply them to a different card that has the same name.
        modeOverrides = modeOverrides.filter { !sources.contains($0.key.source) }
    }

    // MARK: Saving & restoring Keeps

    private func sourceKey(for source: URL) -> String {
        volumeKeys[source] ?? KeepsStore.folderKey(source)
    }

    /// Brings back the saved Keeps of every available source that has not been
    /// restored yet. Safe to call at any time.
    func restoreKeeps() {
        guard keepsStore != nil else { return }
        for source in volumes + folderSources + [selectedVolume].compactMap({ $0 }) {
            let key = sourceKey(for: source)
            guard !loadedSources.contains(source), restoringSources[source] != key else { continue }
            guard let saved = savedKeeps[key] else {
                loadedSources.insert(source)
                continue
            }
            restoringSources[source] = key
            Task { [weak self] in
                // Off the main thread: an unreachable folder can take long to fail.
                let restored = await runInBackground(priority: .userInitiated) {
                    KeepsStore.shots(from: saved, in: source)
                }
                self?.finishRestoring(source, key: key, restored: restored)
            }
        }
    }

    private func finishRestoring(
        _ source: URL,
        key: String,
        restored: [(shot: Shot, mode: ImportMode?)]?
    ) {
        if restoringSources[source] == key {
            restoringSources[source] = nil
        }
        // The source may have been removed or swapped in the meantime.
        guard let restored,
              volumes.contains(source) || folderSources.contains(source) || selectedVolume == source,
              sourceKey(for: source) == key,
              savedKeeps[key] != nil else { return }

        // Anything scanned or chosen meanwhile is newer than what was saved.
        for (shot, mode) in restored {
            if knownShots[shot.id] == nil {
                knownShots[shot.id] = shot
            }
            if let mode, modeOverrides[shot.id] == nil {
                modeOverrides[shot.id] = mode
            }
        }
        loadedSources.insert(source)
        let previousOrder = orderBeforeChange
        // Also saves, which refreshes `lastSeen` and drops shots that no longer match.
        pickedShots.formUnion(restored.map(\.shot.id))
        pruneGallerySelection(previousOrder: previousOrder)
        loadRestoredDates(for: restored.map(\.shot))
    }

    /// Reads capture dates one at a time. Not through `loadDates`, which
    /// belongs to the selected source.
    private func loadRestoredDates(for shots: [Shot]) {
        Task { [weak self] in
            for shot in shots {
                guard let file = shot.thumbnailFile,
                      let date = await MetadataService.captureDate(for: file) else { continue }
                guard let self else { return }
                if self.knownShots[shot.id] != nil {
                    self.shotDates[shot.id] = date
                }
            }
        }
    }

    /// What identifies a shot in the store.
    struct SavedReference {
        let key: String
        let shot: KeepsStore.SavedShot
    }

    func savedReferences(for shots: [Shot]) -> [Shot.ID: SavedReference] {
        Dictionary(uniqueKeysWithValues: shots.map { shot in
            let saved = KeepsStore.savedShot(shot, mode: nil, rootPath: KeepsStore.rootPath(of: shot.source))
            return (shot.id, SavedReference(key: sourceKey(for: shot.source), shot: saved))
        })
    }

    /// Removes one shot from the saved entry of a source that is not loaded.
    private func removeSavedShot(_ reference: SavedReference) {
        guard var entry = savedKeeps[reference.key] else { return }
        entry.shots.removeAll {
            $0.folder == reference.shot.folder
                && $0.baseName == reference.shot.baseName
                && $0.variant == reference.shot.variant
        }
        savedKeeps[reference.key] = entry.shots.isEmpty ? nil : entry
        scheduleKeepsSave()
    }

    /// Saves shortly, so that a burst of changes is written once.
    private func scheduleKeepsSave() {
        guard keepsStore != nil, keepsSaveTask == nil else { return }
        keepsSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveKeepsNow()
        }
    }

    /// Writes pending changes to the Keeps file.
    func saveKeepsNow() {
        guard let keepsStore, let pending = keepsSaveTask else { return }
        pending.cancel()
        keepsSaveTask = nil

        var roots: [URL: String] = [:]
        for source in loadedSources {
            savedKeeps[sourceKey(for: source)] = nil
            roots[source] = KeepsStore.rootPath(of: source)
        }
        let now = Date.now
        for id in pickedShots {
            guard let root = roots[id.source], let shot = knownShots[id] else { continue }
            let saved = KeepsStore.savedShot(shot, mode: modeOverrides[id], rootPath: root)
            let key = sourceKey(for: id.source)
            savedKeeps[key, default: KeepsStore.SavedSource(lastSeen: now, shots: [])].shots.append(saved)
        }

        do {
            try keepsStore.save(savedKeeps)
        } catch {
            showStatusNotice("Couldn’t save your Keeps: \(error.localizedDescription)", kind: .warning)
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
        let keys = Dictionary(uniqueKeysWithValues: newVolumes.map { ($0, KeepsStore.volumeKey($0)) })
        updateVolumes(newVolumes, keys: keys)
    }

    /// Applies the mounted cards and their keys, then restores saved Keeps.
    func updateVolumes(_ newVolumes: [URL], keys: [URL: String]) {
        // Also when no card changed: drives holding folder sources are not
        // candidate volumes.
        defer {
            restoreKeeps()
            selectFirstSourceIfNeeded()
        }
        guard newVolumes != volumes || keys != volumeKeys else { return }
        // A different card at the same path counts as ejected and inserted.
        let swapped = volumes.filter { newVolumes.contains($0) && keys[$0] != volumeKeys[$0] }
        let ejectedVolumes = volumes.filter { !newVolumes.contains($0) || swapped.contains($0) }
        let insertedVolumes = newVolumes.filter { !volumes.contains($0) || swapped.contains($0) }
        // Save while the ejected cards' picks and keys are still known.
        if !ejectedVolumes.isEmpty {
            saveKeepsNow()
        }
        loadedSources.subtract(ejectedVolumes + insertedVolumes)
        volumes = newVolumes
        volumeKeys = keys

        // If the open card was ejected, reset the session, also when it is a
        // folder source too: its shots are forgotten below.
        if let selectedVolume, ejectedVolumes.contains(selectedVolume) {
            selectVolume(nil)
        }

        // Picks from an ejected card can't be imported. They stay saved.
        if !ejectedVolumes.isEmpty {
            let previousOrder = orderBeforeChange
            removePicks(from: ejectedVolumes)
            // A later card at the same path must not inherit any of this.
            knownShots = knownShots.filter { !ejectedVolumes.contains($0.key.source) }
            shotDates = shotDates.filter { !ejectedVolumes.contains($0.key.source) }
            undoManager?.removeAllActions(withTarget: self)
            pruneGallerySelection(previousOrder: previousOrder)
        }
    }

    // MARK: Scanning

    func selectVolume(_ volume: URL?) {
        selectedVolume = volume
        shots = []
        scanError = nil
        scanWarning = nil
        clearGallerySelection()
        openShotID = nil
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

    // MARK: Eject

    /// Card waiting for confirmation before ejecting, because picks come from it.
    var ejectConfirmation: URL?
    /// Cards that macOS is ejecting right now.
    private var ejectingVolumes: Set<URL> = []

    /// Ejects a card right away, or asks first when picks come from it.
    func requestEject(_ volume: URL) {
        guard !isTransferring, volumes.contains(volume) else { return }
        if pickedShots.contains(where: { $0.source == volume }) {
            ejectConfirmation = volume
        } else {
            eject(volume)
        }
    }

    /// Unmounts and ejects a card. Its picks leave the list once refreshVolumes
    /// sees the card is gone, and come back when it is inserted again.
    func eject(_ volume: URL) {
        guard !isTransferring else { return }
        ejectConfirmation = nil
        ejectingVolumes.insert(volume)
        if selectedVolume == volume {
            selectVolume(nil)
            selectFirstSourceIfNeeded()
        }
        closeViewer(onVolume: volume)
        FileManager.default.unmountVolume(
            at: volume,
            options: [.allPartitionsAndEjectDisk, .withoutUI]
        ) { @Sendable [weak self] error in
            let message = error?.localizedDescription
            Task { @MainActor [weak self] in
                if let message {
                    self?.showStatusNotice(
                        "Couldn’t eject “\(volume.lastPathComponent)”: \(message)",
                        kind: .warning
                    )
                }
                self?.ejectingVolumes.remove(volume)
                self?.refreshVolumes()
            }
        }
    }

    private func isFolder(_ folder: String, onVolume volume: URL) -> Bool {
        KeepsStore.relativePath(of: folder, in: KeepsStore.rootPath(of: volume)) != nil
    }

    /// Closes the viewer when the shot it shows lies on `volume`, also from the
    /// Keeps screen or a folder source. An open video would block ejecting.
    func closeViewer(onVolume volume: URL) {
        guard openShotID != nil,
              let folder = commandShots.first?.id.folder,
              isFolder(folder, onVolume: volume) else { return }
        openShotID = nil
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
        case success(CardScanResult)
        case failure(String)
    }

    private func scan(_ volume: URL) async {
        let outcome = await runInBackground(priority: .userInitiated) { () -> ScanOutcome in
            do {
                return .success(try CardScanner.scanPhotos(on: volume))
            } catch {
                return .failure(error.localizedDescription)
            }
        }
        guard !Task.isCancelled, selectedVolume == volume else { return }
        let previousOrder = orderBeforeChange

        isScanning = false
        isRefreshing = false
        scanTask = nil

        switch outcome {
        case .success(let scanned):
            scanError = nil
            updateScanWarning(skippedFolders: scanned.skippedFolders)
            let grouped = Self.groupShots(scanned.files, source: volume)
            shots = grouped
            for shot in grouped {
                knownShots[shot.id] = shot
            }
            reconcileSource(volume, with: grouped, skippedFolders: scanned.skippedFolders)
            loadDates(for: grouped, source: volume)
            restoreKeeps()
            // File sizes and dates of saved shots may have changed.
            scheduleKeepsSave()
        case .failure(let message):
            datesTask?.cancel()
            datesTask = nil
            scanError = message
            scanWarning = nil
            shots = []
            // The error replaces the gallery, and with it an open viewer.
            if !showingSelectedPhotos {
                openShotID = nil
            }
        }
        pruneGallerySelection(previousOrder: previousOrder)
    }

    private func updateScanWarning(skippedFolders: [URL]) {
        guard let first = skippedFolders.first else {
            scanWarning = nil
            return
        }
        let warning = skippedFolders.count == 1
            ? "Skipped the folder “\(first.lastPathComponent)” because Keeps has no permission to read it."
            : "Skipped \(skippedFolders.count) folders because Keeps has no permission to read them."
        scanWarning = warning
        showStatusNotice(warning, kind: .warning)
    }

    /// Drops picks, overrides and cached metadata for shots that no longer
    /// exist in a re-scanned source. Shots in skipped folders may still exist.
    private func reconcileSource(_ source: URL, with grouped: [Shot], skippedFolders: [URL]) {
        let currentIDs = Set(grouped.map(\.id))
        let staleIDs = knownShots.keys.filter { id in
            id.source == source && !currentIDs.contains(id) && !skippedFolders.contains {
                KeepsStore.relativePath(of: id.folder, in: $0.path) != nil
            }
        }
        guard !staleIDs.isEmpty else { return }
        for id in staleIDs {
            knownShots[id] = nil
            pickedShots.remove(id)
            modeOverrides[id] = nil
            shotDates[id] = nil
        }
        // Undo must not bring back picks of shots that are gone.
        undoManager?.removeAllActions(withTarget: self)
    }

    /// Groups scanned files into shots: one JPEG (or HEIF) + one RAW that share
    /// a base name and a folder. Every video is a shot of its own, as cameras
    /// number videos independently of photos. Cameras restart numbering in new DCIM folders, so the
    /// same name in another folder is an unrelated photo. Extra files of the
    /// same kind become shots of their own, so no file is ever left out.
    static func groupShots(_ files: [PhotoFile], source: URL) -> [Shot] {
        struct Key: Hashable {
            let baseName: String
            let folder: String
        }
        let grouped = Dictionary(grouping: files) {
            Key(baseName: $0.baseName, folder: $0.url.deletingLastPathComponent().path)
        }
        let keys = grouped.keys.sorted { ($0.baseName, $0.folder) < ($1.baseName, $1.folder) }
        return keys.flatMap { key -> [Shot] in
            let group = grouped[key]!.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
            let jpegs = group.filter { $0.kind == .jpeg }
            let raws = group.filter { $0.kind == .raw }
            let main = jpegs.isEmpty && raws.isEmpty
                ? []
                : [Shot(source: source, baseName: key.baseName, jpeg: jpegs.first, raw: raws.first)]
            let extras = (jpegs.dropFirst() + raws.dropFirst()).map { file in
                Shot(
                    source: source,
                    baseName: key.baseName,
                    jpeg: file.kind == .jpeg ? file : nil,
                    raw: file.kind == .raw ? file : nil,
                    variant: file.url.lastPathComponent
                )
            }
            let videos = group.filter { $0.kind == .video }.map { file in
                Shot(source: source, baseName: key.baseName, jpeg: nil, raw: nil, video: file)
            }
            return main + extras + videos
        }
    }

    /// Fetches capture dates for all shots in the background. A newer scan or
    /// source switch cancels the previous batch so stale dates are not written.
    private func loadDates(for shots: [Shot], source: URL) {
        datesTask?.cancel()
        datesTask = Task { [weak self] in
            await withTaskGroup(of: (Shot.ID, Date?).self) { group in
                var remaining = shots.makeIterator()
                // Read a few files at a time, so cancelling stops promptly and
                // thumbnails still get their share of a slow card reader.
                func addNext() {
                    guard let shot = remaining.next() else { return }
                    group.addTask {
                        guard let file = shot.thumbnailFile else { return (shot.id, nil) }
                        return (shot.id, await MetadataService.captureDate(for: file))
                    }
                }
                for _ in 0..<Self.maxConcurrentDateReads {
                    addNext()
                }
                for await (id, date) in group {
                    guard !Task.isCancelled,
                          let self,
                          self.selectedVolume == source else {
                        group.cancelAll()
                        return
                    }
                    if let date {
                        self.shotDates[id] = date
                    }
                    addNext()
                }
            }
        }
    }

    // MARK: Picks & modes

    func isPicked(_ shot: Shot) -> Bool {
        pickedShots.contains(shot.id)
    }

    func togglePick(_ shot: Shot) {
        togglePicks(for: [shot])
    }

    /// Applies a pick change as one undoable step. Only shots whose pick
    /// state really changes count; with none, nothing is registered.
    private func changePicks(adding: Set<Shot.ID>, removing: Set<Shot.ID>, actionName: String) {
        let added = adding.subtracting(pickedShots)
        let removed = removing.intersection(pickedShots)
        guard !added.isEmpty || !removed.isEmpty else { return }
        let previousOrder = orderBeforeChange

        pickedShots.formUnion(added)
        pickedShots.subtract(removed)
        undoManager?.registerUndo(withTarget: self) { model in
            model.changePicks(adding: removed, removing: added, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        pruneGallerySelection(previousOrder: previousOrder)
    }

    /// Picks all `shots`, or unpicks them all when every one is already
    /// picked. A mixed set is picked in full.
    private func togglePicks(for shots: [Shot]) {
        guard !shots.isEmpty else { return }
        let ids = Set(shots.map(\.id))
        if shots.allSatisfy({ pickedShots.contains($0.id) }) {
            changePicks(adding: [], removing: ids, actionName: "Remove from Keeps")
        } else {
            changePicks(adding: ids, removing: [], actionName: "Keep")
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

    /// Includes or leaves out one format of a shot that has both.
    /// The last included format cannot be left out.
    func setImportsFile(_ isIncluded: Bool, kind: PhotoFile.Kind, for shot: Shot) {
        guard shot.hasBoth else { return }
        let mode = effectiveMode(for: shot)
        if isIncluded, !mode.wants(kind) {
            setModeOverride(.both, for: shot)
        } else if !isIncluded, mode == .both {
            setModeOverride(kind == .raw ? .jpegOnly : .rawOnly, for: shot)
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
                } ?? visibleShots.first { gallerySelectedShotIDs.contains($0.id) }?.id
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
        let shots = visibleShots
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
        let shots = visibleShots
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
        let shots = visibleShots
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
        togglePicks(for: visibleShots.filter { gallerySelectedShotIDs.contains($0.id) })
    }

    /// Toggles picks for the shots that menu commands act on (see `commandShots`).
    func togglePickForCommandShots() {
        togglePicks(for: commandShots)
    }

    private func clearGallerySelection() {
        gallerySelectedShotIDs.removeAll()
        galleryCurrentShotID = nil
        gallerySelectionAnchorID = nil
    }

    /// Drops selected shots that left the visible list. When the current shot
    /// was in `previousOrder`, the shot that takes its place is selected
    /// instead, so repeated keyboard keeping and removing keeps working.
    private func pruneGallerySelection(previousOrder: [Shot] = []) {
        let list = visibleShots
        let valid = Set(list.map(\.id))
        if let current = galleryCurrentShotID, !valid.contains(current),
           previousOrder.contains(where: { $0.id == current }) {
            if let next = shot(replacing: current, in: previousOrder, among: valid) {
                selectGalleryShot(next)
            } else {
                clearGallerySelection()
            }
            return
        }
        gallerySelectedShotIDs.formIntersection(valid)
        if let current = galleryCurrentShotID, !valid.contains(current) {
            galleryCurrentShotID = list.first {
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

    /// The shot to go on with in place of `id`: the first one from its position
    /// in `order` on that is in `visibleIDs`, else the last one before it.
    private func shot(replacing id: Shot.ID, in order: [Shot], among visibleIDs: Set<Shot.ID>) -> Shot? {
        guard let index = order.firstIndex(where: { $0.id == id }) else { return nil }
        let candidates = Array(order[index...]) + order[..<index].reversed()
        return candidates.first { visibleIDs.contains($0.id) }
    }

    // MARK: Viewer commands

    /// Shots that menu commands act on: the shot open in the viewer, else the
    /// selected shots on screen, in display order.
    var commandShots: [Shot] {
        if let openShotID {
            guard let shot = knownShots[openShotID] ?? shots.first(where: { $0.id == openShotID }) else {
                return []
            }
            return [shot]
        }
        return visibleShots.filter { gallerySelectedShotIDs.contains($0.id) }
    }

    /// Opens a shot in the viewer, if it is still there.
    func openViewer(for id: Shot.ID?) {
        guard visibleShots.contains(where: { $0.id == id }) else { return }
        openShotID = id
    }

    /// Closes the viewer and selects the shot it showed last in the grid.
    /// `browsedShots` are the shots the viewer moved through. If the last one
    /// is no longer in the grid, because it was kept or removed from the picks
    /// in the viewer, the next remaining one is selected, else the previous one.
    func closeViewer(browsedShots: [Shot]) {
        guard let id = openShotID else { return }
        openShotID = nil
        let visibleIDs = Set(visibleShots.map(\.id))
        guard let shot = shot(replacing: id, in: browsedShots, among: visibleIDs) else { return }
        // Closing without moving on keeps a selection of several shots.
        if galleryCurrentShotID == shot.id, gallerySelectedShotIDs.contains(shot.id) { return }
        selectGalleryShot(shot)
    }

    /// Sends a command to the open viewer. Ignored when no shot is open.
    func sendViewerCommand(_ command: ViewerCommand) {
        guard openShotID != nil else { return }
        lastViewerRequestID += 1
        viewerRequest = ViewerRequest(id: lastViewerRequestID, command: command)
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
            let order = a.baseName.localizedStandardCompare(b.baseName)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            // A photo and a video often share a name, so keep their order fixed.
            return (a.id.folder, a.id.variant) < (b.id.folder, b.id.variant)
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

    /// Whether any Keep is imported as RAW and JPEG (or HEIF), so that it
    /// matters if they become separate photos.
    var hasPairsToImport: Bool {
        pickedShotList.contains { filesToImport(from: [$0]).count > 1 }
    }

    /// Photos to create for the given shots: one per file to import, except
    /// that a shot's RAW and JPEG (or HEIF) form one unless they are imported
    /// separately.
    func importItems(from shots: [Shot]) -> [PhotoImportItem] {
        shots.flatMap { shot -> [PhotoImportItem] in
            // At most one file per format, JPEG or HEIF first.
            let files = filesToImport(from: [shot])
            if files.count > 1, !importsPairsSeparately {
                return [PhotoImportItem(files: files)]
            }
            return files.map { PhotoImportItem(files: [$0]) }
        }
    }

    var pickedCount: Int {
        pickedShots.count
    }

    /// Number of picks from one card or folder.
    func pickedCount(in source: URL) -> Int {
        pickedShots.count { $0.source == source }
    }

    func clearPicks() {
        changePicks(adding: [], removing: pickedShots, actionName: "Clear Keeps")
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

    /// Opens the import sheet with the albums in Photos, if it can come up
    /// (see `canShowImportChoice`).
    func chooseImportAlbum() {
        guard !isPreparingImportChoice, canShowImportChoice else { return }
        isPreparingImportChoice = true
        Task { [weak self, photoLibrary] in
            do {
                try await photoLibrary.requestAccess()
                // Off the main thread: a large library takes a moment.
                let albums = await runInBackground(priority: .userInitiated) {
                    photoLibrary.albumTitles()
                }
                // The sheet may show something else by now.
                if self?.canShowImportChoice == true {
                    self?.importChoice = ImportChoice(albums: albums)
                }
            } catch {
                self?.importError = error.localizedDescription
            }
            self?.isPreparingImportChoice = false
        }
    }

    /// Closes the import sheet and imports into the album chosen there.
    func confirmImport(toAlbum title: String) {
        // The import starts right away, so the sheet stays up for it.
        importChoice = nil
        albumTitle = PhotoImporter.albumTitle(from: title)
        importSelected()
    }

    /// Closes the sheet's album choice or report. A running transfer stays.
    func dismissTransferSheet() {
        importChoice = nil
        clearTransferReports()
    }

    /// Forgets the outcome of earlier transfers, which the sheet would show.
    private func clearTransferReports() {
        importError = nil
        importResult = nil
        exportResult = nil
    }

    func importSelected() {
        guard !isTransferring else { return }
        let toImport = filesToImport
        guard !toImport.isEmpty else { return }
        let album = albumTitle
        let items = importItems(from: pickedShotList)
        // What each picked shot asked for, so finished picks can be removed afterwards.
        let requested = Dictionary(uniqueKeysWithValues: pickedShotList.map {
            ($0.id, filesToImport(from: [$0]))
        })
        // Noted now, as the card may be gone when the import finishes.
        let references = savedReferences(for: pickedShotList)

        isImporting = true
        clearTransferReports()
        lastImportSummary = nil
        importCompleted = 0
        importTotal = toImport.count
        importPhase = .addingFiles

        importTask = Task { [weak self, photoLibrary] in
            do {
                let result = try await PhotoImporter.importFiles(
                    items,
                    albumTitle: album,
                    into: photoLibrary
                ) { completed, total, phase in
                    Task { @MainActor in
                        self?.importCompleted = completed
                        self?.importTotal = total
                        self?.importPhase = phase
                    }
                }
                guard let self else { return }
                self.finishImport(with: result, requested: requested, references: references)
            } catch is CancellationError {
                self?.finishCancelledImport()
            } catch {
                self?.finishFailedImport(error)
            }
        }
    }

    /// Cancels an in-progress import before the next batch is added.
    func cancelImport() {
        importTask?.cancel()
    }

    /// Unpicks shots whose requested files were all imported. Shots with a
    /// rejected or unattempted file stay picked. Mode overrides are kept.
    /// `references` also reach the saved Keeps of a card pulled out meanwhile.
    func removeImportedPicks(
        _ importedURLs: Set<URL>,
        requested: [Shot.ID: [PhotoFile]],
        references: [Shot.ID: SavedReference] = [:]
    ) {
        let previousOrder = orderBeforeChange
        var removedAny = false
        for (id, files) in requested where !files.isEmpty {
            guard files.allSatisfy({ importedURLs.contains($0.url) }) else { continue }
            if pickedShots.remove(id) != nil {
                removedAny = true
            }
            if let reference = references[id],
               !(loadedSources.contains(id.source) && sourceKey(for: id.source) == reference.key) {
                removeSavedShot(reference)
            }
        }
        pruneGallerySelection(previousOrder: previousOrder)
        guard removedAny else { return }
        // Undo must not bring back picks that were just imported.
        undoManager?.removeAllActions(withTarget: self)
    }

    private func finishImport(
        with result: PhotoImportResult,
        requested: [Shot.ID: [PhotoFile]],
        references: [Shot.ID: SavedReference]
    ) {
        isImporting = false
        importTask = nil
        removeImportedPicks(result.importedURLs, requested: requested, references: references)

        if result.cancelled, result.albumError == nil {
            handleCancelledImport(result)
            return
        }

        if result.albumError != nil {
            importResult = result
            lastImportSummary = "Added \(result.importedCount) of \(result.requestedCount) files to Photos, but not to \(result.albumTitle)."
        } else if result.hasIssues {
            importResult = result
            lastImportSummary = "Imported \(result.importedCount) of \(result.requestedCount) files to \(result.albumTitle) (\(result.rejectedCount) rejected)."
        } else {
            importResult = nil
            lastImportSummary = "Imported \(result.importedCount) files to \(result.albumTitle)."
            showStatusNotice(
                "Successfully imported \(result.importedCount.counted("file")) to “\(result.albumTitle)” in Photos."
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
            let total = result.requestedCount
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
        guard !isTransferring, !isChoosingImportAlbum else { return }
        let files = filesToImport
        guard !files.isEmpty else { return }

        isExporting = true
        exportCompleted = 0
        exportTotal = files.count
        clearTransferReports()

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
                showStatusNotice(
                    "Export canceled. Copied \(result.exportedCount) of \(result.requestedCount) files to “\(result.destination.lastPathComponent)”.",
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
            showStatusNotice(
                "Exported \(result.exportedCount.counted("file")) to “\(result.destination.lastPathComponent)”."
            )
        }
    }
}

/// A file of saved Keeps that couldn't be read.
struct UnreadableKeeps {
    let fileURL: URL
    /// Whether it was renamed, so that Keeps can be saved again.
    let isSetAside: Bool

    var message: String {
        let reason = "The file may be damaged or come from a newer version of Keeps."
        return isSetAside
            ? "\(reason) It was renamed to “\(fileURL.lastPathComponent)” and not changed. Keeps starts with an empty list."
            : "\(reason) It was not changed. Keeps starts with an empty list, and won’t save it until the file is moved and Keeps is opened again."
    }
}

/// What the import sheet offers.
struct ImportChoice: Identifiable {
    let id = UUID()
    /// Titles of the albums that photos can be added to.
    let albums: [String]
}

/// Actions that menu commands send to the open full-screen viewer.
enum ViewerCommand {
    case zoomIn
    case zoomOut
    case resetZoom
    case previous
    case next
    case toggleVariant
    case playPause
    case close
}

/// One viewer command. A new id on every request lets the viewer act on
/// repeated commands.
struct ViewerRequest: Equatable {
    let id: Int
    let command: ViewerCommand
}

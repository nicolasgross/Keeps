import Foundation
import Testing
@testable import Keeps

@Suite("Gallery model")
struct GalleryModelTests {
    // MARK: Settings

    @Test func defaultSettingsAndPersistenceRoundTrip() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = GalleryModel(defaults: defaults)
        #expect(model.defaultImportMode == .both)
        #expect(model.albumTitle == "Keeps")
        #expect(model.sortOrder == .name)
        #expect(model.sortAscending)
        #expect(model.thumbnailSize == 225)
        #expect(model.thumbnailFormat == .jpeg)
        #expect(model.folderSources.isEmpty)

        let folder = URL(fileURLWithPath: "/tmp/Some Folder")
        model.defaultImportMode = .rawOnly
        model.albumTitle = "Trips"
        model.sortOrder = .date
        model.sortAscending = false
        model.thumbnailSize = 300
        model.thumbnailFormat = .raw
        model.folderSources = [folder]

        let reloaded = GalleryModel(defaults: defaults)
        #expect(reloaded.defaultImportMode == .rawOnly)
        #expect(reloaded.albumTitle == "Trips")
        #expect(reloaded.sortOrder == .date)
        #expect(!reloaded.sortAscending)
        #expect(reloaded.thumbnailSize == 300)
        #expect(reloaded.thumbnailFormat == .raw)
        #expect(reloaded.folderSources == [folder])
    }

    @Test func invalidStoredSettingsFallBackAndThumbnailSizeClamps() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("bogus", forKey: "defaultImportMode")
        defaults.set("bogus", forKey: "sortOrder")
        defaults.set(50.0, forKey: "thumbnailSize")
        defaults.set("bogus", forKey: "thumbnailFormat")
        defaults.set("not a bool", forKey: "sortAscending")

        let low = GalleryModel(defaults: defaults)
        #expect(low.defaultImportMode == .both)
        #expect(low.sortOrder == .name)
        #expect(low.sortAscending)
        #expect(low.thumbnailSize == 100)
        #expect(low.thumbnailFormat == .jpeg)

        defaults.set(1_000.0, forKey: "thumbnailSize")
        defaults.set("date", forKey: "sortOrder")
        defaults.set(true, forKey: "sortAscending")
        let high = GalleryModel(defaults: defaults)
        #expect(high.thumbnailSize == 400)
        #expect(high.sortOrder == .date)
        #expect(high.sortAscending)
    }

    @Test func effectiveAlbumTitleTrimsAndFallsBack() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        #expect(model.effectiveAlbumTitle == "Keeps")
        model.albumTitle = "   \n\t "
        #expect(model.effectiveAlbumTitle == "Keeps")
        model.albumTitle = "  Summer Trip  "
        #expect(model.effectiveAlbumTitle == "Summer Trip")
    }

    // MARK: Grouping & sorting

    @Test func groupsFilesIntoShotsByBaseName() {
        let source = URL(fileURLWithPath: "/Volumes/CARD")
        func file(_ name: String, _ kind: PhotoFile.Kind) -> PhotoFile {
            PhotoFile(url: source.appendingPathComponent(name), kind: kind, fileSize: nil)
        }
        let scanned = [
            file("B.CR3", .raw),
            file("A.JPG", .jpeg),
            file("B.JPG", .jpeg),
            file("C.NEF", .raw),
        ]

        let shots = GalleryModel.groupShots(scanned, source: source)
        #expect(shots.map(\.baseName) == ["A", "B", "C"])
        #expect(shots.allSatisfy { $0.source == source })
        #expect(shots[0].jpeg != nil)
        #expect(shots[0].raw == nil)
        #expect(shots[1].jpeg?.url.lastPathComponent == "B.JPG")
        #expect(shots[1].raw?.url.lastPathComponent == "B.CR3")
        #expect(shots[2].jpeg == nil)
        #expect(shots[2].raw?.url.lastPathComponent == "C.NEF")
    }

    @Test func sortsByNameAndDirection() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = ["D", "B", "A", "C"].map { TestSupport.makeShot(baseName: $0) }
        model.shots = shots

        model.sortOrder = .name
        model.sortAscending = true
        #expect(model.sortedShots.map(\.baseName) == ["A", "B", "C", "D"])

        model.sortAscending = false
        #expect(model.sortedShots.map(\.baseName) == ["D", "C", "B", "A"])
    }

    @Test func sortsByDateWithMissingDatesLast() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shotA = TestSupport.makeShot(baseName: "A")
        let shotB = TestSupport.makeShot(baseName: "B")
        let shotC = TestSupport.makeShot(baseName: "C")
        let shotD = TestSupport.makeShot(baseName: "D")
        model.shots = [shotD, shotB, shotA, shotC]
        model.sortOrder = .date
        model.sortAscending = true

        model.shotDates[shotA.id] = Date(timeIntervalSince1970: 3)
        model.shotDates[shotB.id] = Date(timeIntervalSince1970: 1)
        model.shotDates[shotD.id] = Date(timeIntervalSince1970: 2)

        #expect(model.sortedShots.map(\.baseName) == ["B", "D", "A", "C"])

        model.sortAscending = false
        #expect(model.sortedShots.map(\.baseName) == ["A", "D", "B", "C"])
    }

    @Test func equalDatesTieBreakByNameRegardlessOfDirection() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shotB = TestSupport.makeShot(baseName: "B")
        let shotA = TestSupport.makeShot(baseName: "A")
        model.shots = [shotB, shotA]
        model.sortOrder = .date
        model.shotDates[shotA.id] = Date(timeIntervalSince1970: 5)
        model.shotDates[shotB.id] = Date(timeIntervalSince1970: 5)

        model.sortAscending = true
        #expect(model.sortedShots.map(\.baseName) == ["A", "B"])
        model.sortAscending = false
        #expect(model.sortedShots.map(\.baseName) == ["A", "B"])
    }

    // MARK: Import modes & files

    @Test func effectiveModeUsesOverrideDefaultOrOnlyAvailable() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let both = TestSupport.makeShot(baseName: "BOTH")
        let jpegOnly = TestSupport.makeShot(baseName: "JPEG", hasRAW: false)
        let rawOnly = TestSupport.makeShot(baseName: "RAW", hasJPEG: false)

        #expect(model.effectiveMode(for: both) == .both)
        model.defaultImportMode = .rawOnly
        #expect(model.effectiveMode(for: both) == .rawOnly)
        #expect(model.effectiveMode(for: jpegOnly) == .jpegOnly)
        #expect(model.effectiveMode(for: rawOnly) == .rawOnly)

        model.setModeOverride(.jpegOnly, for: both)
        #expect(model.effectiveMode(for: both) == .jpegOnly)
        model.setModeOverride(.rawOnly, for: both)
        #expect(model.effectiveMode(for: both) == .rawOnly)
        model.setModeOverride(nil, for: both)
        #expect(model.modeOverrides[both.id] == nil)
        #expect(model.effectiveMode(for: both) == .rawOnly)

        // Overrides that the shot cannot satisfy are ignored.
        model.defaultImportMode = .both
        model.setModeOverride(.rawOnly, for: jpegOnly)
        #expect(model.effectiveMode(for: jpegOnly) == .jpegOnly)
        model.setModeOverride(.jpegOnly, for: rawOnly)
        #expect(model.effectiveMode(for: rawOnly) == .rawOnly)
        model.setModeOverride(.jpegOnly, for: both)
        #expect(model.effectiveMode(for: both) == .jpegOnly)
    }

    @Test func filesToImportHonorsEachShotsEffectiveMode() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let both = TestSupport.makeShot(baseName: "B", hasJPEG: true, hasRAW: true)
        let jpegOnly = TestSupport.makeShot(baseName: "A", hasJPEG: true, hasRAW: false)
        let rawOnly = TestSupport.makeShot(baseName: "C", hasJPEG: false, hasRAW: true)
        let bothOverridden = TestSupport.makeShot(baseName: "D", hasJPEG: true, hasRAW: true)

        model.setModeOverride(.jpegOnly, for: bothOverridden)

        let files = model.filesToImport(from: [both, jpegOnly, rawOnly, bothOverridden])
        #expect(files.map(\.url.lastPathComponent) == [
            "B.JPG", "B.CR3", "A.JPG", "C.CR3", "D.JPG",
        ])
        #expect(model.filesToImport(from: []).isEmpty)
    }

    // MARK: Picks

    @Test func togglingAndClearingPicks() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shotA = TestSupport.makeShot(baseName: "A")
        let shotB = TestSupport.makeShot(baseName: "B")

        #expect(!model.isPicked(shotA))
        model.togglePick(shotA)
        #expect(model.isPicked(shotA))
        #expect(model.pickedCount == 1)
        model.togglePick(shotA)
        #expect(!model.isPicked(shotA))
        #expect(model.pickedCount == 0)

        model.togglePick(shotA)
        model.togglePick(shotB)
        #expect(model.pickedCount == 2)
        model.clearPicks()
        #expect(model.pickedCount == 0)
        #expect(model.pickedShots.isEmpty)
    }

    // MARK: Gallery selection

    @Test func selectingTogglingAndExtendingGallerySelection() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shotA = TestSupport.makeShot(baseName: "A")
        let shotB = TestSupport.makeShot(baseName: "B")
        let shotC = TestSupport.makeShot(baseName: "C")
        let shotD = TestSupport.makeShot(baseName: "D")
        model.shots = [shotD, shotB, shotA, shotC]

        model.selectGalleryShot(shotA)
        #expect(model.gallerySelectedShotIDs == [shotA.id])
        #expect(model.galleryCurrentShotID == shotA.id)
        #expect(model.gallerySelectionAnchorID == shotA.id)

        model.toggleGallerySelection(shotC)
        #expect(model.gallerySelectedShotIDs == [shotA.id, shotC.id])
        #expect(model.galleryCurrentShotID == shotC.id)
        #expect(model.gallerySelectionAnchorID == shotA.id)

        // Removing the anchor moves the anchor to the current shot.
        model.toggleGallerySelection(shotA)
        #expect(model.gallerySelectedShotIDs == [shotC.id])
        #expect(model.galleryCurrentShotID == shotC.id)
        #expect(model.gallerySelectionAnchorID == shotC.id)

        model.toggleGallerySelection(shotB)
        #expect(model.gallerySelectedShotIDs == [shotB.id, shotC.id])
        #expect(model.gallerySelectionAnchorID == shotC.id)

        model.selectGalleryShot(shotA)
        model.extendGallerySelection(to: shotC)
        #expect(model.gallerySelectedShotIDs == [shotA.id, shotB.id, shotC.id])
        #expect(model.galleryCurrentShotID == shotC.id)
        #expect(model.gallerySelectionAnchorID == shotA.id)
    }

    @Test func selectAllAndMoveSelection() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = ["A", "B", "C", "D"].map { TestSupport.makeShot(baseName: $0) }
        model.shots = shots

        model.selectAllGalleryShots()
        #expect(model.gallerySelectedShotIDs == Set(shots.map(\.id)))
        #expect(model.galleryCurrentShotID == shots[0].id)
        #expect(model.gallerySelectionAnchorID == shots[0].id)

        model.selectGalleryShot(shots[0])
        #expect(model.moveGallerySelection(by: 2, extending: false))
        #expect(model.gallerySelectedShotIDs == [shots[2].id])
        #expect(model.galleryCurrentShotID == shots[2].id)
        #expect(!model.moveGallerySelection(by: -10, extending: false))
        #expect(model.galleryCurrentShotID == shots[2].id)
        #expect(model.moveGallerySelection(by: -1, extending: false))
        #expect(model.galleryCurrentShotID == shots[1].id)
    }

    @Test func moveSelectionFromNoCurrentSelectsFirst() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        #expect(!model.moveGallerySelection(by: 1, extending: false))

        let shots = ["A", "B"].map { TestSupport.makeShot(baseName: $0) }
        model.shots = shots
        #expect(model.moveGallerySelection(by: 1, extending: false))
        #expect(model.gallerySelectedShotIDs == [shots[0].id])
        #expect(model.galleryCurrentShotID == shots[0].id)
    }

    @Test func extendingKeyboardNavigationKeepsAnchor() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = ["A", "B", "C", "D"].map { TestSupport.makeShot(baseName: $0) }
        model.shots = shots

        model.selectGalleryShot(shots[1])
        #expect(model.moveGallerySelection(by: 1, extending: true))
        #expect(model.gallerySelectedShotIDs == [shots[1].id, shots[2].id])
        #expect(model.galleryCurrentShotID == shots[2].id)
        #expect(model.gallerySelectionAnchorID == shots[1].id)

        #expect(model.moveGallerySelection(by: -1, extending: true))
        #expect(model.gallerySelectedShotIDs == [shots[1].id])
        #expect(model.galleryCurrentShotID == shots[1].id)
        #expect(model.gallerySelectionAnchorID == shots[1].id)
        #expect(!model.moveGallerySelection(by: -2, extending: true))
    }

    @Test func togglingPicksForGallerySelection() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = ["A", "B", "C"].map { TestSupport.makeShot(baseName: $0) }
        model.shots = shots

        // No selection: nothing happens.
        model.togglePickForGallerySelection()
        #expect(model.pickedShots.isEmpty)

        model.selectGalleryShot(shots[0])
        model.toggleGallerySelection(shots[1])

        // All unpicked -> pick all selected.
        model.togglePickForGallerySelection()
        #expect(model.isPicked(shots[0]))
        #expect(model.isPicked(shots[1]))
        #expect(!model.isPicked(shots[2]))

        // All picked -> unpick all selected.
        model.togglePickForGallerySelection()
        #expect(!model.isPicked(shots[0]))
        #expect(!model.isPicked(shots[1]))

        // Mixed -> pick all selected.
        model.togglePick(shots[0])
        model.togglePickForGallerySelection()
        #expect(model.isPicked(shots[0]))
        #expect(model.isPicked(shots[1]))
        #expect(!model.isPicked(shots[2]))
    }

    @Test func selectingAllKeepsExistingCurrentShot() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = ["A", "B", "C"].map { TestSupport.makeShot(baseName: $0) }
        model.shots = shots

        model.selectGalleryShot(shots[2])
        model.selectAllGalleryShots()
        #expect(model.gallerySelectedShotIDs == Set(shots.map(\.id)))
        #expect(model.galleryCurrentShotID == shots[2].id)
        #expect(model.gallerySelectionAnchorID == shots[2].id)
    }

    // MARK: Status notices

    @Test func statusNoticesCarryKindAndReplacePrevious() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        model.showStatusNotice("Imported 2 files.")
        #expect(model.statusNotice?.message == "Imported 2 files.")
        #expect(model.statusNotice?.kind == .success)

        model.showStatusNotice("Export canceled.", kind: .cancellation)
        #expect(model.statusNotice?.message == "Export canceled.")
        #expect(model.statusNotice?.kind == .cancellation)
    }

    // MARK: Folder sources & scanning

    @Test func folderSourceManagementAndMissingFolders() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        let root = try TestSupport.makeTemporaryDirectory("FolderSources")
        defer { TestSupport.remove(root) }
        let folder = root.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = try TestSupport.writeFile(at: root.appendingPathComponent("file.txt"))
        let missing = root.appendingPathComponent("missing")

        #expect(!model.isFolderMissing(folder))
        #expect(model.isFolderMissing(file))
        #expect(model.isFolderMissing(missing))

        model.addFolderSources([])
        #expect(model.folderSources.isEmpty)
        #expect(model.selectedVolume == nil)

        model.showingSelectedPhotos = true
        model.addFolderSources([folder, folder])
        #expect(model.folderSources == [folder])
        #expect(model.selectedVolume == folder)
        #expect(!model.showingSelectedPhotos)
        model.selectVolume(nil)
    }

    @Test func scansPicksAndRemovesFolderSource() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        let root = try TestSupport.makeTemporaryDirectory("GalleryScan")
        defer { TestSupport.remove(root) }
        let folder = root.appendingPathComponent("Card")
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0002.JPG"), contents: "jpeg2")
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0002.CR3"), contents: "raw2")
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0001.JPG"), contents: "jpeg1")

        model.addFolderSources([folder])
        let scanned = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 2 }
        #expect(scanned)
        #expect(!model.isRefreshing)
        #expect(model.scanError == nil)
        #expect(model.sortedShots.map(\.baseName) == ["IMG_0001", "IMG_0002"])

        let first = model.sortedShots[0]
        let second = model.sortedShots[1]
        #expect(first.formatLabel == "JPEG")
        #expect(second.formatLabel == "RAW+JPEG")

        model.togglePick(first)
        model.togglePick(second)
        model.setModeOverride(.rawOnly, for: second)
        #expect(model.pickedCount == 2)
        #expect(model.pickedShotList.map(\.baseName) == ["IMG_0001", "IMG_0002"])
        #expect(model.filesToImport(from: model.pickedShotList).map(\.url.lastPathComponent) == [
            "IMG_0001.JPG", "IMG_0002.CR3",
        ])

        model.removeFolderSource(folder)
        #expect(model.folderSources.isEmpty)
        #expect(model.pickedShots.isEmpty)
        #expect(model.modeOverrides.isEmpty)
        #expect(model.selectedVolume == nil)
        #expect(model.shots.isEmpty)
        #expect(!model.isScanning)
    }

    @Test func rescanDropsStalePicksAndMetadata() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        let root = try TestSupport.makeTemporaryDirectory("GalleryRescan")
        defer { TestSupport.remove(root) }
        let folder = root.appendingPathComponent("Card")
        let removedURL = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0001.JPG"), contents: "one")
        let keptURL = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0002.JPG"), contents: "two")

        model.addFolderSources([folder])
        let initialScan = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 2 }
        #expect(initialScan)

        let removed = model.shots.first { $0.baseName == "IMG_0001" }!
        let kept = model.shots.first { $0.baseName == "IMG_0002" }!
        #expect(removed.jpeg.map { TestSupport.pathsMatch($0.url, removedURL) } == true)
        #expect(kept.jpeg.map { TestSupport.pathsMatch($0.url, keptURL) } == true)
        model.togglePick(removed)
        model.togglePick(kept)
        model.setModeOverride(.jpegOnly, for: removed)
        model.shotDates[removed.id] = Date(timeIntervalSince1970: 10)
        model.shotDates[kept.id] = Date(timeIntervalSince1970: 20)

        try FileManager.default.removeItem(at: removedURL)
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0003.JPG"), contents: "three")

        model.refreshSelectedSource()
        let rescan = await TestSupport.waitUntil {
            !model.isRefreshing
                && !model.isScanning
                && model.shots.map(\.baseName).sorted() == ["IMG_0002", "IMG_0003"]
        }
        #expect(rescan)
        #expect(model.sortOrder == .name)
        #expect(model.isPicked(kept))
        #expect(!model.isPicked(removed))
        #expect(model.modeOverrides[removed.id] == nil)
        #expect(model.shotDates[removed.id] == nil)
        #expect(model.shotDates[kept.id] != nil)
        model.selectVolume(nil)
    }

    // MARK: Transfer workflow

    @Test func importAndExportGuardAgainstEachOtherAndEmptySelection() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let destination = try TestSupport.makeTemporaryDirectory("ExportGuard")
        defer { TestSupport.remove(destination) }

        model.importSelected()
        #expect(!model.isImporting)
        #expect(!model.isTransferring)

        model.isExporting = true
        #expect(model.isTransferring)
        model.importSelected()
        #expect(!model.isImporting)
        model.exportSelected(to: destination)
        #expect(model.isExporting)
        model.isExporting = false

        model.isImporting = true
        #expect(model.isTransferring)
        model.exportSelected(to: destination)
        #expect(!model.isExporting)
        model.importSelected()
        #expect(model.isImporting)
        model.isImporting = false
        #expect(!model.isTransferring)
    }

    @Test func exportsPickedShotsEndToEnd() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        let root = try TestSupport.makeTemporaryDirectory("GalleryExport")
        defer { TestSupport.remove(root) }
        let folder = root.appendingPathComponent("Card")
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0002.JPG"), contents: "jpeg2")
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0002.CR3"), contents: "raw2")
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_0001.CR3"), contents: "raw1")
        let destination = root.appendingPathComponent("Out")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        model.addFolderSources([folder])
        let scanned = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 2 }
        #expect(scanned)
        for shot in model.shots {
            model.togglePick(shot)
        }
        #expect(model.filesToImport.count == 3)

        model.exportSelected(to: destination)
        #expect(model.isExporting)
        let finished = await TestSupport.waitUntil { !model.isExporting }
        #expect(finished)
        #expect(model.exportResult == nil)

        let exported = try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted()
        #expect(exported == ["IMG_0001.CR3", "IMG_0002.CR3", "IMG_0002.JPG"])
        #expect(model.statusNotice?.kind == .success)
        #expect(model.statusNotice?.message == "Exported 3 files to “Out”.")
        model.selectVolume(nil)
    }
}

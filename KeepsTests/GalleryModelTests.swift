import Foundation
import Observation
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
        #expect(model.importsPairsSeparately)
        #expect(model.albumTitle == "Keeps")
        #expect(model.sortOrder == .name)
        #expect(model.sortAscending)
        #expect(model.thumbnailSize == 225)
        #expect(model.thumbnailFormat == .jpeg)
        #expect(!model.isSidebarHidden)
        #expect(model.folderSources.isEmpty)

        let folder = URL(fileURLWithPath: "/tmp/Some Folder", isDirectory: true)
        model.defaultImportMode = .rawOnly
        model.importsPairsSeparately = false
        model.confirmImport(toAlbum: "Trips")
        model.sortOrder = .date
        model.sortAscending = false
        model.thumbnailSize = 300
        model.thumbnailFormat = .raw
        model.isSidebarHidden = true
        model.folderSources = [folder]

        let reloaded = GalleryModel(defaults: defaults)
        #expect(reloaded.defaultImportMode == .rawOnly)
        #expect(!reloaded.importsPairsSeparately)
        #expect(reloaded.albumTitle == "Trips")
        #expect(reloaded.sortOrder == .date)
        #expect(!reloaded.sortAscending)
        #expect(reloaded.thumbnailSize == 300)
        #expect(reloaded.thumbnailFormat == .raw)
        #expect(reloaded.isSidebarHidden)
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

    @Test(arguments: [("", "Keeps"), ("   \n\t ", "Keeps"), ("  Summer Trip  ", "Summer Trip")])
    func storedAlbumTitleIsTrimmedAndFallsBack(stored: String, expected: String) {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(stored, forKey: "albumTitle")
        #expect(GalleryModel(defaults: defaults).albumTitle == expected)
    }

    @Test func confirmingAnImportRemembersTheTrimmedAlbum() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults, photoLibrary: FakeLibrary())

        model.confirmImport(toAlbum: "  Summer Trip  ")
        #expect(model.albumTitle == "Summer Trip")
        #expect(GalleryModel(defaults: defaults).albumTitle == "Summer Trip")
        model.confirmImport(toAlbum: " ")
        #expect(model.albumTitle == "Keeps")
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

    @Test func sameNameInDifferentFoldersStaysSeparate() {
        let source = URL(fileURLWithPath: "/Volumes/CARD")
        let paths = ["DCIM/100/IMG_1.JPG", "DCIM/101/IMG_1.JPG", "DCIM/101/IMG_1.CR3", "DCIM/102/IMG_1.CR3"]
        let files = paths.map {
            PhotoFile(url: source.appendingPathComponent($0), kind: $0.hasSuffix("JPG") ? .jpeg : .raw, fileSize: nil)
        }
        let shots = GalleryModel.groupShots(files.reversed(), source: source)
        #expect(shots.map(\.formatLabel) == ["JPEG", "RAW+JPEG", "RAW"])
        #expect(Set(shots.map(\.id)).count == 3)
        #expect(Set(shots.flatMap(\.files)) == Set(files))
    }

    @Test func extraFilesOfTheSameKindBecomeTheirOwnShots() {
        let source = URL(fileURLWithPath: "/Volumes/CARD")
        let files = [("A.JPG", PhotoFile.Kind.jpeg), ("A.jpeg", .jpeg), ("A.DNG", .raw), ("A.RW2", .raw)].map {
            PhotoFile(url: source.appendingPathComponent($0.0), kind: $0.1, fileSize: nil)
        }
        let shots = GalleryModel.groupShots(files, source: source)
        #expect(shots.count == 3)
        #expect(Set(shots.map(\.id)).count == 3)
        #expect(Set(shots.flatMap(\.files)) == Set(files))
    }

    @Test func pairsHEIFWithRAWAndKeepsVideosSeparate() {
        let source = URL(fileURLWithPath: "/Volumes/CARD")
        func file(_ name: String) -> PhotoFile {
            let url = source.appendingPathComponent(name)
            return PhotoFile(url: url, kind: PhotoFile.kind(forExtension: url.pathExtension)!, fileSize: nil)
        }
        let pair = GalleryModel.groupShots([file("A.HIF"), file("A.ARW")], source: source)
        #expect(pair.map(\.formatLabel) == ["RAW+HEIF"])

        let shots = GalleryModel.groupShots(
            [file("A.JPG"), file("A.HIF"), file("A.ARW"), file("A.MOV"), file("B.MP4")],
            source: source
        )
        #expect(shots.map { $0.files.map(\.url.lastPathComponent) } == [
            ["A.HIF", "A.ARW"], ["A.JPG"], ["A.MOV"], ["B.MP4"],
        ])
        #expect(Set(shots.map(\.id)).count == 4)
        #expect(shots[3].id.variant == "B.MP4")
    }

    @Test func videosAreImportedUnderEveryModeAndOverride() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let video = TestSupport.makeVideoShot(baseName: "A")
        for defaultMode in ImportMode.allCases {
            model.defaultImportMode = defaultMode
            for override in [nil] + ImportMode.allCases.map(Optional.some) {
                model.setModeOverride(override, for: video)
                for separately in [true, false] {
                    model.importsPairsSeparately = separately
                    #expect(model.filesToImport(from: [video]) == video.files)
                    #expect(model.importItems(from: [video]).map(\.files) == [video.files])
                }
            }
        }
    }

    @Test func ejectingClosesTheViewerForShotsOnTheVolume() async throws {
        let root = try TestSupport.makeTemporaryDirectory("EjectViewer")
        defer { TestSupport.remove(root) }
        let card = root.appendingPathComponent("Card", isDirectory: true)
        let onCard = card.appendingPathComponent("DCIM", isDirectory: true)
        // Its path starts like the card's, but it is not on it.
        let elsewhere = root.appendingPathComponent("Card 2", isDirectory: true)
        try TestSupport.writeFile(at: onCard.appendingPathComponent("A.MOV"))
        try TestSupport.writeFile(at: elsewhere.appendingPathComponent("B.MOV"))
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        func firstShot(of source: URL) async throws -> Shot {
            model.selectVolume(source)
            let scanned = await TestSupport.waitUntil { !model.isScanning && !model.shots.isEmpty }
            #expect(scanned)
            return try #require(model.shots.first)
        }

        // The card itself, and a folder source on it.
        for source in [card, onCard] {
            model.openShotID = try await firstShot(of: source).id
            model.closeViewer(onVolume: card)
            #expect(model.openShotID == nil)
        }

        let other = try await firstShot(of: elsewhere)
        model.openShotID = other.id
        model.closeViewer(onVolume: card)
        #expect(model.openShotID == other.id)

        // As from the Keeps screen: the card's shot is open, another source is selected.
        let kept = try await firstShot(of: card)
        _ = try await firstShot(of: elsewhere)
        model.openShotID = kept.id
        model.closeViewer(onVolume: card)
        #expect(model.openShotID == nil)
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

    @Test func cachedSortOrderFollowsEveryInput() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shotA = TestSupport.makeShot(baseName: "A")
        let shotB = TestSupport.makeShot(baseName: "B")
        let shotC = TestSupport.makeShot(baseName: "C")
        model.shots = [shotB, shotA]
        #expect(model.sortedShots.map(\.baseName) == ["A", "B"])

        model.shots.append(shotC)
        #expect(model.sortedShots.map(\.baseName) == ["A", "B", "C"])

        model.sortAscending = false
        #expect(model.sortedShots.map(\.baseName) == ["C", "B", "A"])
        model.sortAscending = true
        #expect(model.sortedShots.map(\.baseName) == ["A", "B", "C"])

        // A date that arrives while sorting by name counts after switching.
        model.shotDates[shotC.id] = Date(timeIntervalSince1970: 2)
        model.sortOrder = .date
        #expect(model.sortedShots.map(\.baseName) == ["C", "A", "B"])

        model.shotDates[shotB.id] = Date(timeIntervalSince1970: 1)
        #expect(model.sortedShots.map(\.baseName) == ["B", "C", "A"])
    }

    @Test func filtersDefaultToAllAndAreNotPersisted() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        #expect(model.mediaFilter == .all)
        #expect(model.keepFilter == .all)
        #expect(!model.isFiltering)

        model.mediaFilter = .videos
        model.keepFilter = .kept
        #expect(model.isFiltering)
        let reloaded = GalleryModel(defaults: defaults)
        #expect(reloaded.mediaFilter == .all)
        #expect(reloaded.keepFilter == .all)
    }

    @Test func keepFilterCombinesWithTheMediaFilterAndFollowsThePicks() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = [
            TestSupport.makeShot(baseName: "A"),
            TestSupport.makeVideoShot(baseName: "B"),
            TestSupport.makeShot(baseName: "C"),
            TestSupport.makeVideoShot(baseName: "D"),
        ]
        model.shots = shots
        model.togglePick(shots[0])
        model.togglePick(shots[1])
        var names: [String] { model.sortedShots.map(\.baseName) }

        model.keepFilter = .kept
        #expect(model.isFiltering)
        #expect(names == ["A", "B"])
        model.togglePick(shots[2])
        #expect(names == ["A", "B", "C"])
        model.mediaFilter = .photos
        #expect(names == ["A", "C"])

        model.keepFilter = .notKept
        #expect(names.isEmpty)
        model.togglePick(shots[2])
        #expect(names == ["C"])
        model.mediaFilter = .videos
        #expect(names == ["D"])

        model.keepFilter = .all
        #expect(names == ["B", "D"])
    }

    @Test(arguments: KeepFilter.allCases)
    func picksAreOnlyObservedWithAKeepFilter(filter: KeepFilter) {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shot = TestSupport.makeShot(baseName: "A")
        model.shots = [shot]
        model.keepFilter = filter
        _ = model.sortedShots
        var isChanged = false
        // A cache hit must still be observed.
        withObservationTracking {
            _ = model.sortedShots
        } onChange: {
            MainActor.assumeIsolated { isChanged = true }
        }

        model.togglePick(shot)
        #expect(isChanged == (filter != .all))
    }

    @Test func keepingMovesOnThroughTheNotKeptShots() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await TestSupport.makeModel(
            showing: ["A.JPG", "B.JPG", "C.JPG"], in: folder, defaults: defaults, photoLibrary: FakeLibrary()
        )
        let undo = TestSupport.makeUndoManager()
        model.undoManager = undo
        let shots = model.sortedShots
        var current: Shot.ID? { model.galleryCurrentShotID }
        model.keepFilter = .notKept
        model.selectGalleryShot(shots[1])

        TestSupport.undoStep(undo) { model.togglePickForGallerySelection() }
        #expect(current == shots[2].id)
        #expect(model.gallerySelectedShotIDs == [shots[2].id])
        // The last one: the previous one is next.
        TestSupport.undoStep(undo) { model.togglePickForGallerySelection() }
        #expect(current == shots[0].id)
        TestSupport.undoStep(undo) { model.togglePickForGallerySelection() }
        #expect(model.sortedShots.isEmpty)
        #expect(model.gallerySelectedShotIDs.isEmpty)
        #expect(current == nil)
        #expect(model.gallerySelectionAnchorID == nil)

        undo.undo()
        #expect(model.sortedShots.map(\.id) == [shots[0].id])

        // Undo and Clear Keeps move on too, and so do finished imports.
        model.keepFilter = .kept
        model.selectGalleryShot(shots[1])
        undo.undo()
        #expect(model.sortedShots.map(\.id) == [shots[1].id])
        #expect(current == shots[1].id)
        // Outside an undo step, the undo manager would raise an exception.
        model.undoManager = nil
        model.togglePick(shots[2])
        model.removeImportedPicks(
            Set(shots[1].files.map(\.url)), requested: [shots[1].id: shots[1].files]
        )
        #expect(current == shots[2].id)
        model.clearPicks()
        #expect(current == nil)
        model.selectVolume(nil)
    }

    @Test(arguments: [false, true])
    func keepingSeveralShotsMovesOnToTheFirstOneAfterThem(onKeepsScreen: Bool) async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await TestSupport.makeModel(
            showing: ["A.JPG", "B.JPG", "C.JPG", "D.JPG", "E.JPG", "F.JPG", "G.JPG"],
            in: folder, defaults: defaults, photoLibrary: FakeLibrary()
        )
        if onKeepsScreen {
            for shot in model.sortedShots {
                model.togglePick(shot)
            }
            model.showingSelectedPhotos = true
        } else {
            model.keepFilter = .notKept
        }
        var current: String? { model.visibleShots.first { $0.id == model.galleryCurrentShotID }?.baseName }
        func toggle(_ first: Int, to last: Int) {
            let shots = model.visibleShots
            model.selectGalleryShot(shots[first])
            model.extendGallerySelection(to: shots[last])
            model.togglePickForGallerySelection()
        }

        // A to C: D is next.
        toggle(0, to: 2)
        #expect(current == "D")
        // E and F, with the current shot at the start of the range: G is next.
        toggle(2, to: 1)
        #expect(current == "G")
        // F is gone, so from the last shot the one before the range is next.
        toggle(model.visibleShots.count - 1, to: 1)
        #expect(current == "D")
        #expect(model.gallerySelectedShotIDs.count == 1)
        model.selectVolume(nil)
    }

    @Test func aScanMovesOnFromARemovedShotWithAKeepFilter() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await TestSupport.makeModel(
            showing: ["A.JPG", "B.JPG", "C.JPG"], in: folder, defaults: defaults, photoLibrary: FakeLibrary()
        )
        model.keepFilter = .notKept
        model.selectGalleryShot(model.sortedShots[1])

        TestSupport.remove(folder.appendingPathComponent("B.JPG"))
        model.refreshSelectedSource()
        #expect(await TestSupport.waitUntil { !model.isRefreshing })
        #expect(model.sortedShots.map(\.baseName) == ["A", "C"])
        #expect(model.galleryCurrentShotID == model.sortedShots.last?.id)
        model.selectVolume(nil)
    }

    @Test func theKeepFilterWaitsForTheViewerToClose() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        let model = try await TestSupport.makeModel(
            showing: ["A.JPG", "B.JPG", "D.JPG"], in: folder, defaults: defaults, photoLibrary: FakeLibrary()
        )
        var names: [String] { model.sortedShots.map(\.baseName) }
        model.keepFilter = .notKept
        let shots = model.sortedShots
        model.selectGalleryShot(shots[0])
        model.openViewer(for: shots[0].id)

        model.togglePick(shots[0])
        #expect(names == ["A", "B", "D"])
        // Files added or removed meanwhile still show up.
        try TestSupport.writeFile(at: folder.appendingPathComponent("C.JPG"))
        TestSupport.remove(folder.appendingPathComponent("D.JPG"))
        model.refreshSelectedSource()
        #expect(await TestSupport.waitUntil { !model.isRefreshing })
        #expect(names == ["A", "B", "C"])

        // Kept the second one too, then closed on it.
        model.openShotID = shots[1].id
        model.togglePick(shots[1])
        model.closeViewer(browsedShots: model.sortedShots)
        #expect(names == ["C"])
        #expect(model.gallerySelectedShotIDs == Set(model.sortedShots.map(\.id)))

        // Closed without a list to select from: nothing hidden stays selected.
        model.openViewer(for: model.sortedShots[0].id)
        model.togglePickForCommandShots()
        model.openShotID = nil
        #expect(names.isEmpty)
        #expect(model.gallerySelectedShotIDs.isEmpty)
        #expect(model.galleryCurrentShotID == nil)
        model.selectVolume(nil)
    }

    @Test func mediaFilterLimitsTheSortedShots() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        model.shots = [
            TestSupport.makeShot(baseName: "C"),
            TestSupport.makeVideoShot(baseName: "D"),
            TestSupport.makeShot(baseName: "A"),
            TestSupport.makeVideoShot(baseName: "B"),
        ]
        #expect(model.sortedShots.map(\.baseName) == ["A", "B", "C", "D"])

        model.mediaFilter = .photos
        #expect(model.sortedShots.map(\.baseName) == ["A", "C"])

        model.mediaFilter = .videos
        #expect(model.sortedShots.map(\.baseName) == ["B", "D"])
        model.sortAscending = false
        #expect(model.sortedShots.map(\.baseName) == ["D", "B"])

        model.mediaFilter = .all
        #expect(model.sortedShots.map(\.baseName) == ["D", "C", "B", "A"])
    }

    @Test func picksAreCountedPerSource() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let card = URL(fileURLWithPath: "/Volumes/CARD")
        let folder = URL(fileURLWithPath: "/Photos/Iceland")
        let shots = [
            TestSupport.makeShot(baseName: "A", source: card),
            TestSupport.makeShot(baseName: "B", source: card),
            TestSupport.makeShot(baseName: "A", source: folder),
        ]
        for shot in shots { model.togglePick(shot) }
        #expect(model.pickedCount(in: card) == 2)
        #expect(model.pickedCount(in: folder) == 1)

        model.togglePick(shots[2])
        #expect(model.pickedCount(in: card) == 2)
        #expect(model.pickedCount(in: folder) == 0)
    }

    @Test func mediaFilterPrunesTheSelectionButKeepsThePicks() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { TestSupport.remove(folder) }
        for name in ["A.JPG", "B.MOV", "C.JPG"] {
            _ = try TestSupport.writeFile(at: folder.appendingPathComponent(name))
        }
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        let scanned = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 3 }
        #expect(scanned)
        let shots = model.sortedShots
        for shot in shots { model.togglePick(shot) }
        model.selectGalleryShot(shots[1])
        model.toggleGallerySelection(shots[2])
        model.toggleGallerySelection(shots[0])

        model.mediaFilter = .photos
        #expect(model.gallerySelectedShotIDs == [shots[0].id, shots[2].id])
        #expect(model.commandShots.map(\.id) == [shots[0].id, shots[2].id])
        #expect(model.pickedCount == 3)
        #expect(model.pickedShotList.map(\.id) == shots.map(\.id))

        model.mediaFilter = .videos
        #expect(model.gallerySelectedShotIDs.isEmpty)
        #expect(model.galleryCurrentShotID == nil)
        #expect(model.gallerySelectionAnchorID == nil)
        model.selectAllGalleryShots()
        #expect(model.gallerySelectedShotIDs == [shots[1].id])

        // The Keeps screen is not filtered.
        model.showingSelectedPhotos = true
        #expect(model.visibleShots.map(\.id) == shots.map(\.id))
        model.selectVolume(nil)
    }

    @Test func cachedSortOrderIsStillObserved() async {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shot = TestSupport.makeShot(baseName: "A")

        await confirmation("shots change is observed") { changed in
            _ = model.sortedShots
            withObservationTracking {
                _ = model.sortedShots
            } onChange: {
                changed()
            }
            model.shots = [shot]
        }

        model.sortOrder = .date
        await confirmation("date change is observed") { changed in
            _ = model.sortedShots
            withObservationTracking {
                _ = model.sortedShots
            } onChange: {
                changed()
            }
            model.shotDates[shot.id] = Date(timeIntervalSince1970: 1)
        }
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

    @Test func formatCheckboxesAlwaysLeaveOneFormatIncluded() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let both = TestSupport.makeShot(baseName: "BOTH")
        let jpegOnly = TestSupport.makeShot(baseName: "JPEG", hasRAW: false)

        model.setImportsFile(false, kind: .raw, for: both)
        #expect(model.effectiveMode(for: both) == .jpegOnly)
        model.setImportsFile(false, kind: .jpeg, for: both)
        #expect(model.effectiveMode(for: both) == .jpegOnly)
        model.setImportsFile(true, kind: .raw, for: both)
        #expect(model.effectiveMode(for: both) == .both)
        model.setImportsFile(false, kind: .jpeg, for: both)
        #expect(model.effectiveMode(for: both) == .rawOnly)

        model.setImportsFile(false, kind: .jpeg, for: jpegOnly)
        #expect(model.modeOverrides[jpegOnly.id] == nil)
        #expect(model.effectiveMode(for: jpegOnly) == .jpegOnly)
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

    @Test func importItemsPairRawAndJPEGUnlessSetToSeparate() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let both = TestSupport.makeShot(baseName: "B", hasJPEG: true, hasRAW: true)
        let jpegOnly = TestSupport.makeShot(baseName: "A", hasJPEG: true, hasRAW: false)
        let rawOnly = TestSupport.makeShot(baseName: "C", hasJPEG: false, hasRAW: true)
        let jpegChosen = TestSupport.makeShot(baseName: "D", hasJPEG: true, hasRAW: true)
        let rawChosen = TestSupport.makeShot(baseName: "E", hasJPEG: true, hasRAW: true)
        model.setModeOverride(.jpegOnly, for: jpegChosen)
        model.setModeOverride(.rawOnly, for: rawChosen)
        let shots = [both, jpegOnly, rawOnly, jpegChosen, rawChosen]

        func names() -> [[String]] {
            model.importItems(from: shots).map { $0.files.map(\.url.lastPathComponent) }
        }
        #expect(names() == [["B.JPG"], ["B.CR3"], ["A.JPG"], ["C.CR3"], ["D.JPG"], ["E.CR3"]])

        model.importsPairsSeparately = false
        #expect(names() == [["B.JPG", "B.CR3"], ["A.JPG"], ["C.CR3"], ["D.JPG"], ["E.CR3"]])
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

    @Test func removingTheOpenFolderShowsItsNeighbor() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let root = try TestSupport.makeTemporaryDirectory("Neighbors")
        defer { TestSupport.remove(root) }
        let sources = ["Card", "A", "B", "C", "D"].map {
            root.appendingPathComponent($0, isDirectory: true)
        }
        for source in sources {
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        }
        let (card, a, b, c, d) = (sources[0], sources[1], sources[2], sources[3], sources[4])
        let missing = root.appendingPathComponent("Missing", isDirectory: true)
        model.volumes = [card]
        model.folderSources = [a, b, missing, c, d]

        // Another folder is open.
        model.selectVolume(c)
        model.removeFolderSource(d)
        #expect(model.selectedVolume == c)

        // The one above, but not a folder that no longer exists.
        model.removeFolderSource(c)
        #expect(model.selectedVolume == b)
        model.removeFolderSource(b)
        #expect(model.selectedVolume == a)
        model.removeFolderSource(a)
        #expect(model.selectedVolume == card)

        // Nothing above: the one below.
        model.volumes = []
        model.folderSources = [a, missing, b]
        model.selectVolume(a)
        model.removeFolderSource(a)
        #expect(model.selectedVolume == b)
        model.removeFolderSource(b)
        #expect(model.selectedVolume == nil)

        // The Keeps screen stays open.
        model.folderSources = [a, b]
        model.selectVolume(b)
        model.showingSelectedPhotos = true
        model.removeFolderSource(b)
        #expect(model.showingSelectedPhotos)
        #expect(model.selectedVolume == nil)
    }

    @Test func theFirstAvailableSourceIsSelectedByItself() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = try TestSupport.makeTemporaryDirectory("FirstSource")
        defer { TestSupport.remove(root) }
        let sources = ["Card", "A", "B"].map { root.appendingPathComponent($0, isDirectory: true) }
        for source in sources {
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        }
        let (card, a, b) = (sources[0], sources[1], sources[2])
        let missing = root.appendingPathComponent("Missing", isDirectory: true)
        defaults.set([missing, a, b].map(\.path), forKey: "folderSources")

        /// Launches Keeps with these cards inserted.
        func launch(cards: [URL]) -> GalleryModel {
            let model = GalleryModel(defaults: defaults)
            model.updateVolumes(cards, keys: Dictionary(uniqueKeysWithValues: cards.map { ($0, $0.path) }))
            return model
        }
        // Cards come first in the sidebar.
        let withCard = launch(cards: [card])
        #expect(withCard.selectedVolume == card)
        // Once the card is gone, the first folder that exists.
        withCard.updateVolumes([], keys: [:])
        #expect(withCard.selectedVolume == a)
        withCard.selectVolume(nil)

        let model = launch(cards: [])
        #expect(model.selectedVolume == a)
        // A new card doesn't take over from an open folder.
        model.selectVolume(b)
        model.updateVolumes([card], keys: [card: "card"])
        #expect(model.selectedVolume == b)
        // The Keeps screen stays open.
        model.selectVolume(nil)
        model.showingSelectedPhotos = true
        model.updateVolumes([], keys: [:])
        #expect(model.showingSelectedPhotos)
        #expect(model.selectedVolume == nil)
    }

    @Test func undoingTheRemovalOfTheOnlyFolderOpensIt() throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory("OnlyFolder")
        defer { TestSupport.remove(folder) }
        let model = GalleryModel(defaults: defaults)
        let undo = TestSupport.makeUndoManager()
        model.undoManager = undo
        model.addFolderSources([folder])

        TestSupport.undoStep(undo) { model.removeFolderSource(folder) }
        #expect(model.selectedVolume == nil)
        undo.undo()
        #expect(model.selectedVolume == folder)
        model.selectVolume(nil)
    }

    @Test func removingASourceDropsOverridesOfUnpickedShots() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let removed = TestSupport.makeShot(baseName: "A", source: URL(fileURLWithPath: "/photos/one"))
        let kept = TestSupport.makeShot(baseName: "A", source: URL(fileURLWithPath: "/photos/two"))
        model.setModeOverride(.jpegOnly, for: removed)
        model.setModeOverride(.rawOnly, for: kept)
        model.removeFolderSource(removed.source)
        #expect(model.modeOverrides == [kept.id: .rawOnly])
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

    @Test func removeImportedPicksUnpicksOnlyFullyImportedShots() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        let done = TestSupport.makeShot(baseName: "IMG_0001")
        let partial = TestSupport.makeShot(baseName: "IMG_0002")
        let unrelated = TestSupport.makeShot(baseName: "IMG_0003")
        for shot in [done, partial, unrelated] {
            model.togglePick(shot)
        }

        let partialJPEG = partial.jpeg!.url
        let imported = Set(done.files.map(\.url) + [partialJPEG])
        let requested: [Shot.ID: [PhotoFile]] = [
            done.id: done.files,
            partial.id: partial.files,
            unrelated.id: unrelated.files,
        ]
        model.removeImportedPicks(imported, requested: requested)

        #expect(!model.isPicked(done))
        #expect(model.isPicked(partial))
        #expect(model.isPicked(unrelated))
    }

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

    // MARK: Undo

    @Test func undoAndRedoOfPickToggle() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let undo = TestSupport.makeUndoManager()
        model.undoManager = undo
        let shot = TestSupport.makeShot(baseName: "A")

        TestSupport.undoStep(undo) { model.togglePick(shot) }
        #expect(model.isPicked(shot))
        #expect(undo.undoActionName == "Keep")
        undo.undo()
        #expect(!model.isPicked(shot))
        #expect(undo.canRedo)
        undo.redo()
        #expect(model.isPicked(shot))
    }

    @Test func undoOfClearPicksRestoresEveryPick() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = ["A", "B"].map { TestSupport.makeShot(baseName: $0) }
        for shot in shots {
            model.togglePick(shot)
        }
        let undo = TestSupport.makeUndoManager()
        model.undoManager = undo

        TestSupport.undoStep(undo) { model.clearPicks() }
        #expect(model.pickedCount == 0)
        #expect(undo.undoActionName == "Clear Keeps")
        undo.undo()
        #expect(model.pickedShots == Set(shots.map(\.id)))
    }

    @Test func undoOfRemoveFolderRestoresIndexPicksAndOverrides() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let first = URL(fileURLWithPath: "/photos/one")
        let middle = URL(fileURLWithPath: "/photos/two")
        let last = URL(fileURLWithPath: "/photos/three")
        model.folderSources = [first, middle, last]
        let shot = TestSupport.makeShot(baseName: "A", source: middle)
        model.togglePick(shot)
        model.setModeOverride(.jpegOnly, for: shot)
        let undo = TestSupport.makeUndoManager()
        model.undoManager = undo

        TestSupport.undoStep(undo) { model.removeFolderSource(middle) }
        #expect(model.folderSources == [first, last])
        #expect(!model.isPicked(shot))
        #expect(model.modeOverrides.isEmpty)

        undo.undo()
        #expect(model.folderSources == [first, middle, last])
        #expect(model.isPicked(shot))
        #expect(model.modeOverrides[shot.id] == .jpegOnly)
        #expect(model.selectedVolume == nil)

        undo.redo()
        #expect(model.folderSources == [first, last])
        #expect(!model.isPicked(shot))
        #expect(model.modeOverrides.isEmpty)
    }

    @Test func importThatRemovesPicksClearsUndo() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let undo = TestSupport.makeUndoManager()
        model.undoManager = undo
        let shot = TestSupport.makeShot(baseName: "A")

        TestSupport.undoStep(undo) { model.togglePick(shot) }
        #expect(undo.canUndo)
        model.removeImportedPicks(Set(shot.files.map(\.url)), requested: [shot.id: shot.files])
        #expect(!model.isPicked(shot))
        #expect(!undo.canUndo)
    }

    // MARK: Selection on the picks screen

    @Test func selectedPhotosSelectionFollowsThePicks() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)

        let root = try TestSupport.makeTemporaryDirectory("PicksSelection")
        defer { TestSupport.remove(root) }
        let folder = root.appendingPathComponent("Card")
        for name in ["IMG_0001.JPG", "IMG_0002.JPG", "IMG_0003.JPG", "IMG_0004.JPG"] {
            _ = try TestSupport.writeFile(at: folder.appendingPathComponent(name))
        }

        model.addFolderSources([folder])
        let scanned = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 4 }
        #expect(scanned)
        let shots = model.sortedShots
        for shot in shots {
            model.togglePick(shot)
        }

        model.showingSelectedPhotos = true
        #expect(model.visibleShots.map(\.id) == shots.map(\.id))
        model.selectAllGalleryShots()
        #expect(model.gallerySelectedShotIDs == Set(shots.map(\.id)))
        #expect(model.galleryCurrentShotID == shots[0].id)

        #expect(model.moveGallerySelection(by: 1, extending: false))
        #expect(model.galleryCurrentShotID == shots[1].id)

        // Removing the current shot selects the one that took its place.
        model.togglePick(shots[1])
        #expect(model.gallerySelectedShotIDs == [shots[2].id])
        #expect(model.galleryCurrentShotID == shots[2].id)
        #expect(model.gallerySelectionAnchorID == shots[2].id)

        // Removing the last shot selects the new last shot.
        #expect(model.moveGallerySelection(by: 1, extending: false))
        #expect(model.galleryCurrentShotID == shots[3].id)
        model.togglePick(shots[3])
        #expect(model.galleryCurrentShotID == shots[2].id)

        // Menu commands act on the selected picks.
        model.selectGalleryShot(shots[0])
        model.toggleGallerySelection(shots[2])
        #expect(model.commandShots.map(\.id) == [shots[0].id, shots[2].id])
        model.togglePickForCommandShots()
        #expect(model.pickedCount == 0)
        #expect(model.gallerySelectedShotIDs.isEmpty)
        model.selectVolume(nil)
    }

    @Test func viewerClosesWhenTheSourceOrScreenChanges() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shot = TestSupport.makeShot(baseName: "A")
        model.shots = [shot]

        model.openShotID = shot.id
        model.showingSelectedPhotos = true
        #expect(model.openShotID == nil)

        model.showingSelectedPhotos = false
        model.openShotID = shot.id
        model.selectVolume(nil)
        #expect(model.openShotID == nil)
    }

    @Test func closingTheViewerSelectsTheShotItShowedLast() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["A.JPG", "B.JPG", "C.JPG", "D.JPG"] {
            _ = try TestSupport.writeFile(at: folder.appendingPathComponent(name))
        }
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        let scanned = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 4 }
        #expect(scanned)
        let shots = model.sortedShots

        // Opened on the first shot, moved on to the third.
        model.selectGalleryShot(shots[0])
        model.openShotID = shots[0].id
        model.openShotID = shots[2].id
        model.closeViewer(browsedShots: shots)
        #expect(model.openShotID == nil)
        #expect(model.gallerySelectedShotIDs == [shots[2].id])
        #expect(model.galleryCurrentShotID == shots[2].id)

        // Closing without moving on keeps a selection of several shots.
        model.toggleGallerySelection(shots[3])
        let selection = model.gallerySelectedShotIDs
        #expect(selection.count == 2)
        model.openShotID = model.galleryCurrentShotID
        model.closeViewer(browsedShots: shots)
        #expect(model.gallerySelectedShotIDs == selection)

        // A shot removed from the picks in the viewer: its neighbor is selected.
        for shot in shots { model.togglePick(shot) }
        model.showingSelectedPhotos = true
        model.selectGalleryShot(shots[0])
        model.openShotID = shots[1].id
        model.togglePick(shots[1])
        model.closeViewer(browsedShots: shots)
        #expect(model.gallerySelectedShotIDs == [shots[2].id])
        model.openShotID = shots[3].id
        model.togglePick(shots[3])
        model.closeViewer(browsedShots: shots)
        #expect(model.gallerySelectedShotIDs == [shots[2].id])
        model.selectVolume(nil)
    }

    @Test func openViewerIgnoresShotsThatAreNoLongerOnScreen() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("A.JPG"))
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 1 })
        let id = try #require(model.shots.first?.id)

        model.openViewer(for: id)
        #expect(model.openShotID == id)

        model.selectVolume(nil)
        model.openViewer(for: id)
        #expect(model.openShotID == nil)
    }

    @Test func failedRefreshClosesTheViewer() async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try TestSupport.writeFile(at: folder.appendingPathComponent("A.JPG"))
        let model = GalleryModel(defaults: defaults)
        model.addFolderSources([folder])
        #expect(await TestSupport.waitUntil { !model.isScanning && model.shots.count == 1 })
        model.openShotID = try #require(model.shots.first?.id)

        try FileManager.default.removeItem(at: folder)
        model.refreshSelectedSource()
        #expect(await TestSupport.waitUntil { model.scanError != nil })
        #expect(model.openShotID == nil)
        model.selectVolume(nil)
    }

    @Test func viewerCommandsNeedAnOpenShotAndGetIncreasingIDs() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shot = TestSupport.makeShot(baseName: "A")

        model.sendViewerCommand(.next)
        #expect(model.viewerRequest == nil)

        model.openShotID = shot.id
        model.sendViewerCommand(.zoomIn)
        let first = model.viewerRequest
        #expect(first?.command == .zoomIn)
        model.sendViewerCommand(.next)
        #expect(model.viewerRequest?.command == .next)
        #expect((model.viewerRequest?.id ?? 0) > (first?.id ?? 0))

        model.openShotID = nil
        let last = model.viewerRequest
        model.sendViewerCommand(.close)
        #expect(model.viewerRequest == last)
    }

    @Test func menuCommandsActOnTheViewerShotOrTheGallerySelection() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let shots = ["A", "B", "C"].map { TestSupport.makeShot(baseName: $0) }
        model.shots = shots

        model.selectGalleryShot(shots[1])
        model.toggleGallerySelection(shots[2])
        #expect(model.commandShots.map(\.id) == [shots[1].id, shots[2].id])

        model.openShotID = shots[0].id
        #expect(model.commandShots.map(\.id) == [shots[0].id])
        model.togglePickForCommandShots()
        #expect(model.isPicked(shots[0]))
        #expect(!model.isPicked(shots[1]))

        model.openShotID = nil
        model.togglePickForCommandShots()
        #expect(model.isPicked(shots[1]))
        #expect(model.isPicked(shots[2]))
    }

    // MARK: Eject

    @Test func ejectAsksWhenPicksComeFromTheCardAndWaitsForTransfers() {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = GalleryModel(defaults: defaults)
        let card = URL(fileURLWithPath: "/Volumes/TESTCARD")
        model.volumes = [card]
        model.togglePick(TestSupport.makeShot(baseName: "A", source: card))

        model.isImporting = true
        model.requestEject(card)
        #expect(model.ejectConfirmation == nil)
        model.isImporting = false

        model.requestEject(card)
        #expect(model.ejectConfirmation == card)
    }
}

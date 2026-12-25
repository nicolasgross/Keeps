import Foundation
import Testing
@testable import Keeps

@Suite("Saved Keeps")
struct KeepsStoreTests {
    /// Temporary folders and a store file shared by the models of one test.
    private struct Fixture {
        let root: URL
        let store: KeepsStore
        let defaults: UserDefaults
        let suiteName: String

        init() throws {
            root = try TestSupport.makeTemporaryDirectory("KeepsStore")
            store = KeepsStore(fileURL: root.appendingPathComponent("Support/Keeps.json"))
            (defaults, suiteName) = TestSupport.makeDefaults()
        }

        func model() -> GalleryModel {
            GalleryModel(defaults: defaults, keepsStore: store)
        }

        /// A folder holding one RAW+JPEG pair and a JPEG in a subfolder.
        func makePhotos(_ name: String = "Card") throws -> URL {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_1.JPG"), contents: "jpeg1")
            try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_1.CR3"), contents: "raw1")
            try TestSupport.writeFile(at: folder.appendingPathComponent("DCIM/100/IMG_2.JPG"), contents: "jpeg2")
            return folder
        }

        func cleanUp() {
            TestSupport.remove(root)
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    /// Scans `folder` as a folder source, keeps everything and writes the file.
    private func keepAll(in folder: URL, model: GalleryModel) async -> [Shot] {
        model.addFolderSources([folder])
        let scanned = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 2 }
        #expect(scanned)
        model.selectAllGalleryShots()
        model.togglePickForGallerySelection()
        model.saveKeepsNow()
        return model.shots
    }

    private func restore(_ model: GalleryModel, count: Int) async {
        model.restoreKeeps()
        let restored = await TestSupport.waitUntil { model.pickedCount == count }
        #expect(restored)
    }

    private func savedFileNames(_ store: KeepsStore) throws -> [String] {
        try store.load().values.flatMap(\.shots).flatMap(\.files).map(\.name).sorted()
    }

    private static let allNames = ["IMG_1.CR3", "IMG_1.JPG", "IMG_2.JPG"]

    @Test func restoresKeepsWithModeInASecondModel() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let first = fixture.model()
        let shots = await keepAll(in: folder, model: first)
        let pair = try #require(shots.first { $0.hasBoth })
        first.setModeOverride(.rawOnly, for: pair)
        first.saveKeepsNow()
        first.selectVolume(nil)

        let saved = try #require(try fixture.store.load()[KeepsStore.folderKey(folder)])
        #expect(Set(saved.shots.map(\.folder)) == ["", "DCIM/100"])

        let second = fixture.model()
        await restore(second, count: 2)
        #expect(second.pickedShots == Set(shots.map(\.id)))
        #expect(second.modeOverrides == [pair.id: .rawOnly])
        #expect(Set(second.pickedShotList.flatMap(\.files).map(\.url.lastPathComponent)) == Set(Self.allNames))
        let dated = await TestSupport.waitUntil { second.shotDates.count == 2 }
        #expect(dated)
    }

    @Test func restoresHEIFPairsAndVideosWithTheSameIDs() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = fixture.root.appendingPathComponent("Card", isDirectory: true)
        for name in ["A.HIF", "A.ARW", "A.MOV"] {
            try TestSupport.writeFile(at: folder.appendingPathComponent(name), contents: name)
        }
        let first = fixture.model()
        let shots = await keepAll(in: folder, model: first)
        #expect(shots.map(\.formatLabel) == ["RAW+HEIF", "MOV"])

        let second = fixture.model()
        await restore(second, count: 2)
        #expect(second.pickedShots == Set(shots.map(\.id)))
        #expect(second.pickedShotList.map { $0.files.map(\.url.lastPathComponent) } == [["A.HIF", "A.ARW"], ["A.MOV"]])
    }

    @Test func changedFilesDecideWhetherAShotComesBack() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let first = fixture.model()
        _ = await keepAll(in: folder, model: first)
        first.selectVolume(nil)

        // One file of the pair is edited; the single JPEG is replaced.
        try TestSupport.writeFile(at: folder.appendingPathComponent("IMG_1.JPG"), contents: "edited jpeg")
        try TestSupport.writeFile(at: folder.appendingPathComponent("DCIM/100/IMG_2.JPG"), contents: "other photo")

        let second = fixture.model()
        await restore(second, count: 1)
        let pair = try #require(second.pickedShotList.first)
        #expect(pair.hasBoth)
        #expect(pair.jpeg?.fileSize == 11)
    }

    /// A shift by whole time zone steps still is the same photo.
    @Test(arguments: [(3_600.0, 2), (600.0, 1), (30 * 3_600.0, 1)])
    func shiftedDates(shift: TimeInterval, expected: Int) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let first = fixture.model()
        _ = await keepAll(in: folder, model: first)
        first.selectVolume(nil)

        let url = folder.appendingPathComponent("DCIM/100/IMG_2.JPG")
        let date = try #require(CardScanner.photoFile(at: url)?.modificationDate)
        try FileManager.default.setAttributes(
            [.modificationDate: date.addingTimeInterval(shift)], ofItemAtPath: url.path
        )

        let second = fixture.model()
        await restore(second, count: expected)
    }

    @Test func ejectedCardKeepsItsEntryAndGetsItsKeepsBack() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let card = try fixture.makePhotos()
        let model = fixture.model()
        model.updateVolumes([card], keys: [card: "volume:A"])
        model.selectVolume(card)
        let scanned = await TestSupport.waitUntil { !model.isScanning && model.shots.count == 2 }
        #expect(scanned)
        model.selectAllGalleryShots()
        model.togglePickForGallerySelection()
        let ids = model.pickedShots

        // Ejected before the delayed save ran.
        model.updateVolumes([], keys: [:])
        #expect(model.pickedShots.isEmpty)
        #expect(model.selectedVolume == nil)
        model.saveKeepsNow()
        #expect(try savedFileNames(fixture.store) == Self.allNames)

        // Another card at the same path gets none of them.
        model.updateVolumes([card], keys: [card: "volume:B"])
        model.saveKeepsNow()
        #expect(model.pickedShots.isEmpty)
        #expect(try savedFileNames(fixture.store) == Self.allNames)

        // Swapped back without the list of volumes changing.
        model.updateVolumes([card], keys: [card: "volume:A"])
        let restored = await TestSupport.waitUntil { model.pickedShots == ids }
        #expect(restored)

        // And swapped again while its Keeps are in the list.
        model.updateVolumes([card], keys: [card: "volume:B"])
        #expect(model.pickedShots.isEmpty)
        model.saveKeepsNow()
        #expect(try savedFileNames(fixture.store) == Self.allNames)
        model.selectVolume(nil)
    }

    @Test func missingFolderKeepsItsEntryUntilItReturns() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let first = fixture.model()
        _ = await keepAll(in: folder, model: first)
        first.selectVolume(nil)
        let away = fixture.root.appendingPathComponent("Away")
        try FileManager.default.moveItem(at: folder, to: away)

        let other = try fixture.makePhotos("Other")
        let second = fixture.model()
        second.restoreKeeps()
        _ = await keepAll(in: other, model: second)
        #expect(second.pickedCount == 2)
        #expect(try savedFileNames(fixture.store) == (Self.allNames + Self.allNames).sorted())
        second.selectVolume(nil)

        try FileManager.default.moveItem(at: away, to: folder)
        // Refreshes that find the same cards as before. Repeated, as one is
        // skipped while an earlier check of the folder has not reported back.
        let restored = await TestSupport.waitUntil {
            second.updateVolumes([], keys: [:])
            return second.pickedCount == 4
        }
        #expect(restored)
    }

    @Test(arguments: [true, false])
    func removingAFolderDeletesItsEntryAndUndoBringsItBack(isLoaded: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let first = fixture.model()
        _ = await keepAll(in: folder, model: first)
        first.selectVolume(nil)

        let model = fixture.model()
        if isLoaded {
            await restore(model, count: 2)
        }
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo

        undo.beginUndoGrouping()
        model.removeFolderSource(model.folderSources[0])
        undo.endUndoGrouping()
        model.saveKeepsNow()
        #expect(try fixture.store.load().isEmpty)

        undo.undo()
        let restored = await TestSupport.waitUntil { model.pickedCount == 2 }
        #expect(restored)
        model.saveKeepsNow()
        #expect(try savedFileNames(fixture.store) == Self.allNames)

        undo.redo()
        model.saveKeepsNow()
        #expect(model.pickedShots.isEmpty)
        #expect(try fixture.store.load().isEmpty)
    }

    @Test func pulledCardThatIsAlsoAFolderSourceIsDeselectedAndRestoredInFull() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let card = try fixture.makePhotos()
        let model = fixture.model()
        model.updateVolumes([card], keys: [card: "volume:A"])
        _ = await keepAll(in: card, model: model)

        // The folder disappears with the card.
        let pulled = fixture.root.appendingPathComponent("Pulled")
        try FileManager.default.moveItem(at: card, to: pulled)
        model.updateVolumes([], keys: [:])
        #expect(model.selectedVolume == nil)
        #expect(model.shots.isEmpty)

        try FileManager.default.moveItem(at: pulled, to: card)
        model.updateVolumes([card], keys: [card: "volume:A"])
        let restored = await TestSupport.waitUntil { model.pickedShotList.count == 2 }
        #expect(restored)
        #expect(model.pickedCount == 2)
        model.selectVolume(nil)
    }

    /// Makes `folder` unreadable until the returned closure runs.
    private func lock(_ folder: URL) throws -> () -> Void {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        return {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
    }

    @Test func keepsInAnUnreadableFolderAreRestoredAsSaved() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let first = fixture.model()
        let shots = await keepAll(in: folder, model: first)
        first.selectVolume(nil)

        let unlock = try lock(folder.appendingPathComponent("DCIM/100"))
        defer { unlock() }
        let second = fixture.model()
        await restore(second, count: 2)
        #expect(second.pickedShots == Set(shots.map(\.id)))
        second.saveKeepsNow()
        #expect(try savedFileNames(fixture.store) == Self.allNames)
    }

    @Test func rescanKeepsShotsOfSkippedFolders() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let model = fixture.model()
        let shots = await keepAll(in: folder, model: model)

        let unlock = try lock(folder.appendingPathComponent("DCIM/100"))
        defer { unlock() }
        model.refreshSelectedSource()
        let rescanned = await TestSupport.waitUntil { !model.isRefreshing && model.shots.count == 1 }
        #expect(rescanned)
        #expect(model.scanWarning != nil)
        #expect(model.pickedShots == Set(shots.map(\.id)))
        model.saveKeepsNow()
        #expect(try savedFileNames(fixture.store) == Self.allNames)
        model.selectVolume(nil)
    }

    @Test func importFinishingAfterTheCardWasPulledRemovesItsSavedKeeps() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let card = try fixture.makePhotos()
        let model = fixture.model()
        model.updateVolumes([card], keys: [card: "volume:A"])
        let shots = await keepAll(in: card, model: model)
        let pair = try #require(shots.first { $0.hasBoth })
        let single = try #require(shots.first { !$0.hasBoth })
        let requested = Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0.files) })
        let references = model.savedReferences(for: shots)

        model.updateVolumes([], keys: [:])
        model.removeImportedPicks(Set(pair.files.map(\.url)), requested: requested, references: references)
        model.saveKeepsNow()
        #expect(try savedFileNames(fixture.store) == single.files.map(\.url.lastPathComponent))

        model.removeImportedPicks(Set(single.files.map(\.url)), requested: requested, references: references)
        model.saveKeepsNow()
        #expect(try fixture.store.load().isEmpty)
    }

    @Test func missingFolderSourceHasADirectoryURL() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let path = fixture.root.appendingPathComponent("NotMounted").path
        fixture.defaults.set([path], forKey: "folderSources")
        #expect(fixture.model().folderSources == [URL(fileURLWithPath: path, isDirectory: true)])
    }

    @Test func oldEntriesExpireExceptForListedFolders() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let listed = fixture.root.appendingPathComponent("Listed")
        let old = Date.now.addingTimeInterval(-KeepsStore.retention - 60)
        let recent = Date.now.addingTimeInterval(-KeepsStore.retention + 60)
        try fixture.store.save([
            "volume:old": .init(lastSeen: old, shots: []),
            "volume:recent": .init(lastSeen: recent, shots: []),
            KeepsStore.folderKey(listed): .init(lastSeen: old, shots: []),
        ])
        fixture.defaults.set([listed.path], forKey: "folderSources")

        // Any change writes the loaded content back.
        let model = fixture.model()
        model.pickedShots = []
        model.saveKeepsNow()
        #expect(try Set(fixture.store.load().keys) == ["volume:recent", KeepsStore.folderKey(listed)])
    }

    @Test func unpickingAndClearingRemoveTheEntry() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let folder = try fixture.makePhotos()
        let model = fixture.model()
        let shots = await keepAll(in: folder, model: model)

        model.togglePick(shots[0])
        // Written by the delayed save, without asking for it.
        let shrunk = await TestSupport.waitUntil {
            (try? fixture.store.load())?.values.flatMap(\.shots).count == 1
        }
        #expect(shrunk)
        model.clearPicks()
        model.saveKeepsNow()
        #expect(try fixture.store.load().isEmpty)
        model.selectVolume(nil)
    }

    /// A file cut off in the middle, and one with an import mode that only a
    /// newer version knows.
    @Test(arguments: [
        #"{"volume:card":{"lastSeen":0,"sho"#,
        #"{"volume:card":{"lastSeen":0,"shots":[{"folder":"","baseName":"A","variant":"","files":[],"mode":"new"}]}}"#,
    ])
    func anUnreadableFileIsSetAsideInsteadOfOverwritten(contents: String) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try TestSupport.writeFile(at: fixture.store.fileURL, contents: contents)

        let model = fixture.model()
        let file = try #require(model.unreadableKeeps)
        #expect(file.isSetAside)
        #expect(file.message.contains(file.fileURL.lastPathComponent))
        let shots = await keepAll(in: try fixture.makePhotos(), model: model)
        #expect(shots.count == 2)
        #expect(try String(contentsOf: file.fileURL, encoding: .utf8) == contents)
        #expect(try savedFileNames(fixture.store) == Self.allNames)
        #expect(fixture.model().unreadableKeeps == nil)
        model.selectVolume(nil)
    }

    @Test func anUnreadableFileThatCannotBeRenamedStaysAsItIs() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try TestSupport.writeFile(at: fixture.store.fileURL, contents: "not json")
        let folder = fixture.store.fileURL.deletingLastPathComponent()
        func setPermissions(_ permissions: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: folder.path)
        }
        try setPermissions(0o500)
        defer { try? setPermissions(0o700) }

        let model = fixture.model()
        #expect(model.unreadableKeeps?.isSetAside == false)
        // Even once saving would work again.
        try setPermissions(0o700)
        _ = await keepAll(in: try fixture.makePhotos(), model: model)
        #expect(try String(contentsOf: fixture.store.fileURL, encoding: .utf8) == "not json")
        model.selectVolume(nil)
    }

    @Test func aMissingFileIsNoProblem() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        #expect(try fixture.store.load().isEmpty)
        #expect(fixture.model().unreadableKeeps == nil)
    }

    /// `MyApp` relies on this to leave the user's Keeps alone under test.
    @Test func testHostSetsTheTestConfigurationVariable() {
        #expect(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
    }
}

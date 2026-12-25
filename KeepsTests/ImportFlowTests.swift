import Foundation
import Testing
@testable import Keeps

/// What the model does once an import finishes, fails or is cancelled. Photos
/// is always the stand-in.
@Suite("After an import")
struct ImportFlowTests {
    /// Runs `body` with a model that shows a folder with these files, keeps
    /// all of them and imports into `fake`.
    private func withModel(
        keeping fileNames: [String],
        fake: FakeLibrary,
        _ body: (GalleryModel) async throws -> Void
    ) async throws {
        let (defaults, suiteName) = TestSupport.makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let folder = try TestSupport.makeTemporaryDirectory("ImportFlow")
        defer { TestSupport.remove(folder) }
        let model = try await TestSupport.makeModel(
            showing: fileNames, in: folder, defaults: defaults, photoLibrary: fake
        )
        for shot in model.sortedShots {
            model.togglePick(shot)
        }
        try await body(model)
        model.selectVolume(nil)
    }

    private func finishImport(of model: GalleryModel) async throws {
        try #require(await TestSupport.waitUntil { !model.isImporting })
    }

    private func runImport(of model: GalleryModel) async throws {
        model.importSelected()
        #expect(model.isImporting)
        try await finishImport(of: model)
    }

    private func keeps(_ model: GalleryModel) -> [String] {
        model.pickedShotList.map(\.baseName)
    }

    @Test func importingEverythingRemovesAllKeeps() async throws {
        let fake = FakeLibrary()
        try await withModel(keeping: ["A.JPG", "B.JPG"], fake: fake) { model in
            // Keep them again, this time so that it can be undone.
            model.clearPicks()
            let undo = TestSupport.makeUndoManager()
            model.undoManager = undo
            for shot in model.sortedShots {
                TestSupport.undoStep(undo) { model.togglePick(shot) }
            }
            #expect(undo.canUndo)

            try await runImport(of: model)

            #expect(fake.library == ["A.JPG", "B.JPG"])
            #expect(fake.album == fake.library)
            #expect(keeps(model).isEmpty)
            #expect(!undo.canUndo)
            #expect(model.importResult == nil)
            #expect(model.importError == nil)
            #expect(model.lastImportSummary == "Imported 2 files to Keeps.")
            #expect(model.statusNotice?.kind == .success)
            #expect(model.statusNotice?.message == "Successfully imported 2 files to “Keeps” in Photos.")
        }
    }

    @Test func aRejectedFileStaysAKeep() async throws {
        let fake = FakeLibrary()
        try await withModel(keeping: ["A.JPG", "bad.JPG", "C.JPG"], fake: fake) { model in
            try await runImport(of: model)

            #expect(fake.album == ["A.JPG", "C.JPG"])
            #expect(keeps(model) == ["bad"])
            #expect(model.importResult?.rejectedCount == 1)
            #expect(model.importError == nil)
            #expect(model.lastImportSummary == "Imported 2 of 3 files to Keeps (1 rejected).")
            #expect(model.statusNotice == nil)
        }
    }

    @Test func aPairStaysAKeepUnlessBothFilesAreImported() async throws {
        let fake = FakeLibrary()
        let files = ["refused.JPG", "refused.CR3", "Whole.JPG", "Whole.CR3"]
        try await withModel(keeping: files, fake: fake) { model in
            // One photo per pair. Photos refuses the "refused" one, and takes
            // only the first of its files on their own.
            model.importsPairsSeparately = false
            #expect(model.hasPairsToImport)

            try await runImport(of: model)

            #expect(Set(fake.album) == ["refused.JPG", "Whole.JPG+Whole.CR3"])
            #expect(keeps(model) == ["refused"])
            #expect(model.importResult?.rejectedCount == 1)
        }
    }

    /// The import sheet asks about separate photos only when it matters.
    @Test func onlyKeepsImportedWithBothFilesArePairs() async throws {
        try await withModel(keeping: ["A.JPG", "B.CR3", "C.JPG", "C.CR3"], fake: FakeLibrary()) { model in
            #expect(model.hasPairsToImport)
            model.defaultImportMode = .jpegOnly
            #expect(!model.hasPairsToImport)
        }
    }

    @Test func importedKeepsAreRemovedWhenTheAlbumCannotBeAddedTo() async throws {
        let fake = FakeLibrary()
        fake.albumAddError = PhotoImporterError.albumNotWritable("Keeps")
        try await withModel(keeping: ["A.JPG", "bad.JPG"], fake: fake) { model in
            try await runImport(of: model)

            #expect(fake.library == ["A.JPG"])
            #expect(fake.album.isEmpty)
            #expect(keeps(model) == ["bad"])
            #expect(model.importResult?.albumError != nil)
            #expect(model.importError == nil)
            #expect(model.lastImportSummary == "Added 1 of 2 files to Photos, but not to Keeps.")
            #expect(model.statusNotice == nil)
        }
    }

    @Test(arguments: [true, false])
    func aFailedImportRemovesNoKeep(isAccessDenied: Bool) async throws {
        let fake = FakeLibrary()
        let failure: PhotoImporterError = isAccessDenied ? .libraryNotAvailable : .albumNotWritable("Keeps")
        if isAccessDenied {
            fake.accessError = failure
        } else {
            fake.albumCheckError = failure
        }
        try await withModel(keeping: ["A.JPG", "B.JPG"], fake: fake) { model in
            try await runImport(of: model)

            #expect(model.importError == failure.errorDescription)
            #expect(model.importResult == nil)
            #expect(model.lastImportSummary == nil)
            #expect(model.statusNotice == nil)
            #expect(keeps(model) == ["A", "B"])
            #expect(fake.transactions.isEmpty)
            #expect(fake.album.isEmpty)
        }
    }

    @Test func cancellingMidwayRemovesOnlyImportedKeeps() async throws {
        let fake = FakeLibrary()
        let total = PhotoImporter.batchSize * 2 + 5
        let names = (0..<total).map { String(format: "IMG_%02d", $0) }
        try await withModel(keeping: names.map { "\($0).JPG" }, fake: fake) { model in
            // The import runs on the main actor, like the model.
            fake.onTransaction = { MainActor.assumeIsolated { model.cancelImport() } }

            try await runImport(of: model)

            let imported = PhotoImporter.batchSize
            #expect(fake.album == names.prefix(imported).map { "\($0).JPG" })
            #expect(keeps(model) == Array(names.dropFirst(imported)))
            #expect(model.importResult == nil)
            #expect(model.importError == nil)
            #expect(model.lastImportSummary
                    == "Import canceled after importing \(imported) of \(total) files to Keeps.")
            #expect(model.statusNotice?.kind == .cancellation)
            #expect(model.statusNotice?.message
                    == "Import canceled. Added \(imported) of \(total) files to “Keeps”.")
        }
    }

    @Test func cancellingBeforeAnythingIsAddedKeepsEverything() async throws {
        let fake = FakeLibrary()
        try await withModel(keeping: ["A.JPG", "B.JPG"], fake: fake) { model in
            model.importSelected()
            // The import has not started yet, as this has not suspended.
            model.cancelImport()
            try await finishImport(of: model)

            #expect(fake.transactions.isEmpty)
            #expect(keeps(model) == ["A", "B"])
            #expect(model.importResult == nil)
            #expect(model.importError == nil)
            #expect(model.lastImportSummary == "Import canceled.")
            #expect(model.statusNotice?.kind == .cancellation)
            #expect(model.statusNotice?.message == "Import canceled.")
        }
    }

    @Test func cancellingWhileAccessIsRequestedStopsBeforeTheAlbumIsChecked() async throws {
        let fake = FakeLibrary()
        // Would be reported instead if the album were still checked.
        fake.albumCheckError = PhotoImporterError.albumNotWritable("Keeps")
        try await withModel(keeping: ["A.JPG", "B.JPG"], fake: fake) { model in
            fake.onAccessRequest = { MainActor.assumeIsolated { model.cancelImport() } }

            try await runImport(of: model)

            #expect(model.lastImportSummary == "Import canceled.")
            #expect(model.importError == nil)
            #expect(keeps(model) == ["A", "B"])
            #expect(fake.transactions.isEmpty)
            #expect(fake.album.isEmpty)
        }
    }

    @Test func theChosenAlbumIsImportedInto() async throws {
        let fake = FakeLibrary()
        fake.albums = ["Family", "Trip"]
        try await withModel(keeping: ["A.JPG"], fake: fake) { model in
            model.chooseImportAlbum()
            // Asking twice opens one sheet.
            model.chooseImportAlbum()
            try #require(await TestSupport.waitUntil { model.importChoice != nil })
            model.chooseImportAlbum()
            #expect(model.importChoice?.albums == ["Family", "Trip"])
            #expect(fake.requests == ["access", "albums"])
            #expect(!model.isImporting)

            model.confirmImport(toAlbum: "Trip")
            #expect(model.importChoice == nil)
            #expect(model.isImporting)
            try await finishImport(of: model)

            #expect(fake.albumTitle == "Trip")
            #expect(model.albumTitle == "Trip")
            #expect(keeps(model).isEmpty)
        }
    }

    @Test func refusedAccessShowsTheErrorInsteadOfTheSheet() async throws {
        let fake = FakeLibrary()
        fake.accessError = PhotoImporterError.libraryNotAvailable
        try await withModel(keeping: ["A.JPG"], fake: fake) { model in
            model.chooseImportAlbum()
            try #require(await TestSupport.waitUntil { model.importError != nil })

            #expect(model.importError == PhotoImporterError.libraryNotAvailable.errorDescription)
            #expect(model.importChoice == nil)
            #expect(fake.requests == ["access"])
        }
    }

    @Test func noSheetOpensWithoutKeepsOrDuringATransfer() async throws {
        let fake = FakeLibrary()
        try await withModel(keeping: ["A.JPG"], fake: fake) { model in
            model.isExporting = true
            model.chooseImportAlbum()
            model.isExporting = false
            model.clearPicks()
            model.chooseImportAlbum()
            // Time for a request that should not have been started.
            try await Task.sleep(for: .milliseconds(50))

            #expect(model.importChoice == nil)
            #expect(fake.requests.isEmpty)
        }
    }

    @Test func noSheetOpensOverAReportThatCameUpMeanwhile() async throws {
        let fake = FakeLibrary()
        try await withModel(keeping: ["A.JPG"], fake: fake) { model in
            fake.onAccessRequest = {
                MainActor.assumeIsolated {
                    model.exportResult = PhotoExportResult(
                        destination: URL(fileURLWithPath: "/tmp"),
                        exportedFiles: [], failedFiles: [PhotoExportFailure(fileName: "A.JPG", reason: "Full")]
                    )
                }
            }
            model.chooseImportAlbum()
            try #require(await TestSupport.waitUntil { !model.isChoosingImportAlbum })

            #expect(model.importChoice == nil)
        }
    }

    @Test func nothingIsExportedWhileTheAlbumIsChosen() async throws {
        let fake = FakeLibrary()
        let destination = try TestSupport.makeTemporaryDirectory("ExportWhileChoosing")
        defer { TestSupport.remove(destination) }
        try await withModel(keeping: ["A.JPG"], fake: fake) { model in
            model.chooseImportAlbum()
            // While Photos is asked, and then while the sheet is up.
            model.exportSelected(to: destination)
            #expect(!model.isExporting)
            try #require(await TestSupport.waitUntil { model.importChoice != nil })
            model.exportSelected(to: destination)
            #expect(!model.isExporting)

            model.importChoice = nil
            model.exportSelected(to: destination)
            #expect(model.isExporting)
            try #require(await TestSupport.waitUntil { !model.isExporting })
        }
    }

    @Test func dismissingTheSheetForgetsTheReportButKeepsATransfer() async throws {
        let fake = FakeLibrary()
        let destination = try TestSupport.makeTemporaryDirectory("ExportOverReport")
        defer { TestSupport.remove(destination) }
        try await withModel(keeping: ["bad.JPG"], fake: fake) { model in
            #expect(!model.isShowingTransferSheet)
            try await runImport(of: model)
            #expect(model.importResult != nil)
            #expect(model.isShowingTransferSheet)

            // The menu can start an export while the report is up.
            model.exportSelected(to: destination)
            #expect(model.importResult == nil)
            model.dismissTransferSheet()
            #expect(model.isExporting)
            #expect(model.isShowingTransferSheet)
            try #require(await TestSupport.waitUntil { !model.isExporting })
            #expect(!model.isShowingTransferSheet)
        }
    }

    @Test func theSheetPreselectsTheSuggestedAlbumOrANewOne() {
        #expect(ImportSheet.preselection(among: ["Keeps", "Trip"], suggested: "Trip") == .existing("Trip"))
        #expect(ImportSheet.preselection(among: ["Trip"], suggested: "Keeps") == .new)
        #expect(ImportSheet.preselection(among: [], suggested: "Keeps") == .new)
    }

    @Test func aKeepAddedDuringTheImportStays() async throws {
        let fake = FakeLibrary()
        try await withModel(keeping: ["A.JPG", "B.JPG"], fake: fake) { model in
            let added = try #require(model.sortedShots.last)
            model.togglePick(added)
            fake.onTransaction = { MainActor.assumeIsolated { model.togglePick(added) } }

            try await runImport(of: model)

            #expect(fake.album == ["A.JPG"])
            #expect(keeps(model) == ["B"])
        }
    }
}

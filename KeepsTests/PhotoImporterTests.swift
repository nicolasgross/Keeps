import Foundation
import Testing
@testable import Keeps

@Suite("Photo importer models")
struct PhotoImporterTests {
    @Test func importResultCounts() {
        let clean = PhotoImportResult(
            albumTitle: "Keeps",
            importedFiles: ["a.jpg"],
            rejectedFiles: []
        )
        #expect(clean.importedCount == 1)
        #expect(clean.rejectedCount == 0)
        #expect(!clean.hasIssues)
        #expect(!clean.cancelled)

        let partial = PhotoImportResult(
            albumTitle: "Keeps",
            importedFiles: ["a.jpg"],
            rejectedFiles: ["b.jpg"],
            cancelled: true
        )
        #expect(partial.importedCount == 1)
        #expect(partial.rejectedCount == 1)
        #expect(partial.hasIssues)
        #expect(partial.cancelled)
    }

    @Test func defaultAlbumTitle() {
        #expect(PhotoImporter.defaultAlbumTitle == "Keeps")
    }

    @Test func libraryUnavailableErrorDescription() {
        let description = PhotoImporterError.libraryNotAvailable.errorDescription ?? ""
        #expect(description.contains("Photos access was not granted"))
        #expect(description.contains("System Settings > Privacy & Security > Photos"))
    }

    @Test func exportResultCounts() {
        let success = PhotoExportResult(destination: URL(fileURLWithPath: "/tmp/Out"), exportedFiles: ["a.jpg"], failedFiles: [])
        #expect(success.exportedCount == 1)
        #expect(success.failedCount == 0)
        #expect(!success.cancelled)

        let partial = PhotoExportResult(
            destination: URL(fileURLWithPath: "/tmp/Out"),
            exportedFiles: ["a.jpg"],
            failedFiles: [PhotoExportFailure(fileName: "b.jpg", reason: "x")],
            cancelled: true
        )
        #expect(partial.exportedCount == 1)
        #expect(partial.failedCount == 1)
        #expect(partial.cancelled)
    }
}

/// In-memory stand-in for Photos. Transactions containing a "bad" file fail
/// as a whole, like the real library. An item with an "unsupported" file, or a
/// pair with a "refused" one, gets no identifier.
nonisolated private final class FakeLibrary: PhotoImportLibrary, @unchecked Sendable {
    var transactions: [[String]] = []
    var library: [String] = []
    var album: [String] = []
    var albumCheckError: Error?
    var albumAddError: Error?
    var onTransaction: (() -> Void)?

    func checkAlbum(titled title: String) throws {
        if let albumCheckError { throw albumCheckError }
    }

    func addAssets(at items: [PhotoImportItem]) async throws -> [String?] {
        let photos = items.map { $0.files.map(\.url.lastPathComponent) }
        // One entry per photo; a pair reads "a.jpg+a.cr3".
        transactions.append(photos.map { $0.joined(separator: "+") })
        onTransaction?()
        if photos.joined().contains(where: { $0.hasPrefix("bad") }) { throw CocoaError(.fileReadCorruptFile) }
        let ids: [String?] = photos.map { names in
            let isRefused = names.contains { $0.hasPrefix("unsupported") }
                || names.count > 1 && names.contains { $0.hasPrefix("refused") }
            return isRefused ? nil : names.joined(separator: "+")
        }
        library += ids.compactMap { $0 }
        return ids
    }

    func addAssets(_ identifiers: [String], toAlbumTitled title: String) async throws {
        if let albumAddError { throw albumAddError }
        album += identifiers
    }
}

@Suite("Photo import workflow")
struct PhotoImportWorkflowTests {
    private func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/card/\(name)")
    }

    private func item(_ names: String...) -> PhotoImportItem {
        PhotoImportItem(files: names.map {
            PhotoFile(url: url($0), kind: PhotoFile.kind(forExtension: url($0).pathExtension)!, fileSize: nil)
        })
    }

    private func files(_ names: [String]) -> [PhotoImportItem] {
        names.map { item($0) }
    }

    @Test func oneBadFileDoesNotStopTheOthers() async throws {
        let fake = FakeLibrary()
        let good = (0..<24).map { "\($0).jpg" }
        var names = good
        names.insert("bad.jpg", at: 12)
        names.insert("unsupported.jpg", at: 3)

        let result = try await PhotoImporter.importFiles(files(names), albumTitle: " Trip ", into: fake)

        #expect(result.albumTitle == "Trip")
        #expect(result.importedFiles == good)
        #expect(fake.library == good, "no file may be imported twice")
        #expect(fake.album == good)
        #expect(result.importedURLs == Set(good.map(url)))
        #expect(result.rejectedCount == 2)
        #expect(result.rejectedFiles.contains { $0.hasPrefix("bad.jpg — ") })
        #expect(!result.cancelled)
    }

    @Test func unusableAlbumStopsBeforeImporting() async {
        let fake = FakeLibrary()
        fake.albumCheckError = PhotoImporterError.albumNotWritable("Trip")
        await #expect(throws: PhotoImporterError.self) {
            _ = try await PhotoImporter.importFiles(files(["a.jpg"]), albumTitle: "Trip", into: fake)
        }
        #expect(fake.transactions.isEmpty)
    }

    @Test func albumFailureIsReportedWithImportedFiles() async throws {
        let fake = FakeLibrary()
        fake.albumAddError = PhotoImporterError.importedAssetsNotFound
        let result = try await PhotoImporter.importFiles(files(["a.jpg"]), albumTitle: "Trip", into: fake)
        #expect(result.importedCount == 1)
        #expect(result.hasIssues)
        let report = TransferReportFormatter.importReport(error: nil, result: result)
        #expect(report.title == "Import Completed with Issues")
        #expect(report.summary.contains("but not to “Trip”"))
    }

    @Test func cancellingKeepsFinishedBatchesInTheAlbum() async throws {
        let fake = FakeLibrary()
        fake.onTransaction = { withUnsafeCurrentTask { $0?.cancel() } }
        let input = files((0..<30).map { "\($0).jpg" })
        let result = try await Task {
            try await PhotoImporter.importFiles(input, albumTitle: "Trip", into: fake)
        }.value
        #expect(result.cancelled)
        #expect(result.importedCount == PhotoImporter.batchSize)
        #expect(result.requestedCount == 30)
        #expect(fake.album == result.importedFiles)
    }

    @Test func aPairBecomesOnePhoto() async throws {
        let fake = FakeLibrary()
        let result = try await PhotoImporter.importFiles(
            [item("a.jpg", "a.cr3")], albumTitle: "Trip", into: fake
        )
        #expect(fake.transactions == [["a.jpg+a.cr3"]])
        #expect(fake.album == ["a.jpg+a.cr3"])
        #expect(result.importedFiles == ["a.jpg", "a.cr3"])
        #expect(result.importedURLs == [url("a.jpg"), url("a.cr3")])
        #expect(result.requestedCount == 2)
        #expect(!result.hasIssues)
    }

    @Test func aBadRawStillImportsItsJPEGOnce() async throws {
        let fake = FakeLibrary()
        let result = try await PhotoImporter.importFiles(
            [item("a.jpg"), item("b.jpg", "bad.cr3"), item("c.jpg", "c.cr3")],
            albumTitle: "Trip", into: fake
        )
        #expect(fake.library == ["a.jpg", "b.jpg", "c.jpg+c.cr3"])
        #expect(fake.album == fake.library)
        #expect(result.importedFiles == ["a.jpg", "b.jpg", "c.jpg", "c.cr3"])
        #expect(result.rejectedCount == 1)
        #expect(result.rejectedFiles.first?.hasPrefix("bad.cr3 — ") == true)
        #expect(!result.importedURLs.contains(url("bad.cr3")))
        #expect(result.skippedCount == 0)
    }

    @Test(arguments: [
        (["a.jpg", "refused.cr3"], ["a.jpg"], ["refused.cr3"]),
        (["a.jpg", "unsupported.cr3"], ["a.jpg"], ["unsupported.cr3"]),
        (["unsupported.jpg", "a.cr3"], ["a.cr3"], ["unsupported.jpg"]),
        (["unsupported.jpg", "unsupported.cr3"], [], ["unsupported.jpg", "unsupported.cr3"]),
    ])
    func aPairWithoutIdentifierFallsBackToSingleFiles(
        names: [String], imported: [String], rejected: [String]
    ) async throws {
        let fake = FakeLibrary()
        let pair = PhotoImportItem(files: names.flatMap { item($0).files })
        let result = try await PhotoImporter.importFiles([pair], albumTitle: "Trip", into: fake)
        #expect(result.importedFiles == imported)
        #expect(result.rejectedFiles == rejected)
        #expect(fake.library == imported)
        #expect(fake.album == imported)
    }

    @Test func aBadJPEGStillImportsItsRaw() async throws {
        let fake = FakeLibrary()
        let result = try await PhotoImporter.importFiles(
            [item("bad.jpg", "a.cr3"), item("bad2.jpg", "bad2.cr3")], albumTitle: "Trip", into: fake
        )
        #expect(fake.library == ["a.cr3"])
        #expect(result.importedFiles == ["a.cr3"])
        #expect(result.rejectedFiles.map { $0.components(separatedBy: " — ")[0] } == [
            "bad.jpg", "bad2.jpg", "bad2.cr3",
        ])
        #expect(result.rejectedFiles.allSatisfy { $0.contains(" — ") })
        #expect(result.requestedCount == 4)
    }

    /// Cancels during each transaction in turn: the first batch, the single
    /// retries after it fails, and the fallback for the refused pair.
    @Test(arguments: 1...6)
    func cancellingCountsEveryFileOfAPairOnce(cancelledTransaction: Int) async throws {
        let fake = FakeLibrary()
        var count = 0
        fake.onTransaction = {
            count += 1
            if count == cancelledTransaction { withUnsafeCurrentTask { $0?.cancel() } }
        }
        let pairs = [item("a.jpg", "bad.cr3")] + (0..<14).map { item("\($0).jpg", "\($0).cr3") }
        let result = try await Task {
            try await PhotoImporter.importFiles(pairs, albumTitle: "Trip", into: fake)
        }.value
        #expect(result.cancelled)
        #expect(result.importedCount + result.rejectedCount + result.skippedCount == 30)
        #expect(Set(fake.library).count == fake.library.count)
        #expect(fake.library.flatMap { $0.components(separatedBy: "+") } == result.importedFiles)
        #expect(fake.album == fake.library)
    }

    @Test func cancellingLeavesARefusedPairOfAFinishedBatchUnattempted() async throws {
        let fake = FakeLibrary()
        fake.onTransaction = { withUnsafeCurrentTask { $0?.cancel() } }
        let input = [item("a.jpg", "refused.cr3"), item("b.jpg")]
        let result = try await Task {
            try await PhotoImporter.importFiles(input, albumTitle: "Trip", into: fake)
        }.value
        #expect(result.cancelled)
        #expect(result.importedFiles == ["b.jpg"])
        #expect(result.rejectedFiles.isEmpty)
        #expect(result.skippedCount == 2)
        #expect(fake.transactions.count == 1)
    }

    @Test func cancellingWhileRetryingAPairLeavesItsOtherFileUnattempted() async throws {
        let fake = FakeLibrary()
        fake.onTransaction = {
            if fake.transactions.last == ["bad.jpg"] { withUnsafeCurrentTask { $0?.cancel() } }
        }
        let pair = item("bad.jpg", "a.cr3")
        let result = try await Task {
            try await PhotoImporter.importFiles([pair], albumTitle: "Trip", into: fake)
        }.value
        #expect(result.cancelled)
        #expect(result.importedFiles.isEmpty)
        #expect(result.rejectedCount == 1)
        #expect(result.skippedCount == 1)
        #expect(fake.library.isEmpty)
    }

    @Test func videosGetTransactionsOfTheirOwnInImportOrder() async throws {
        let fake = FakeLibrary()
        let names = ["a.jpg", "b.jpg", "c.mov", "d.mp4", "e.jpg"] + (0..<11).map { "\($0).jpg" }
        let result = try await PhotoImporter.importFiles(files(names), albumTitle: "Trip", into: fake)
        #expect(fake.transactions == [
            ["a.jpg", "b.jpg"], ["c.mov"], ["d.mp4"],
            ["e.jpg"] + (0..<9).map { "\($0).jpg" }, ["9.jpg", "10.jpg"],
        ])
        #expect(result.importedFiles == names)
        #expect(fake.album == names)
    }

    @Test func aBadVideoIsTriedOnceAndLeavesPhotosAlone() async throws {
        let fake = FakeLibrary()
        let result = try await PhotoImporter.importFiles(
            files(["a.jpg", "bad.mov", "b.jpg"]), albumTitle: "Trip", into: fake
        )
        #expect(fake.transactions == [["a.jpg"], ["bad.mov"], ["b.jpg"]])
        #expect(result.importedFiles == ["a.jpg", "b.jpg"])
        #expect(result.rejectedCount == 1)
        #expect(result.rejectedFiles.first?.hasPrefix("bad.mov — ") == true)
        #expect(result.requestedCount == 3)
    }

    @Test func cancellingBetweenVideosSkipsTheRest() async throws {
        let fake = FakeLibrary()
        fake.onTransaction = { withUnsafeCurrentTask { $0?.cancel() } }
        let input = files(["a.mov", "b.mov", "c.jpg"])
        let result = try await Task {
            try await PhotoImporter.importFiles(input, albumTitle: "Trip", into: fake)
        }.value
        #expect(result.cancelled)
        #expect(result.importedFiles == ["a.mov"])
        #expect(result.skippedCount == 2)
        #expect(fake.album == ["a.mov"])
    }

    @Test func choosesOwnAlbumThenSharedAlbum() throws {
        typealias Album = PhotoImporter.AlbumCandidate
        let own = Album(isShared: false, canAddPhotos: true)
        let shared = Album(isShared: true, canAddPhotos: true)
        let locked = Album(isShared: false, canAddPhotos: false)
        #expect(try PhotoImporter.albumIndex(among: [], title: "T") == nil)
        #expect(try PhotoImporter.albumIndex(among: [shared, own], title: "T") == 1)
        #expect(try PhotoImporter.albumIndex(among: [locked, shared], title: "T") == 1)
        #expect(throws: PhotoImporterError.self) {
            _ = try PhotoImporter.albumIndex(among: [locked], title: "T")
        }
    }
}

@Suite("Thumbnail cache key")
struct ThumbnailCacheKeyTests {
    @Test func changesWhenAFileIsReplacedByOneOfTheSameSize() throws {
        let root = try TestSupport.makeTemporaryDirectory("CacheKey")
        defer { TestSupport.remove(root) }
        let url = try TestSupport.writeFile(at: root.appendingPathComponent("A.ARW"), contents: "same")

        func key(modified: TimeInterval) throws -> String {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: url.path
            )
            let file = try #require(try CardScanner.scanPhotos(on: root).files.first)
            return ThumbnailService.cacheKey(for: file, cacheName: "thumb")
        }
        let first = try key(modified: 1_000_000)
        #expect(try key(modified: 1_000_000) == first)
        #expect(try key(modified: 2_000_000) != first)
    }

    private func key(path: String) -> String {
        let file = PhotoFile(
            url: URL(fileURLWithPath: path), kind: .jpeg, fileSize: 4,
            modificationDate: Date(timeIntervalSince1970: 1_000_000)
        )
        return ThumbnailService.cacheKey(for: file, cacheName: "thumb")
    }

    @Test func fitsAFileNameForDeeplyNestedPhotos() {
        let folders = String(repeating: "/" + String(repeating: "f", count: 100), count: 4)
        #expect("\(key(path: folders + "/A.JPG")).jpg".utf8.count <= 255)
    }

    @Test func distinguishesPathsAndStaysStable() {
        #expect(key(path: "/a_b/x.jpg") != key(path: "/a/b/x.jpg"))
        #expect(key(path: "/a/b/x.jpg") == key(path: "/a/b/x.jpg"))
    }
}

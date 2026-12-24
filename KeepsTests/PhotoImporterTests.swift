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
/// as a whole, like the real library.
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

    func addAssets(at urls: [URL]) async throws -> [String?] {
        let names = urls.map(\.lastPathComponent)
        transactions.append(names)
        onTransaction?()
        if names.contains(where: { $0.hasPrefix("bad") }) { throw CocoaError(.fileReadCorruptFile) }
        let ids = names.map { $0.hasPrefix("unsupported") ? nil : $0 }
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
    private func files(_ names: [String]) -> [PhotoFile] {
        names.map { PhotoFile(url: URL(fileURLWithPath: "/card/\($0)"), kind: .jpeg, fileSize: nil) }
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
        #expect(result.importedURLs == Set(good.map { URL(fileURLWithPath: "/card/\($0)") }))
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

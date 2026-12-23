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

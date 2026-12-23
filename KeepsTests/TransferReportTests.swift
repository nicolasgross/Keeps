import Foundation
import Testing
@testable import Keeps

@Suite("Transfer reports")
struct TransferReportTests {
    @Test func importErrorTakesPrecedence() {
        let result = PhotoImportResult(
            albumTitle: "Keeps",
            importedFiles: ["a.jpg"],
            rejectedFiles: []
        )
        let report = TransferReportFormatter.importReport(error: "Disk full", result: result)
        #expect(report.title == "Import Failed")
        #expect(report.message == "Disk full")
    }

    @Test func importReportWithoutOutcomeIsEmpty() {
        let report = TransferReportFormatter.importReport(error: nil, result: nil)
        #expect(report.title.isEmpty)
        #expect(report.message.isEmpty)
    }

    @Test func importReportWithPartialSuccess() {
        let result = PhotoImportResult(
            albumTitle: "Trip",
            importedFiles: ["a.jpg"],
            rejectedFiles: ["b.cr3"]
        )
        let report = TransferReportFormatter.importReport(error: nil, result: result)
        #expect(report.title == "Import Completed with Issues")
        #expect(report.message == """
        Imported 1 of 2 files to “Trip”.

        Imported:
        • a.jpg

        Rejected:
        • b.cr3
        """)
    }

    @Test func importReportWithAllRejected() {
        let result = PhotoImportResult(
            albumTitle: "Keeps",
            importedFiles: [],
            rejectedFiles: ["a.jpg", "b.jpg"]
        )
        let report = TransferReportFormatter.importReport(error: nil, result: result)
        #expect(report.title == "No Photos Imported")
        #expect(report.message == """
        None of the 2 files could be imported to “Keeps”.

        Rejected:
        • a.jpg
        • b.jpg
        """)
    }

    @Test func exportReportWithPartialSuccess() {
        let destination = URL(fileURLWithPath: "/tmp/Export Folder")
        let result = PhotoExportResult(
            destination: destination,
            exportedFiles: ["a.jpg"],
            failedFiles: [PhotoExportFailure(fileName: "b.cr3", reason: "Permission denied")]
        )
        let report = TransferReportFormatter.exportReport(result)
        #expect(report.title == "Export Completed with Issues")
        #expect(report.message == """
        Exported 1 of 2 files to “Export Folder”.

        Failed:
        • b.cr3 — Permission denied
        """)
    }

    @Test func exportReportWithAllFailed() {
        let destination = URL(fileURLWithPath: "/tmp/Out")
        let result = PhotoExportResult(
            destination: destination,
            exportedFiles: [],
            failedFiles: [
                PhotoExportFailure(fileName: "a.jpg", reason: "Missing"),
                PhotoExportFailure(fileName: "b.jpg", reason: "Missing"),
            ]
        )
        let report = TransferReportFormatter.exportReport(result)
        #expect(report.title == "No Files Exported")
        #expect(report.message == """
        None of the 2 files could be exported to “Out”.

        Failed:
        • a.jpg — Missing
        • b.jpg — Missing
        """)
    }
}

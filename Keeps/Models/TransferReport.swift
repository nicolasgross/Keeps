import Foundation

/// Title, summary and per-file problems for feedback about a partial or failed transfer.
struct TransferReport {
    let title: String
    let summary: String
    /// Rejected files for imports, or "NAME — REASON" lines for exports.
    let problems: [String]
}

/// Formats import and export outcomes the same way for alerts and sheets.
enum TransferReportFormatter {
    static func importReport(error: String?, result: PhotoImportResult?) -> TransferReport {
        if let error {
            return TransferReport(title: "Import Failed", summary: error, problems: [])
        }
        guard let result else {
            return TransferReport(title: "", summary: "", problems: [])
        }

        let title = result.importedCount == 0
            ? "No Photos Imported"
            : "Import Completed with Issues"
        let total = result.requestedCount
        var lines: [String] = []
        if let albumError = result.albumError {
            lines.append("Added \(result.importedCount) of \(total) files to your Photos library, but not to “\(result.albumTitle)”: \(albumError)")
            lines.append("You can add them to the album in Photos. Importing them again would create duplicates.")
        } else if result.importedCount > 0 {
            lines.append("Imported \(result.importedCount) of \(total) files to “\(result.albumTitle)”.")
        } else {
            lines.append("None of the \(result.rejectedCount) files could be imported to “\(result.albumTitle)”.")
        }
        return TransferReport(
            title: title,
            summary: lines.joined(separator: "\n"),
            problems: result.rejectedFiles
        )
    }

    static func exportReport(_ result: PhotoExportResult) -> TransferReport {
        let title = result.exportedCount == 0
            ? "No Files Exported"
            : "Export Completed with Issues"
        let total = result.requestedCount
        let summary: String
        if result.exportedCount > 0 {
            summary = "Exported \(result.exportedCount) of \(total) files to “\(result.destination.lastPathComponent)”."
        } else {
            summary = "None of the \(total) files could be exported to “\(result.destination.lastPathComponent)”."
        }
        let failures = result.failedFiles.map { "\($0.fileName) — \($0.reason)" }
        return TransferReport(title: title, summary: summary, problems: failures)
    }
}

import Foundation

/// Title and body for modal feedback about a partial or failed transfer.
struct TransferReport {
    let title: String
    let message: String
}

/// Formats import and export outcomes the same way for alerts.
enum TransferReportFormatter {
    static func importReport(error: String?, result: PhotoImportResult?) -> TransferReport {
        if let error {
            return TransferReport(title: "Import Failed", message: error)
        }
        guard let result else {
            return TransferReport(title: "", message: "")
        }

        let title = result.importedCount == 0
            ? "No Photos Imported"
            : "Import Completed with Issues"
        let total = result.importedCount + result.rejectedCount
        var lines: [String] = []
        if result.importedCount > 0 {
            lines.append("Imported \(result.importedCount) of \(total) files to “\(result.albumTitle)”.")
        } else {
            lines.append("None of the \(result.rejectedCount) files could be imported to “\(result.albumTitle)”.")
        }
        lines.append(contentsOf: bulletSection(title: "Imported", items: result.importedFiles))
        lines.append(contentsOf: bulletSection(title: "Rejected", items: result.rejectedFiles))
        return TransferReport(title: title, message: lines.joined(separator: "\n"))
    }

    static func exportReport(_ result: PhotoExportResult) -> TransferReport {
        let title = result.exportedCount == 0
            ? "No Files Exported"
            : "Export Completed with Issues"
        let total = result.exportedCount + result.failedCount
        var lines: [String] = []
        if result.exportedCount > 0 {
            lines.append("Exported \(result.exportedCount) of \(total) files to “\(result.destination.lastPathComponent)”.")
        } else {
            lines.append("None of the \(total) files could be exported to “\(result.destination.lastPathComponent)”.")
        }
        let failures = result.failedFiles.map { "\($0.fileName) — \($0.reason)" }
        lines.append(contentsOf: bulletSection(title: "Failed", items: failures))
        return TransferReport(title: title, message: lines.joined(separator: "\n"))
    }

    private static func bulletSection(title: String, items: [String]) -> [String] {
        guard !items.isEmpty else { return [] }
        return ["", "\(title):"] + items.map { "• \($0)" }
    }
}

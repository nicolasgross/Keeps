import SwiftUI

/// The one sheet of an import or export: the album choice, the progress, then
/// the report. Its content follows the model, so no sheet ever has to be
/// dismissed while another is presented. It blocks closing the window.
struct TransferSheet: View {
    let model: GalleryModel

    var body: some View {
        content
            // One width, so the sheet doesn't jump between the steps.
            .frame(width: 460)
            .interactiveDismissDisabled(model.isTransferring)
            // ⌘Q reaches the app delegate, which asks during a transfer.
            .presentationPreventsAppTermination(false)
    }

    @ViewBuilder
    private var content: some View {
        if let choice = model.importChoice {
            ImportSheet(model: model, albums: choice.albums)
                .id(choice.id)
        } else if model.isImporting {
            ImportProgressView(model: model)
        } else if model.isExporting {
            TransferProgressView(
                title: "Exporting \(model.exportCompleted) of \(model.exportTotal)…",
                progress: .determinate(
                    completed: model.exportCompleted,
                    total: model.exportTotal
                ),
                cancelHelp: "Stop exporting before the next file",
                onCancel: { model.cancelExport() }
            )
        } else if let error = model.importError {
            report(TransferReportFormatter.importReport(error: error, result: nil), problemsTitle: "Not Imported")
        } else if let result = model.importResult {
            report(TransferReportFormatter.importReport(error: nil, result: result), problemsTitle: "Not Imported")
        } else if let result = model.exportResult {
            report(TransferReportFormatter.exportReport(result), problemsTitle: "Not Exported")
        }
    }

    private func report(_ report: TransferReport, problemsTitle: String) -> some View {
        TransferReportSheet(report: report, problemsTitle: problemsTitle)
    }
}

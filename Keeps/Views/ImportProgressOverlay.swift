import SwiftUI

/// Progress overlay shown while importing photos into the Photos library.
/// Queueing files is usually too fast for a meaningful determinate bar, so
/// the overlay uses one spinner throughout and only changes its label:
/// files are being queued (cancelable), then Photos commits the transaction
/// (indeterminate, cannot be cancelled).
struct ImportProgressOverlay: View {
    let model: GalleryModel

    private var fileWord: String {
        model.importTotal == 1 ? "file" : "files"
    }

    var body: some View {
        if model.importPhase == .savingToLibrary {
            TransferProgressOverlay(
                title: "Saving \(model.importTotal) \(fileWord) to Photos…",
                detail: "Photos is finishing the import. Large files can take a moment."
            )
        } else {
            TransferProgressOverlay(
                title: "Importing \(model.importCompleted) of \(model.importTotal)…",
                cancelHelp: "Stop importing before the next file",
                onCancel: { model.cancelImport() }
            )
        }
    }
}

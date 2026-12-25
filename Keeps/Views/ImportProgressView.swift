import SwiftUI

/// Progress step of the transfer sheet while importing into the Photos library.
/// Files are added in small batches (cancelable), then the imported files are
/// put into the album in one step (indeterminate, cannot be cancelled).
struct ImportProgressView: View {
    let model: GalleryModel

    var body: some View {
        if model.importPhase == .savingToLibrary {
            TransferProgressView(
                title: "Adding photos to “\(model.albumTitle)”…",
                detail: "Photos is finishing the import. This can take a moment."
            )
        } else {
            TransferProgressView(
                title: "Importing \(model.importCompleted) of \(model.importTotal)…",
                cancelHelp: "Stop importing after the current batch",
                onCancel: { model.cancelImport() }
            )
        }
    }
}

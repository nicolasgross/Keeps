import SwiftUI

/// Progress overlay shown while importing photos into the Photos library.
/// Files are added in small batches (cancelable), then the imported files are
/// put into the album in one step (indeterminate, cannot be cancelled).
struct ImportProgressOverlay: View {
    let model: GalleryModel

    var body: some View {
        if model.importPhase == .savingToLibrary {
            TransferProgressOverlay(
                title: "Adding photos to “\(model.effectiveAlbumTitle)”…",
                detail: "Photos is finishing the import. This can take a moment."
            )
        } else {
            TransferProgressOverlay(
                title: "Importing \(model.importCompleted) of \(model.importTotal)…",
                cancelHelp: "Stop importing after the current batch",
                onCancel: { model.cancelImport() }
            )
        }
    }
}

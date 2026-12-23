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
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)

            if model.importPhase == .savingToLibrary {
                Text("Saving \(model.importTotal) \(fileWord) to Photos…")
                    .font(.callout)
                Text("Photos is finishing the import. Large files can take a moment.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Importing \(model.importCompleted) of \(model.importTotal)…")
                    .font(.callout)
                Button("Cancel") {
                    model.cancelImport()
                }
                .help("Stop importing before the next file")
            }
        }
        .frame(maxWidth: 280)
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

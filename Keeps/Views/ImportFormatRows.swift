import SwiftUI

/// The formats of a kept shot with their file sizes. Checkboxes choose what to
/// import and only appear when the shot has both formats, so an empty box
/// always means “available, but left out”. A video has no choice to make.
struct ImportFormatRows: View {
    let model: GalleryModel
    let shot: Shot

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if shot.hasBoth {
                ImportFormatRow(model: model, shot: shot, kind: .raw)
                ImportFormatRow(model: model, shot: shot, kind: .jpeg)
            } else if let file = shot.thumbnailFile {
                FormatSizeLabel(file: file)
                // An empty second line keeps all cards the same height.
                FormatSizeLabel(file: file)
                    .hidden()
            }
        }
    }
}

/// One format of a shot that has both: a checkbox for importing it, and its size.
private struct ImportFormatRow: View {
    let model: GalleryModel
    let shot: Shot
    let kind: PhotoFile.Kind

    var body: some View {
        let mode = model.effectiveMode(for: shot)
        let isIncluded = mode.wants(kind)
        // At least one format is always imported.
        let isLocked = isIncluded && mode != .both
        let formatName = shot.file(kind: kind)?.formatName ?? kind.displayName
        HStack(spacing: 5) {
            Toggle(formatName, isOn: Binding(
                get: { isIncluded },
                set: { model.setImportsFile($0, kind: kind, for: shot) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .controlSize(.mini)
            .disabled(isLocked)

            // Not the checkbox's own label, because a locked checkbox would
            // dim it and make a format that is imported look unavailable.
            if let file = shot.file(kind: kind) {
                FormatSizeLabel(file: file)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !isLocked else { return }
                        model.setImportsFile(!isIncluded, kind: kind, for: shot)
                    }
            }
        }
        .help(isLocked
              ? "At least one format is imported. Turn on the other one to leave this one out."
              : "Import the \(formatName) file of \(shot.baseName)")
    }
}

/// Format name with the file size at the trailing edge.
private struct FormatSizeLabel: View {
    let file: PhotoFile

    var body: some View {
        HStack(spacing: 4) {
            Text(file.formatName)
            Spacer(minLength: 4)
            Text(file.formattedSize ?? "—")
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        // Same height with and without a checkbox beside it.
        .frame(height: 13)
    }
}

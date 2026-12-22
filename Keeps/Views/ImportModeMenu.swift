import SwiftUI

/// Per-shot import mode menu, limited to the formats present for the shot.
struct ImportModeMenu: View {
    let model: GalleryModel
    let shot: Shot
    /// Compact label for tight layouts such as the selected-photos grid.
    var compact = false
    /// Optional shortcut key shown in the tooltip, e.g. "I".
    var shortcutHint: String? = nil

    var body: some View {
        Menu {
            ForEach(shot.availableModes) { mode in
                Button {
                    model.setModeOverride(mode, for: shot)
                } label: {
                    if model.effectiveMode(for: shot) == mode {
                        Label(mode.displayName, systemImage: "checkmark")
                    } else {
                        Text(mode.displayName)
                    }
                }
            }
        } label: {
            let mode = model.effectiveMode(for: shot)
            Text("Import: \(mode.displayName)")
                .lineLimit(1)
                .truncationMode(.tail)
                // Explicit width keeps the control from resizing when
                // cycling import modes.
                .frame(width: compact ? 136 : 190, alignment: .leading)
                .font(compact ? .caption : .body)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choose the import format for \(shot.baseName)\(shortcutHint.map { " (\($0))" } ?? "")")
    }
}

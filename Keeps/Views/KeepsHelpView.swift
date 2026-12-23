import SwiftUI

/// Help sheet listing the viewer keyboard shortcuts and menu commands.
struct KeepsHelpView: View {
    @Environment(\.dismiss) private var dismiss

    private let thumbnailShortcuts: [(String, String)] = [
        ("Click", "Select a photo"),
        ("⌘-click / ⇧-click", "Toggle a photo / select a range"),
        ("Arrow keys or H J K L", "Move the selection through the thumbnails"),
        ("⇧ + arrows or H J K L", "Extend the selection"),
        ("⌘A", "Select all photos in the current source"),
        ("Space", "Pick or unpick the selected photos"),
        ("Double-click", "Open the photo in the full-screen viewer"),
    ]

    private let viewerShortcuts: [(String, String)] = [
        ("← / → or H / L", "Previous or next photo"),
        ("↑ / ↓", "Previous or next photo"),
        ("Space or P", "Pick or unpick the photo"),
        ("V", "Switch between JPEG and RAW preview"),
        ("I", "Cycle the import format (JPEG, RAW, RAW+JPEG)"),
        ("X", "Show or hide photo info"),
        ("+ / −", "Zoom in or out"),
        ("0", "Reset zoom"),
        ("Double-click", "Toggle zoom"),
        ("Esc", "Close the viewer"),
    ]

    private let appShortcuts: [(String, String)] = [
        ("⌘O", "Add a folder of photos"),
        ("⌘I", "Import selected photos into Photos"),
        ("⌘R", "Refresh the current card or folder"),
        ("⌘,", "Open Settings"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Keeps Help")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    shortcutSection("Thumbnail View", items: thumbnailShortcuts)
                    shortcutSection("Full-Screen Viewer", items: viewerShortcuts)
                    shortcutSection("Menus & App", items: appShortcuts)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Selections")
                            .font(.subheadline.weight(.semibold))
                        Text("Picks and per-photo import settings last until Keeps quits. If at least one photo is selected, Keeps asks for confirmation before quitting.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 580, height: 700)
    }

    private func shortcutSection(
        _ title: String,
        items: [(String, String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    GridRow {
                        Text(item.0)
                            .font(.callout.weight(.medium))
                            .monospaced()
                            .frame(width: 180, alignment: .leading)
                        Text(item.1)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

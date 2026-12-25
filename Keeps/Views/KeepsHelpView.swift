import SwiftUI

/// Help window listing the keyboard shortcuts and menu commands.
struct KeepsHelpView: View {
    private let thumbnailShortcuts: [(String, String)] = [
        ("Click", "Select a photo"),
        ("⌘-click / ⇧-click", "Toggle a photo / select a range"),
        ("Arrow keys or H J K L", "Move the selection through the thumbnails"),
        ("⇧ + arrows or H J K L", "Extend the selection"),
        ("⌘A", "Select all photos in the current source"),
        ("Space", "Keep or remove the selected photos"),
        ("Return or double-click", "Open the photo in the viewer"),
        ("Delete", "Remove the selected photos from Keeps (Keeps screen only)"),
        ("Pinch or ⌘+ / ⌘-", "Make thumbnails larger or smaller"),
        ("Drag a thumbnail out", "Copy the photo to Finder or another app"),
    ]

    private let viewerShortcuts: [(String, String)] = [
        ("← / → or H / L", "Previous or next photo"),
        ("↑ / ↓", "Previous or next photo"),
        ("Space or P", "Keep or remove the photo"),
        ("V", "Switch between JPEG or HEIF and RAW preview"),
        ("I", "Cycle the import format (JPEG or HEIF, RAW, both)"),
        ("Return", "Play or pause a video"),
        ("X or ⌘I", "Show or hide photo info"),
        ("⌘[ / ⌘]", "Previous or next photo"),
        ("⌘+ / ⌘- / ⌘0", "Zoom in, zoom out, or zoom to fit"),
        ("Double-click", "Zoom to 100% or back to fit"),
        ("Esc", "Close the viewer"),
    ]

    private let appShortcuts: [(String, String)] = [
        ("⌘O", "Add a folder of photos and videos"),
        ("⇧⌘I", "Import Keeps into Photos…"),
        ("⇧⌘E", "Export Keeps to a folder"),
        ("⇧⌘R", "Show the current photos in Finder"),
        ("⌘L", "Keep or remove the current photos"),
        ("⌘E", "Eject the current card"),
        ("⌘R", "Refresh the current card or folder"),
        ("⌘Z", "Undo Keeps or folder removal"),
        ("⌘?", "Open this help"),
        ("⌘,", "Open Settings"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                shortcutSection("Thumbnails", items: thumbnailShortcuts)
                shortcutSection("Viewer", items: viewerShortcuts)
                shortcutSection("Menus & App", items: appShortcuts)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Keeps")
                        .font(.subheadline.weight(.semibold))
                    Text("Keeps are removed once their photos are imported. Otherwise, they are saved on this Mac with their import format, also after quitting. Keeps from a card come back when the card is inserted again, and are forgotten if it isn’t inserted for 90 days.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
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

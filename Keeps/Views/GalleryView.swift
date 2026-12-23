import SwiftUI
import AppKit

/// Grid of all shots on the card (one cell per JPEG+RAW shot) with
/// name, capture date and pick badges.
struct GalleryView: View {
    let model: GalleryModel
    @State private var viewerIndex: Int?
    @State private var gridWidth: CGFloat = 0
    @FocusState private var isGalleryFocused: Bool

    /// Number of columns in the adaptive grid, used for up/down navigation.
    private var columnCount: Int {
        let spacing: CGFloat = 12
        let horizontalPadding: CGFloat = 16
        let available = max(gridWidth - horizontalPadding, thumbnailWidth)
        return max(1, Int((available + spacing) / (thumbnailWidth + spacing)))
    }

    /// Thumbnail cell width in points, set by the thumbnail-size setting.
    private var thumbnailWidth: CGFloat {
        CGFloat(model.thumbnailSize)
    }

    /// Cell height keeps the 3:2 photo aspect ratio of the original layout.
    private var thumbnailHeight: CGFloat {
        thumbnailWidth * (2.0 / 3.0)
    }

    var body: some View {
        Group {
            if model.sortedShots.isEmpty {
                ContentUnavailableView(
                    "No Pictures Found",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text(emptyDescription)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                gallery
            }
        }
        .overlay {
            if model.isImporting {
                ImportProgressOverlay(model: model)
            }
        }
    }

    private var emptyDescription: String {
        let location = model.selectedVolume?.lastPathComponent ?? "this location"
        return "No supported JPEG or RAW photos were found in “\(location)”."
    }

    private var gallery: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbnailWidth))], spacing: 12) {
                ForEach(Array(model.sortedShots.enumerated()), id: \.element.id) { index, shot in
                    let isSelected = model.gallerySelectedShotIDs.contains(shot.id)
                    ZStack(alignment: .topTrailing) {
                        GalleryCell(
                            shot: shot,
                            thumbnailFormat: model.thumbnailFormat,
                            isPicked: model.isPicked(shot),
                            isSelected: isSelected,
                            isOverridden: model.modeOverrides[shot.id] != nil,
                            date: model.shotDates[shot.id],
                            width: thumbnailWidth
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            handleClick(on: shot)
                        }
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                openViewer(at: index)
                            }
                        )
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(accessibilityLabel(for: shot))
                        .accessibilityHint("Double-click to open in the full-screen viewer. Arrow keys or H J K L move the selection, and Space picks or unpicks.")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityAction {
                            model.selectGalleryShot(shot)
                            openViewer(at: index)
                        }
                        .accessibilityAction(named: "Select") {
                            model.selectGalleryShot(shot)
                        }
                        .contextMenu {
                            Button("Open in Full-Screen Viewer") {
                                model.selectGalleryShot(shot)
                                openViewer(at: index)
                            }
                            Button(model.isPicked(shot) ? "Unpick" : "Pick") {
                                model.selectGalleryShot(shot)
                                model.togglePick(shot)
                            }
                            Divider()
                            Button("Show in Finder") {
                                PhotoFileActions.showInFinder(shot.files)
                            }
                            Button(shot.hasBoth ? "Copy File Paths" : "Copy File Path") {
                                PhotoFileActions.copyPaths(shot.files)
                            }
                        }

                        Button {
                            model.togglePick(shot)
                            isGalleryFocused = true
                        } label: {
                            Image(systemName: model.isPicked(shot) ? "heart.fill" : "heart")
                                .foregroundStyle(
                                    model.isPicked(shot) ? Color.red : Color.secondary
                                )
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help(model.isPicked(shot) ? "Remove pick" : "Pick")
                        .accessibilityLabel(model.isPicked(shot) ? "Remove pick" : "Pick")
                        .accessibilityAddTraits(model.isPicked(shot) ? .isSelected : [])
                        .padding(6)
                    }
                    .help(shot.files.map(\.url.path).joined(separator: "\n"))
                    .id(shot.id)
                }
            }
            .padding(8)
        }
        // Keep programmatic scroll-to-selection clear of the translucent
        // toolbar when navigating upward with the keyboard.
        .contentMargins(.top, 8, for: .scrollContent)
        .onChange(of: model.galleryCurrentShotID) { _, newID in
            guard let newID else { return }
            withAnimation(.easeOut(duration: 0.12)) {
                proxy.scrollTo(newID, anchor: nil)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            gridWidth = newWidth
        }
        .focusable()
        .focused($isGalleryFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in
            handleKeyPress(press)
        }
        .onAppear {
            Task { @MainActor in
                isGalleryFocused = true
            }
        }
        .overlay {
            if let index = viewerIndex, index < model.sortedShots.count {
                FullScreenViewer(
                    model: model,
                    shots: model.sortedShots,
                    index: Binding(
                        get: { viewerIndex ?? 0 },
                        set: { viewerIndex = $0 }
                    ),
                    onClose: {
                        viewerIndex = nil
                        Task { @MainActor in
                            isGalleryFocused = true
                        }
                    }
                )
            }
        }
        }
    }

    private func handleClick(on shot: Shot) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift) {
            model.extendGallerySelection(to: shot)
        } else if modifiers.contains(.command) {
            model.toggleGallerySelection(shot)
        } else {
            model.selectGalleryShot(shot)
        }
        isGalleryFocused = true
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        let modifiers = press.modifiers
        if modifiers.contains(.command)
            || modifiers.contains(.option)
            || modifiers.contains(.control) {
            if modifiers.contains(.command),
               press.characters.lowercased() == "a" {
                model.selectAllGalleryShots()
                return .handled
            }
            return .ignored
        }

        let extending = modifiers.contains(.shift)
        if press.key == .space {
            guard !extending else { return .ignored }
            model.togglePickForGallerySelection()
            return .handled
        }

        let delta: Int?
        if press.key == .leftArrow {
            delta = -1
        } else if press.key == .rightArrow {
            delta = 1
        } else if press.key == .upArrow {
            delta = -columnCount
        } else if press.key == .downArrow {
            delta = columnCount
        } else {
            switch press.characters.lowercased() {
            case "h": delta = -1
            case "l": delta = 1
            case "k": delta = -columnCount
            case "j": delta = columnCount
            default: delta = nil
            }
        }

        guard let delta else { return .ignored }
        return model.moveGallerySelection(by: delta, extending: extending)
            ? .handled
            : .ignored
    }

    private func openViewer(at index: Int) {
        guard model.sortedShots.indices.contains(index) else { return }
        viewerIndex = index
    }

    private func accessibilityLabel(for shot: Shot) -> String {
        var parts = [shot.baseName]
        if shot.hasBoth {
            parts.append("RAW and JPEG")
        } else if shot.raw != nil {
            parts.append("RAW")
        } else {
            parts.append("JPEG")
        }
        if model.isPicked(shot) {
            parts.append("Picked")
        }
        if let date = model.shotDates[shot.id] {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: ", ")
    }

}

/// One merged cell per shot: JPEG-preferred thumbnail, kind badge,
/// pick heart, name and capture date.
private struct GalleryCell: View {
    let shot: Shot
    let thumbnailFormat: ThumbnailFormat
    let isPicked: Bool
    let isSelected: Bool
    let isOverridden: Bool
    let date: Date?
    /// Cell width in points; height follows a 3:2 photo aspect ratio.
    let width: CGFloat

    private var height: CGFloat { width * (2.0 / 3.0) }

    private var kindLabel: String {
        if shot.hasBoth { return "RAW+JPEG" }
        return shot.raw != nil ? "RAW" : "JPEG"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                if let file = shot.thumbnailFile(preferring: thumbnailFormat) {
                    ThumbnailView(file: file)
                        .frame(width: width, height: height)
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .frame(width: width, height: height)
                }

                Text(kindLabel)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .bottomTrailing) {
                if isOverridden {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption2)
                        .padding(4)
                        .background(.black.opacity(0.6), in: Circle())
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isPicked ? Color.red : Color.clear, lineWidth: 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                    .padding(-4)
            }

            // Image name, capture date and file size.
            Text(shot.baseName)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
            if let date {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let sizeSummary = shot.fileSizeSummary {
                Text(sizeSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .help(shot.fileSizeDetails ?? sizeSummary)
            }
        }
        .frame(width: width)
    }
}

/// Loads a cached thumbnail asynchronously.
struct ThumbnailView: View {
    let file: PhotoFile
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .task(id: file) {
            image = await ThumbnailService.thumbnail(for: file)
        }
    }
}

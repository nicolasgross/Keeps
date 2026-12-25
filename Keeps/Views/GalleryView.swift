import SwiftUI
import AppKit

/// Grid of all shots in the current source (one cell per photo or video)
/// with name, capture date and pick badges.
struct GalleryView: View {
    let model: GalleryModel
    @State private var gridWidth: CGFloat = 0
    @FocusState private var isGalleryFocused: Bool
    /// Gives the grid the keyboard once it is back after being empty.
    @State private var focusesGridOnAppear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Number of columns in the adaptive grid, used for up/down navigation.
    private var columnCount: Int {
        GridInput.columnCount(gridWidth: gridWidth, thumbnailWidth: thumbnailWidth)
    }

    /// Thumbnail cell width in points, set by the thumbnail-size setting.
    private var thumbnailWidth: CGFloat {
        CGFloat(model.thumbnailSize)
    }

    var body: some View {
        let shots = model.sortedShots
        Group {
            if shots.isEmpty, !model.shots.isEmpty {
                filteredOutView
            } else if shots.isEmpty {
                ContentUnavailableView(
                    "No Photos or Videos Found",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text(emptyDescription)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                gallery(shots)
            }
        }
        .onChange(of: shots.isEmpty) { _, isEmpty in
            // Undo or another filter brings the grid back; keys go to it again,
            // unless they were elsewhere, such as in the sidebar.
            if isEmpty, isGalleryFocused {
                focusesGridOnAppear = true
            }
        }
        .onChange(of: model.openShotID != nil && !shots.contains { $0.id == model.openShotID }) { _, isGone in
            // The open photo disappeared from the source: close the viewer.
            if isGone {
                closeViewer()
            }
        }
    }

    /// Shown when the source has shots but the filters hide all of them.
    private var filteredOutView: some View {
        let kind = model.mediaFilter == .videos ? "Videos" : "Photos"
        let isMediaOnly = model.keepFilter == .all
        return ContentUnavailableView {
            Label(
                isMediaOnly ? "No \(kind)" : "No Matching Photos or Videos",
                systemImage: "line.3.horizontal.decrease.circle"
            )
        } description: {
            Text(isMediaOnly
                ? "There are no \(kind.lowercased()) in “\(locationName)”."
                : "No photos or videos in “\(locationName)” match the filter.")
        } actions: {
            Button("Show \(MediaFilter.all.displayName)") {
                model.mediaFilter = .all
                model.keepFilter = .all
                focusesGridOnAppear = true
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var locationName: String {
        model.selectedVolume?.lastPathComponent ?? "this location"
    }

    private var emptyDescription: String {
        let message = "No supported photos or videos were found in “\(locationName)”."
        return [message, model.scanWarning].compactMap { $0 }.joined(separator: "\n")
    }

    private func gallery(_ shots: [Shot]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: GridInput.columns(thumbnailWidth: thumbnailWidth), spacing: GridInput.spacing) {
                    ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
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
                                    openViewer(at: index, in: shots)
                                }
                            )
                            .onDrag {
                                GridInput.dragProvider(for: shot, model: model)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(accessibilityLabel(for: shot))
                            .accessibilityHint("Double-click to open in the viewer. Arrow keys or H J K L move the selection, and Space adds to or removes from Keeps.")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityAction {
                                model.selectGalleryShot(shot)
                                openViewer(at: index, in: shots)
                            }
                            .accessibilityAction(named: "Select") {
                                model.selectGalleryShot(shot)
                            }
                            .contextMenu {
                                Button("Open in Viewer") {
                                    model.selectGalleryShot(shot)
                                    openViewer(at: index, in: shots)
                                }
                                Button(model.isPicked(shot) ? "Remove from Keeps" : "Keep") {
                                    model.selectGalleryShot(shot)
                                    model.togglePick(shot)
                                }
                                Divider()
                                shotFileMenuItems(for: shot)
                            }

                            PickButton(
                                isPicked: model.isPicked(shot),
                                title: model.isPicked(shot) ? "Remove from Keeps" : "Keep"
                            ) {
                                model.togglePick(shot)
                                isGalleryFocused = true
                            }
                        }
                        .help(shot.files.map(\.url.path).joined(separator: "\n"))
                        .id(shot.id)
                    }
                }
                .padding(GridInput.padding)
            }
            // Keep programmatic scroll-to-selection clear of the translucent
            // toolbar when navigating upward with the keyboard.
            .contentMargins(.top, 8, for: .scrollContent)
            .modifier(ThumbnailPinch(model: model))
            .onChange(of: model.galleryCurrentShotID) { _, newID in
                guard let newID else { return }
                if reduceMotion {
                    proxy.scrollTo(newID, anchor: nil)
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newID, anchor: nil)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                gridWidth = newWidth
            }
            .focusable(model.openShotID == nil)
            // Focus stays in the sidebar until a photo is clicked, so the
            // grid must not take it when it appears.
            .focused($isGalleryFocused)
            .onAppear {
                guard focusesGridOnAppear else { return }
                focusesGridOnAppear = false
                isGalleryFocused = true
            }
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat]) { press in
                handleKeyPress(press, in: shots)
            }
            .onCommand(#selector(NSResponder.selectAll(_:))) {
                model.selectAllGalleryShots()
            }
            .overlay {
                if let openShot = shots.first(where: { $0.id == model.openShotID }) {
                    FullScreenViewer(
                        model: model,
                        browsedShots: { model.sortedShots },
                        openShot: openShot,
                        onClose: closeViewer
                    )
                }
            }
        }
    }

    private func handleClick(on shot: Shot) {
        GridInput.handleClick(on: shot, model: model)
        isGalleryFocused = true
    }

    private func handleKeyPress(_ press: KeyPress, in shots: [Shot]) -> KeyPress.Result {
        GridInput.handleKeyPress(
            press,
            model: model,
            columnCount: columnCount,
            onOpen: { openCurrentShot(in: shots) },
            onSpace: { model.togglePickForGallerySelection() }
        )
    }

    /// Opens the current shot (Return) in the viewer.
    private func openCurrentShot(in shots: [Shot]) {
        guard let id = model.galleryCurrentShotID,
              let index = shots.firstIndex(where: { $0.id == id }) else { return }
        openViewer(at: index, in: shots)
    }

    private func openViewer(at index: Int, in shots: [Shot]) {
        guard shots.indices.contains(index) else { return }
        model.openViewer(for: shots[index].id)
    }

    private func closeViewer() {
        model.closeViewer(browsedShots: model.sortedShots)
        isGalleryFocused = true
        // Nothing to focus now: the grid gets the keyboard once it is back.
        if model.sortedShots.isEmpty {
            focusesGridOnAppear = true
        }
    }

    private func accessibilityLabel(for shot: Shot) -> String {
        var parts = [shot.baseName]
        parts.append(shot.hasBoth
            ? "RAW and \(shot.jpeg?.formatName ?? "")"
            : shot.thumbnailFile?.formatName ?? "")
        if model.isPicked(shot) {
            parts.append("Kept")
        }
        if let date = model.shotDates[shot.id] {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: ", ")
    }
}

/// Choice of the shots the gallery shows, for the toolbar and the View menu.
struct GalleryFilterPickers: View {
    let model: GalleryModel

    var body: some View {
        Picker("Show", selection: Bindable(model).mediaFilter) {
            ForEach(MediaFilter.allCases) { filter in
                Text(filter.displayName).tag(filter)
            }
        }
        Picker("Keeps", selection: Bindable(model).keepFilter) {
            ForEach(KeepFilter.allCases) { filter in
                Text(filter.displayName).tag(filter)
            }
        }
    }
}

/// One merged cell per shot: thumbnail, format badge, name, date and sizes.
private struct GalleryCell: View {
    let shot: Shot
    let thumbnailFormat: ThumbnailFormat
    let isPicked: Bool
    let isSelected: Bool
    let isOverridden: Bool
    let date: Date?
    /// Cell width in points; height follows a 3:2 photo aspect ratio.
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ShotThumbnailView(
                shot: shot,
                thumbnailFormat: thumbnailFormat,
                width: width
            )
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

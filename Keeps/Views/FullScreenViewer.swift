import SwiftUI

/// Full-screen viewer for culling shots.
/// Keyboard: ← / → navigate, Space or P picks, V toggles JPEG/RAW,
/// I cycles import mode, +/− zoom, 0 resets zoom, Esc closes.
/// Shots with both formats can be switched between JPEG and RAW views.
struct FullScreenViewer: View {
    let model: GalleryModel
    let shots: [Shot]
    @Binding var index: Int
    var onClose: () -> Void = {}

    private let imagePadding: CGFloat = 16
    private let maxZoom: CGFloat = 8
    private let doubleClickZoom: CGFloat = 2.5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: NSImage?
    @State private var isLoading = false
    @State private var variantKind: PhotoFile.Kind = .jpeg
    @State private var zoomScale: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize?
    @State private var magnifyStartScale: CGFloat?
    @State private var magnifyStartOffset: CGSize = .zero
    @State private var canvasSize: CGSize = .zero
    @FocusState private var isViewerFocused: Bool

    private var currentShot: Shot {
        shots[min(max(index, 0), shots.count - 1)]
    }

    private var currentFile: PhotoFile? {
        currentShot.file(kind: variantKind) ?? currentShot.thumbnailFile
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                ZStack {
                    Color.black
                    viewerImage
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    MagnifyGesture(minimumScaleDelta: 0.01)
                        .onChanged { handleMagnify($0, in: geometry.size) }
                        .onEnded { _ in endMagnify(in: geometry.size) }
                        .simultaneously(with:
                            DragGesture(minimumDistance: 1)
                                .onChanged { handleDrag($0, in: geometry.size) }
                                .onEnded { _ in endDrag(in: geometry.size) }
                        )
                )
                .onTapGesture(count: 2) {
                    toggleDoubleClickZoom()
                }
                .simultaneousGesture(TapGesture(count: 1).onEnded {
                    // Clicking the photo restores keyboard browsing after
                    // interacting with a control in the bottom bar.
                    isViewerFocused = true
                })
                .overlay(alignment: .topTrailing) {
                    closeButton
                        .padding(12)
                }
                .onAppear {
                    canvasSize = geometry.size
                }
                .onChange(of: geometry.size) { _, newSize in
                    canvasSize = newSize
                    panOffset = clampedOffset(panOffset, in: newSize)
                }
            }

            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .focusable()
        .focused($isViewerFocused)
        .focusEffectDisabled()
        .onAppear {
            // Take keyboard focus away from the gallery behind us,
            // otherwise arrow keys are swallowed by the scroll view.
            isViewerFocused = true
            variantKind = currentShot.jpeg != nil ? .jpeg : .raw
        }
        .onChange(of: currentFile) {
            resetZoom()
        }
        .onKeyPress(.leftArrow) { navigate(by: -1); return .handled }
        .onKeyPress(.rightArrow) { navigate(by: 1); return .handled }
        .onKeyPress(.upArrow) { navigate(by: -1); return .handled }
        .onKeyPress(.downArrow) { navigate(by: 1); return .handled }
        .onKeyPress(.space) { togglePick(); return .handled }
        .onKeyPress("p") { togglePick(); return .handled }
        .onKeyPress("v") { toggleVariant(); return .handled }
        .onKeyPress("i") { cycleImportMode(); return .handled }
        .onKeyPress("+") { zoom(by: 1.25); return .handled }
        .onKeyPress("=") { zoom(by: 1.25); return .handled }
        .onKeyPress("-") { zoom(by: 0.8); return .handled }
        .onKeyPress("0") { resetZoom(); return .handled }
        .onKeyPress(.escape) { onClose(); return .handled }
        .task(id: currentFile) {
            guard let currentFile else {
                image = nil
                isLoading = false
                return
            }

            // Show recently viewed or prefetched images immediately.
            if let cached = ThumbnailService.cachedLargePreview(for: currentFile) {
                image = cached
                isLoading = false
                prefetchNeighbors()
                return
            }

            image = nil
            isLoading = true
            let loaded = await ThumbnailService.largePreview(for: currentFile)
            guard !Task.isCancelled else { return }
            image = loaded
            isLoading = false
            if loaded != nil {
                prefetchNeighbors()
            }
        }
    }

    // MARK: Image

    @ViewBuilder
    private var viewerImage: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .padding(imagePadding)
                .accessibilityLabel(currentShot.baseName)
        } else if isLoading {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .accessibilityLabel("Loading photo")
        } else {
            ContentUnavailableView(
                "Preview Unavailable",
                systemImage: "photo",
                description: Text("This photo could not be displayed.")
            )
            .environment(\.colorScheme, .dark)
        }
    }

    // MARK: Top-right close button

    private var closeButton: some View {
        Button {
            onClose()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(.regularMaterial, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Close viewer (Esc)")
        .accessibilityLabel("Close viewer")
    }

    // MARK: Bottom bar

    /// Pick toggle, info and controls in a dedicated bottom bar, with the
    /// file path as a selectable status line beneath them.
    private var bottomBar: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                pickButton
                infoBlock

                Spacer(minLength: 12)

                controls
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            pathBar
        }
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    /// Left-side pick toggle with a fixed footprint.
    private var pickButton: some View {
        Button {
            togglePick()
        } label: {
            Image(systemName: model.isPicked(currentShot) ? "heart.fill" : "heart")
                .frame(width: 22, height: 22)
                .foregroundStyle(model.isPicked(currentShot) ? Color.red : Color.secondary)
        }
        .buttonStyle(.borderless)
        .help(model.isPicked(currentShot) ? "Remove pick (P)" : "Pick (P)")
        .accessibilityLabel(model.isPicked(currentShot) ? "Remove pick" : "Pick")
    }

    /// File path status line at the bottom of the viewer.
    private var pathBar: some View {
        HStack(spacing: 8) {
            if let currentFile {
                let path = currentFile.url.path
                Text(path)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(path)
                    .contextMenu {
                        Button("Copy Path") {
                            PhotoFileActions.copyPaths([currentFile])
                        }
                        Button("Show in Finder") {
                            PhotoFileActions.showInFinder([currentFile])
                        }
                    }

                Spacer(minLength: 8)

                Button {
                    PhotoFileActions.copyPaths([currentFile])
                } label: {
                    Label("Copy Path", systemImage: "doc.on.doc")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Copy file path")
                .accessibilityLabel("Copy file path")

                Button {
                    PhotoFileActions.showInFinder([currentFile])
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Show \(currentFile.url.lastPathComponent) in Finder")
                .accessibilityLabel("Show in Finder")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if currentShot.hasBoth {
                HStack(spacing: 4) {
                    Text("View")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    variantPicker
                }
            }

            ImportModeMenu(model: model, shot: currentShot, compact: true, shortcutHint: "I")
        }
    }

    /// Name, format, size, capture date and position in the set.
    private var infoBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(currentShot.baseName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let kind = currentFile?.kind {
                    // Fixed width so switching between JPEG and RAW
                    // doesn't shift the file size beside it.
                    Text(kind.displayName)
                        .font(.caption2.weight(.semibold))
                        .frame(width: 36, height: 16)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.primary)
                }
                if let size = currentFile?.formattedSize {
                    Text(size)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            HStack(spacing: 8) {
                if let date = model.shotDates[currentShot.id] {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                }
                Text("\(index + 1) of \(shots.count)")
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    /// Switches between the JPEG and RAW view of a shot.
    private var variantPicker: some View {
        Picker("Variant", selection: $variantKind) {
            Text("JPEG").tag(PhotoFile.Kind.jpeg)
            Text("RAW").tag(PhotoFile.Kind.raw)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Preview the JPEG or RAW version (V)")
    }

    // MARK: Zoom & pan

    private func handleMagnify(_ value: MagnifyGesture.Value, in size: CGSize) {
        let startScale = magnifyStartScale ?? zoomScale
        if magnifyStartScale == nil {
            magnifyStartScale = startScale
            magnifyStartOffset = panOffset
        }

        let target = min(max(startScale * value.magnification, 1), maxZoom)
        let ratio = target / startScale
        let anchor = CGPoint(
            x: value.startLocation.x - size.width / 2,
            y: value.startLocation.y - size.height / 2
        )
        let proposed = CGSize(
            width: ratio * magnifyStartOffset.width + anchor.x * (1 - ratio),
            height: ratio * magnifyStartOffset.height + anchor.y * (1 - ratio)
        )

        zoomScale = target
        panOffset = target <= 1 ? .zero : clampedOffset(proposed, in: size)
    }

    private func endMagnify(in size: CGSize) {
        magnifyStartScale = nil
        if zoomScale <= 1.001 {
            zoomScale = 1
            panOffset = .zero
        } else {
            panOffset = clampedOffset(panOffset, in: size)
        }
    }

    private func handleDrag(_ value: DragGesture.Value, in size: CGSize) {
        guard zoomScale > 1.001 else { return }
        let start = dragStartOffset ?? panOffset
        if dragStartOffset == nil {
            dragStartOffset = start
        }
        let proposed = CGSize(
            width: start.width + value.translation.width,
            height: start.height + value.translation.height
        )
        panOffset = clampedOffset(proposed, in: size)
    }

    private func endDrag(in size: CGSize) {
        dragStartOffset = nil
        guard zoomScale > 1.001 else {
            panOffset = .zero
            return
        }
        panOffset = clampedOffset(panOffset, in: size)
    }

    private func toggleDoubleClickZoom() {
        let animation: Animation? = reduceMotion ? nil : .easeOut(duration: 0.18)
        withAnimation(animation) {
            if zoomScale > 1.01 {
                resetZoom()
            } else {
                zoomScale = min(doubleClickZoom, maxZoom)
                panOffset = .zero
            }
        }
    }

    private func zoom(by factor: CGFloat) {
        let newScale = min(max(zoomScale * factor, 1), maxZoom)
        guard abs(newScale - zoomScale) > 0.0001 else { return }
        let ratio = newScale / zoomScale
        let animation: Animation? = reduceMotion ? nil : .easeOut(duration: 0.12)
        withAnimation(animation) {
            zoomScale = newScale
            if newScale <= 1 {
                panOffset = .zero
            } else {
                panOffset = clampedOffset(
                    CGSize(width: panOffset.width * ratio, height: panOffset.height * ratio),
                    in: canvasSize
                )
            }
        }
    }

    private func resetZoom() {
        zoomScale = 1
        panOffset = .zero
        dragStartOffset = nil
        magnifyStartScale = nil
    }

    /// Keeps the zoomed image within its pannable bounds.
    private func clampedOffset(_ proposed: CGSize, in size: CGSize) -> CGSize {
        guard zoomScale > 1, size.width > 0, size.height > 0 else { return .zero }

        let maxX: CGFloat
        let maxY: CGFloat

        if let image, image.size.width > 0, image.size.height > 0 {
            let availableWidth = max(size.width - imagePadding * 2, 1)
            let availableHeight = max(size.height - imagePadding * 2, 1)
            let fitScale = min(
                availableWidth / image.size.width,
                availableHeight / image.size.height
            )
            let displayedWidth = image.size.width * fitScale * zoomScale
            let displayedHeight = image.size.height * fitScale * zoomScale
            maxX = max(0, (displayedWidth - size.width) / 2)
            maxY = max(0, (displayedHeight - size.height) / 2)
        } else {
            maxX = max(0, size.width * (zoomScale - 1) / 2)
            maxY = max(0, size.height * (zoomScale - 1) / 2)
        }

        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    // MARK: Actions

    private func navigate(by offset: Int) {
        let newIndex = index + offset
        guard shots.indices.contains(newIndex) else { return }
        index = newIndex
    }

    private func togglePick() {
        model.togglePick(currentShot)
    }

    private func toggleVariant() {
        guard currentShot.hasBoth else { return }
        variantKind = variantKind == .jpeg ? .raw : .jpeg
    }

    /// Cycles through the import modes available for the current shot:
    /// both → RAW only → JPEG only → both.
    private func cycleImportMode() {
        let modes = currentShot.availableModes
        guard modes.count > 1 else { return }
        let current = model.effectiveMode(for: currentShot)
        let nextIndex = (modes.firstIndex(of: current).map { $0 + 1 } ?? 0) % modes.count
        model.setModeOverride(modes[nextIndex], for: currentShot)
    }

    /// Warms the cache for the previous and next shots so arrow-key
    /// browsing feels instant instead of waiting on each decode.
    private func prefetchNeighbors() {
        for offset in [-1, 1] {
            let neighborIndex = index + offset
            guard shots.indices.contains(neighborIndex) else { continue }
            let shot = shots[neighborIndex]
            guard let file = shot.file(kind: variantKind) ?? shot.thumbnailFile else { continue }
            ThumbnailService.prefetchLargePreview(for: file)
        }
    }
}

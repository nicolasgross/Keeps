import AVFoundation
import IOSurface
import SwiftUI

/// Viewer for culling shots, shown over the gallery below the title bar.
/// Keyboard: ← / → or H / L navigate, Space or P picks, V toggles JPEG/RAW,
/// I cycles import mode, X toggles the info sidebar, +/− zoom, 0 resets
/// zoom, Return plays or pauses a video, Esc closes.
/// Shots with both formats can be switched between JPEG (or HEIF) and RAW views.
struct FullScreenViewer: View {
    let model: GalleryModel
    /// The shots to browse. They and the position are looked up on every use:
    /// SwiftUI can keep calling key handlers of an earlier update, which would
    /// act on an old list or position if these were passed in as values.
    let browsedShots: () -> [Shot]
    /// The open shot of this update. Shown while the viewer closes, when the
    /// list may already be empty, for example because the card was removed.
    let openShot: Shot
    var onClose: () -> Void = {}

    /// Leaves room for the position label beside the player's controls, which
    /// are centered and up to 750 points wide.
    static let minWidth: CGFloat = 960

    private let imagePadding: CGFloat = 16

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var image: NSImage?
    /// The file `image` belongs to.
    @State private var imageFile: PhotoFile?
    /// Full-resolution pictures of the open shot, so that switching between
    /// its formats doesn't decode them again.
    @State private var fullSizeSurfaces: [PhotoFile: IOSurface] = [:]
    @State private var isLoading = false
    @State private var variantKind: PhotoFile.Kind = .jpeg
    @State private var zoomScale: CGFloat = 1
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize?
    @State private var magnifyStartScale: CGFloat?
    @State private var magnifyStartOffset: CGSize = .zero
    @State private var canvasSize: CGSize = .zero
    @State private var metadata: PhotoMetadata?
    /// Only holds an item while a video is shown, as an open file blocks ejecting.
    @State private var player = AVPlayer()
    /// Whether AVFoundation can play the video last checked.
    @State private var videoCheck: (url: URL, isPlayable: Bool)?
    @FocusState private var isViewerFocused: Bool

    private var shots: [Shot] { browsedShots() }

    /// Position of the open shot, or nil while the viewer closes.
    private var index: Int? {
        shots.firstIndex { $0.id == model.openShotID }
    }

    private var positionLabel: String {
        "\((index ?? 0) + 1) of \(shots.count)"
    }

    private var currentShot: Shot {
        index.map { shots[$0] } ?? openShot
    }

    private var currentFile: PhotoFile? {
        currentShot.file(kind: variantKind) ?? currentShot.thumbnailFile
    }

    private var isVideo: Bool {
        currentShot.video != nil
    }

    private var metadataTaskKey: String {
        guard model.showsPhotoInfo, let currentFile else { return "" }
        return currentFile.url.path
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    ZStack {
                        Color.black
                        viewerImage
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .scaleEffect(zoomScale)
                            .offset(panOffset)
                        if isLoading {
                            ProgressView()
                                .controlSize(.large)
                                .tint(.white)
                                .accessibilityLabel(isVideo ? "Loading video" : "Loading photo")
                                // Most pictures load too fast to need it.
                                .transition(.asymmetric(
                                    insertion: .opacity.animation(.easeIn(duration: 0.2).delay(0.3)),
                                    removal: .identity
                                ))
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .contentShape(Rectangle())
                    // Zooming is for photos; a video's clicks belong to its player.
                    .gesture(
                        MagnifyGesture(minimumScaleDelta: 0.01)
                            .onChanged { handleMagnify($0, in: geometry.size) }
                            .onEnded { _ in endMagnify(in: geometry.size) }
                            .simultaneously(with:
                                DragGesture(minimumDistance: 1)
                                    .onChanged { handleDrag($0, in: geometry.size) }
                                    .onEnded { _ in endDrag(in: geometry.size) }
                            ),
                        including: isVideo ? .subviews : .all
                    )
                    .gesture(
                        TapGesture(count: 2).onEnded { toggleDoubleClickZoom() },
                        including: isVideo ? .subviews : .all
                    )
                    .simultaneousGesture(TapGesture(count: 1).onEnded {
                        // Clicking the photo restores keyboard browsing after
                        // interacting with a control in the bottom bar.
                        isViewerFocused = true
                    })
                    .overlay(alignment: .bottomTrailing) {
                        Text(positionLabel)
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.6), in: Capsule())
                            .padding(12)
                            // Above the player's controls while the info sidebar
                            // leaves no room beside them.
                            .padding(.bottom, isVideo && geometry.size.width < Self.minWidth ? 52 : 0)
                            .accessibilityLabel("\(isVideo ? "Video" : "Photo") \(positionLabel)")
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

            if model.showsPhotoInfo {
                Divider()
                PhotoInfoSidebar(
                    shot: currentShot,
                    file: currentFile,
                    metadata: metadata,
                    fallbackDate: model.shotDates[currentShot.id]
                )
                .frame(width: 300)
                .transition(.move(edge: .trailing))
            }
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        // Under the title bar, show the window's own background instead of
        // the viewer or the gallery behind it.
        .clipped()
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                infoToggleButton
            }
            ToolbarItem(placement: .primaryAction) {
                closeButton
            }
        }
        .focusable()
        .focused($isViewerFocused)
        .focusEffectDisabled()
        .onAppear {
            // Take keyboard focus away from the gallery behind us,
            // otherwise arrow keys are swallowed by the scroll view.
            isViewerFocused = true
            // Showing the viewer can move the focus again, so take it once more.
            Task { @MainActor in
                isViewerFocused = true
            }
        }
        .onChange(of: currentShot.id) {
            fullSizeSurfaces = [:]
            resetZoom()
        }
        .onChange(of: currentFile) {
            releaseVideo()
        }
        .onDisappear {
            releaseVideo()
            // SwiftUI can keep the state of a closed view.
            fullSizeSurfaces = [:]
        }
        .onChange(of: model.viewerRequest?.id) {
            guard let command = model.viewerRequest?.command else { return }
            perform(command)
        }
        .onKeyPress(.leftArrow) { navigate(by: -1); return .handled }
        .onKeyPress(.rightArrow) { navigate(by: 1); return .handled }
        .onKeyPress(.upArrow) { navigate(by: -1); return .handled }
        .onKeyPress(.downArrow) { navigate(by: 1); return .handled }
        .onKeyPress("h") { navigate(by: -1); return .handled }
        .onKeyPress("l") { navigate(by: 1); return .handled }
        .onKeyPress(.space) { togglePick(); return .handled }
        .onKeyPress("p") { togglePick(); return .handled }
        .onKeyPress("v") { toggleVariant(); return .handled }
        .onKeyPress("i") { cycleImportMode(); return .handled }
        .onKeyPress("x") { toggleInfoSidebar(); return .handled }
        .onKeyPress("+") { zoom(by: 1.25); return .handled }
        .onKeyPress("=") { zoom(by: 1.25); return .handled }
        .onKeyPress("-") { zoom(by: 0.8); return .handled }
        .onKeyPress("0") { resetZoom(); return .handled }
        // Not on repeats: holding the Return that opened the viewer must not play.
        .onKeyPress(.return, phases: .down) { _ in
            guard isVideo else { return .ignored }
            togglePlayback()
            return .handled
        }
        .onKeyPress(.escape) { onClose(); return .handled }
        .task(id: currentFile) {
            guard let currentFile else {
                image = nil
                isLoading = false
                return
            }
            if currentFile.kind == .video {
                await loadVideo(currentFile)
            } else {
                await loadPhoto(currentFile)
            }
        }
        .task(id: metadataTaskKey) {
            guard model.showsPhotoInfo, let currentFile else {
                metadata = nil
                return
            }
            metadata = nil
            let loaded = await MetadataService.metadata(for: currentFile)
            guard !Task.isCancelled else { return }
            metadata = loaded
        }
    }

    // MARK: Image

    private var isImageOfCurrentShot: Bool {
        imageFile.map(currentShot.files.contains) ?? false
    }

    /// The open picture in full resolution, once it is loaded.
    private var fullSizeSurface: IOSurface? {
        imageFile.flatMap { fullSizeSurfaces[$0] }
    }

    /// Shows the preview, which is often there immediately, and then the
    /// photo in full resolution on top of it.
    private func loadPhoto(_ file: PhotoFile) async {
        await loadPreview(file)
        guard image != nil, fullSizeSurfaces[file] == nil else { return }
        // Not for photos that are only passed while browsing.
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled,
              let surface = await ThumbnailService.fullSizeSurface(for: file),
              !Task.isCancelled else { return }
        fullSizeSurfaces[file] = surface
    }

    private func loadPreview(_ file: PhotoFile) async {
        // Show recently viewed or prefetched images immediately.
        if let cached = ThumbnailService.cachedLargePreview(for: file) {
            show(cached, of: file)
            prefetchNeighbors()
            return
        }

        // The other format of the same shot stays until this one is ready.
        if !isImageOfCurrentShot {
            image = nil
        }
        isLoading = true
        let loaded = await ThumbnailService.largePreview(for: file)
        guard !Task.isCancelled else { return }
        show(loaded, of: file)
        if loaded != nil {
            prefetchNeighbors()
        }
    }

    /// Shows a loaded picture. After a change of format, the zoomed area stays.
    private func show(_ newImage: NSImage?, of file: PhotoFile) {
        if let newImage, let image, isImageOfCurrentShot, zoomScale > 1 {
            let isRAW = file.kind == .raw
            let factor = Self.zoomFactor(
                fromRAW: isRAW ? newImage.size : image.size,
                toDeveloped: isRAW ? image.size : newImage.size,
                in: availableSize(in: canvasSize)
            )
            zoomScale = min(max(isRAW ? zoomScale / factor : zoomScale * factor, 1), maxZoom)
        }
        image = newImage
        imageFile = file
        isLoading = false
        if newImage == nil {
            resetZoom()
        } else {
            panOffset = clampedOffset(panOffset, in: canvasSize)
        }
    }

    /// Shows the poster frame, then hands the video to the player, paused.
    private func loadVideo(_ file: PhotoFile) async {
        releaseVideo()
        let asset = AVURLAsset(url: file.url)
        async let isPlayable = asset.load(.isPlayable)
        await loadPreview(file)
        let canPlay = (try? await isPlayable) ?? false
        guard !Task.isCancelled else { return }
        videoCheck = (file.url, canPlay)
        if canPlay {
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        }
    }

    private func releaseVideo() {
        videoCheck = nil
        VideoPlayerView.release(player)
    }

    private func togglePlayback() {
        guard let item = player.currentItem else { return }
        if player.rate != 0 {
            player.pause()
            return
        }
        // Play again from the start once the end was reached.
        if item.duration.isNumeric, player.currentTime() >= item.duration {
            player.seek(to: .zero)
        }
        player.play()
    }

    @ViewBuilder
    private var viewerImage: some View {
        let video = videoCheck?.url == currentFile?.url ? videoCheck : nil
        if video?.isPlayable == false {
            unavailablePreview(systemImage: "video.slash", description: "This video can’t be played.")
        } else if image != nil || video != nil {
            ZStack {
                // Stays behind the player, which is transparent until it has
                // its first frame.
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .overlay {
                            if let fullSizeSurface {
                                FullSizeImageView(surface: fullSizeSurface)
                            }
                        }
                        .accessibilityLabel(currentShot.baseName)
                        .accessibilityHidden(video != nil)
                }
                if video != nil {
                    VideoPlayerView(player: player) {
                        // The player took the keyboard: take it back.
                        isViewerFocused = false
                        Task { @MainActor in
                            isViewerFocused = true
                        }
                    }
                    .accessibilityLabel(currentShot.baseName)
                }
            }
            .padding(imagePadding)
        } else if isLoading || isVideo {
            // A video without a poster is followed shortly by the player or
            // the message above.
            Color.clear
        } else {
            unavailablePreview(systemImage: "photo", description: "This photo could not be displayed.")
        }
    }

    private func unavailablePreview(systemImage: String, description: String) -> some View {
        ContentUnavailableView(
            "Preview Unavailable",
            systemImage: systemImage,
            description: Text(description)
        )
        .environment(\.colorScheme, .dark)
    }

    // MARK: Top-right controls

    /// Toggles the trailing EXIF/RAW info sidebar. Lives beside the close
    /// button, matching macOS's top-right inspector/info placement.
    private var infoToggleButton: some View {
        Button {
            toggleInfoSidebar()
        } label: {
            Label(
                model.showsPhotoInfo ? "Hide photo info" : "Show photo info",
                systemImage: model.showsPhotoInfo ? "info.circle.fill" : "info.circle"
            )
        }
        .help(model.showsPhotoInfo ? "Hide photo info (X)" : "Show photo info (X)")
        .accessibilityAddTraits(model.showsPhotoInfo ? .isSelected : [])
    }

    private var closeButton: some View {
        Button {
            onClose()
        } label: {
            Label("Close viewer", systemImage: "xmark")
        }
        .help("Close viewer (Esc)")
    }

    // MARK: Bottom bar

    /// Pick toggle, info and controls in a dedicated bottom bar, with the
    /// file path as a selectable status line beneath them.
    private var bottomBar: some View {
        VStack(spacing: 0) {
            // Beside the info sidebar, a small window has little room.
            ViewThatFits(in: .horizontal) {
                bottomBarContent(.labeled)
                bottomBarContent(.unlabeled)
                bottomBarContent(.compact)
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

    /// Ways to lay out the bottom bar, from wide to narrow.
    private enum BottomBarStyle {
        case labeled
        case unlabeled
        /// Also chooses the import format from a menu instead of segments.
        case compact
    }

    private func bottomBarContent(_ style: BottomBarStyle) -> some View {
        HStack(alignment: .center, spacing: 12) {
            pickButton
            infoBlock
                // A long name is shortened instead of asking for a narrower bar.
                .frame(minWidth: 0, idealWidth: 170, maxWidth: .infinity, alignment: .leading)

            controls(style)
                // Labels would wrap instead of leaving the bar to a narrower style.
                .fixedSize()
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
        .help(model.isPicked(currentShot) ? "Remove from Keeps (P)" : "Keep (P)")
        .accessibilityLabel(model.isPicked(currentShot) ? "Remove from Keeps" : "Keep")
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

    /// Preview variant and import format are separate choices, so they get
    /// distinct controls and are only shown when the shot has both formats.
    @ViewBuilder
    private func controls(_ style: BottomBarStyle) -> some View {
        if currentShot.hasBoth {
            HStack(spacing: 12) {
                viewControl(style)

                Divider()
                    .frame(height: 20)

                importControl(style)
            }
        }
    }

    /// Lightweight toggle showing which file is currently previewed.
    private func viewControl(_ style: BottomBarStyle) -> some View {
        HStack(spacing: 8) {
            if style == .labeled {
                Text("View")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            Button {
                toggleVariant()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "eye")
                        .frame(width: 16)
                    Text(currentFile?.formatName ?? "")
                        .frame(width: 34, alignment: .leading)
                }
                .font(.body)
            }
            .buttonStyle(.bordered)
            .help("Preview the \(currentShot.jpeg?.formatName ?? "") or RAW version (V)")
            .accessibilityLabel(
                "Viewing \(currentFile?.formatName ?? ""). Toggle with V"
            )
        }
    }

    /// Segmented import format picker, replacing the old text menu.
    private func importControl(_ style: BottomBarStyle) -> some View {
        HStack(spacing: 8) {
            if style == .labeled {
                Text("Import format")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            Group {
                if style == .compact {
                    importPicker.pickerStyle(.menu)
                } else {
                    importPicker.pickerStyle(.segmented)
                }
            }
            .labelsHidden()
            .font(.body)
            .fixedSize()
            .help("Choose the import format for \(currentShot.baseName) (I)")
        }
    }

    private var importPicker: some View {
        Picker("Import format", selection: importModeSelection) {
            ForEach(currentShot.availableModes) { mode in
                Text(mode.displayName(for: [currentShot]))
                    .font(.body)
                    .frame(minWidth: 74)
                    .tag(mode)
            }
        }
    }

    private var importModeSelection: Binding<ImportMode> {
        Binding(
            get: { model.effectiveMode(for: currentShot) },
            set: { model.setModeOverride($0, for: currentShot) }
        )
    }

    /// Name and available formats, then file sizes and capture date on
    /// separate lines. Position in the set is overlaid on the image.
    private var infoBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(currentShot.baseName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                // Shows which formats exist for this shot, not which one
                // is currently previewed. Fixed width keeps the layout from
                // shifting; RAW+JPEG gets extra room, single formats keep
                // the original compact size.
                Text(currentShot.formatLabel)
                    .font(.caption2.weight(.semibold))
                    .frame(
                        width: currentShot.hasBoth ? 72 : 58,
                        height: currentShot.hasBoth ? 18 : 16
                    )
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.primary)
            }
            // Show the size of every file present for the shot, joined
            // as "RAW size + JPEG size" when both exist.
            if let sizes = currentShot.fileSizeSummary {
                Text(sizes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            if let date = model.shotDates[currentShot.id] {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: Zoom & pan

    /// Zoom that shows each pixel of the photo as one pixel on the screen, or
    /// 1 until the photo is loaded in full resolution.
    private var actualSizeZoom: CGFloat {
        guard let fullSizeSurface else { return 1 }
        return Self.actualSizeZoom(
            of: CGSize(width: fullSizeSurface.width, height: fullSizeSurface.height),
            in: availableSize(in: canvasSize),
            displayScale: displayScale
        )
    }

    static func actualSizeZoom(of size: CGSize, in container: CGSize, displayScale: CGFloat) -> CGFloat {
        1 / (fitScale(of: size, in: container) * displayScale)
    }

    /// Never below the current zoom, as 100% can change with the window's size.
    private var maxZoom: CGFloat {
        max(8, actualSizeZoom, zoomScale)
    }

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
                // Small photos are already shown at 100% or larger.
                zoomScale = actualSizeZoom > 1.01 ? actualSizeZoom : 2.5
                panOffset = .zero
            }
        }
    }

    private func zoom(by factor: CGFloat) {
        guard !isVideo else { return }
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

    /// Space for the picture when it is fitted into the window.
    private func availableSize(in canvas: CGSize) -> CGSize {
        CGSize(
            width: max(canvas.width - imagePadding * 2, 1),
            height: max(canvas.height - imagePadding * 2, 1)
        )
    }

    private static func fitScale(of size: CGSize, in container: CGSize) -> CGFloat {
        min(container.width / size.width, container.height / size.height)
    }

    /// Factor for the zoom that makes a JPEG or HEIF show its subject as large
    /// as the RAW picture did. It is 1 unless the camera was set to another
    /// aspect ratio: then it crops the middle out of the RAW picture.
    static func zoomFactor(fromRAW raw: CGSize, toDeveloped developed: CGSize, in container: CGSize) -> CGFloat {
        fitScale(of: developed, in: raw) * fitScale(of: raw, in: container) / fitScale(of: developed, in: container)
    }

    /// Keeps the zoomed image within its pannable bounds.
    private func clampedOffset(_ proposed: CGSize, in size: CGSize) -> CGSize {
        guard zoomScale > 1, size.width > 0, size.height > 0 else { return .zero }

        let maxX: CGFloat
        let maxY: CGFloat

        if let image, image.size.width > 0, image.size.height > 0 {
            let fitScale = Self.fitScale(of: image.size, in: availableSize(in: size))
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

    /// Runs a command sent by a menu command to the open viewer.
    private func perform(_ command: ViewerCommand) {
        switch command {
        case .zoomIn: zoom(by: 1.25)
        case .zoomOut: zoom(by: 0.8)
        case .resetZoom: resetZoom()
        case .previous: navigate(by: -1)
        case .next: navigate(by: 1)
        case .toggleVariant: toggleVariant()
        case .playPause: togglePlayback()
        case .close: onClose()
        }
    }

    private func navigate(by offset: Int) {
        guard let newIndex = index.map({ $0 + offset }), shots.indices.contains(newIndex) else { return }
        model.openShotID = shots[newIndex].id
    }

    private func togglePick() {
        model.togglePick(currentShot)
    }

    private func toggleVariant() {
        guard currentShot.hasBoth else { return }
        variantKind = variantKind == .jpeg ? .raw : .jpeg
    }

    private func toggleInfoSidebar() {
        let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.18)
        withAnimation(animation) {
            model.showsPhotoInfo.toggle()
        }
    }

    /// Cycles through the import modes left to right:
    /// JPEG → RAW → JPEG+RAW → JPEG.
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
        guard let index else { return }
        for offset in [-1, 1] {
            let neighborIndex = index + offset
            guard shots.indices.contains(neighborIndex) else { continue }
            let shot = shots[neighborIndex]
            guard let file = shot.file(kind: variantKind) ?? shot.thumbnailFile else { continue }
            ThumbnailService.prefetchLargePreview(for: file)
        }
    }
}

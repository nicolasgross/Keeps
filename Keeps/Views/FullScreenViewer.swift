import SwiftUI
import MapKit

/// Full-screen viewer for culling shots.
/// Keyboard: ← / → or H / L navigate, Space or P picks, V toggles JPEG/RAW,
/// I cycles import mode, X toggles the info sidebar, +/− zoom, 0 resets
/// zoom, Esc closes.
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
    @State private var showInfoSidebar = false
    @State private var metadata: PhotoMetadata?
    @FocusState private var isViewerFocused: Bool

    private var currentShot: Shot {
        shots[min(max(index, 0), shots.count - 1)]
    }

    private var currentFile: PhotoFile? {
        currentShot.file(kind: variantKind) ?? currentShot.thumbnailFile
    }

    private var metadataTaskKey: String {
        guard showInfoSidebar, let currentFile else { return "" }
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
                    HStack(spacing: 8) {
                        infoToggleButton
                        closeButton
                    }
                    .padding(12)
                }
                .overlay(alignment: .bottomTrailing) {
                    Text("\(index + 1) of \(shots.count)")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(12)
                        .accessibilityLabel("Photo \(index + 1) of \(shots.count)")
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

            if showInfoSidebar {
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
        .task(id: metadataTaskKey) {
            guard showInfoSidebar, let currentFile else {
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

    // MARK: Top-right controls

    /// Toggles the trailing EXIF/RAW info sidebar. Lives beside the close
    /// button, matching macOS's top-right inspector/info placement.
    private var infoToggleButton: some View {
        Button {
            toggleInfoSidebar()
        } label: {
            Image(systemName: showInfoSidebar ? "info.circle.fill" : "info.circle")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(.regularMaterial, in: Circle())
                .foregroundStyle(showInfoSidebar ? Color.accentColor : Color.primary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(showInfoSidebar ? "Hide photo info (X)" : "Show photo info and RAW format (X)")
        .accessibilityLabel(showInfoSidebar ? "Hide photo info" : "Show photo info")
        .accessibilityAddTraits(showInfoSidebar ? .isSelected : [])
    }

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

    /// Preview variant and import format are separate choices, so they get
    /// distinct controls and are only shown when the shot has both formats.
    @ViewBuilder
    private var controls: some View {
        if currentShot.hasBoth {
            HStack(spacing: 12) {
                viewControl

                Divider()
                    .frame(height: 20)

                importControl
            }
        }
    }

    /// Lightweight toggle showing which file is currently previewed.
    private var viewControl: some View {
        HStack(spacing: 8) {
            Text("View")
                .font(.body)
                .foregroundStyle(.secondary)

            Button {
                toggleVariant()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "eye")
                        .frame(width: 16)
                    Text(currentFile?.kind.displayName ?? "JPEG")
                        .frame(width: 34, alignment: .leading)
                }
                .font(.body)
            }
            .buttonStyle(.bordered)
            .help("Preview the JPEG or RAW version (V)")
            .accessibilityLabel(
                "Viewing \(currentFile?.kind.displayName ?? "JPEG"). Toggle with V"
            )
        }
    }

    /// Segmented import format picker, replacing the old text menu.
    private var importControl: some View {
        HStack(spacing: 8) {
            Text("Import format")
                .font(.body)
                .foregroundStyle(.secondary)

            Picker("Import format", selection: importModeSelection) {
                ForEach(currentShot.availableModes) { mode in
                    Text(mode.segmentTitle)
                        .font(.body)
                        .frame(minWidth: 74)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .font(.body)
            .fixedSize()
            .help("Choose the import format for \(currentShot.baseName) (I)")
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
                Text(currentShot.formatSummary)
                    .font(.caption2.weight(.semibold))
                    .frame(
                        width: currentShot.hasBoth ? 72 : 58,
                        height: currentShot.hasBoth ? 18 : 16
                    )
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.primary)
            }
            // Show the size of every file present for the shot, joined
            // as "JPEG size + RAW size" when both exist.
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
            }
        }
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

    private func toggleInfoSidebar() {
        let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.18)
        withAnimation(animation) {
            showInfoSidebar.toggle()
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
        for offset in [-1, 1] {
            let neighborIndex = index + offset
            guard shots.indices.contains(neighborIndex) else { continue }
            let shot = shots[neighborIndex]
            guard let file = shot.file(kind: variantKind) ?? shot.thumbnailFile else { continue }
            ThumbnailService.prefetchLargePreview(for: file)
        }
    }
}

private extension ImportMode {
    var segmentTitle: String { displayName }
}

private extension Shot {
    /// Formats available for this shot, independent of the preview variant.
    var formatSummary: String {
        if hasBoth { return "RAW+JPEG" }
        return raw != nil ? "RAW" : "JPEG"
    }
}

/// Trailing viewer sidebar showing file details, exact RAW format and EXIF.
private struct PhotoInfoSidebar: View {
    let shot: Shot
    let file: PhotoFile?
    let metadata: PhotoMetadata?
    let fallbackDate: Date?

    @State private var showLargeMap = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Photo Info")
                    .font(.headline)
                Spacer()
                if metadata == nil {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    fileSection
                    imageSection
                    exposureSection
                    locationSection
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(.bar)
        .sheet(isPresented: $showLargeMap) {
            if let metadata, let latitude = metadata.latitude, let longitude = metadata.longitude {
                GeoMapSheet(
                    latitude: latitude,
                    longitude: longitude,
                    coordinateText: coordinateText(metadata) ?? ""
                )
            }
        }
    }

    // MARK: Sections

    /// Every section and row is always rendered, with an em dash for missing
    /// values, so field positions never shift while browsing photos.
    private var fileSection: some View {
        infoSection("File") {
            infoRow("File", file?.url.lastPathComponent)
            infoRow("Format", file?.formatDisplayName)
            infoRow("Size", file?.formattedSize)
            infoRow("Dimensions", metadata.flatMap(dimensionsText))
            infoRow("Captured", capturedText)
        }
    }

    private var imageSection: some View {
        infoSection("Camera") {
            infoRow("Camera", metadata.flatMap(cameraText))
            infoRow("Lens", metadata?.lensModel)
            infoRow("Software", metadata?.software)
        }
    }

    private var exposureSection: some View {
        infoSection("Exposure") {
            infoRow("Focal length", metadata.flatMap(focalLengthText))
            infoRow("Aperture", metadata.flatMap { $0.fNumber.map(apertureText) })
            infoRow("Shutter", metadata.flatMap { $0.exposureTime.flatMap(shutterText) })
            infoRow("ISO", metadata.flatMap { $0.iso.map { "ISO \($0)" } })
            infoRow("Exposure comp.", metadata.flatMap { $0.exposureBias.flatMap(exposureBiasText) })
        }
    }

    private var locationSection: some View {
        infoSection("Location") {
            locationMap
            infoRow("Coordinates", metadata.flatMap(coordinateText))
            infoRow("Altitude", metadata.flatMap { $0.altitude.map(altitudeText) })
        }
    }

    @ViewBuilder
    private var locationMap: some View {
        if let metadata, let latitude = metadata.latitude, let longitude = metadata.longitude {
            Button {
                showLargeMap = true
            } label: {
                EmbeddedGeoMap(latitude: latitude, longitude: longitude)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.55), in: Circle())
                            .padding(6)
                    }
            }
            .buttonStyle(.plain)
            .help("Click to enlarge map")
            .accessibilityLabel("Photo location map. Show larger map")
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.quaternary)
                VStack(spacing: 6) {
                    Image(systemName: "mappin.slash")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("No location data")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 150)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.quaternary, lineWidth: 1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("No location data")
        }
    }

    private func infoSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                content()
            }
        }
    }

    private func infoRow(_ label: String, _ value: String?) -> some View {
        let display = value.flatMap { $0.isEmpty ? nil : $0 }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(display ?? "—")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(display == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(display ?? "")
        }
    }

    // MARK: Formatting

    private var capturedText: String? {
        let date = metadata?.dateTaken ?? fallbackDate
        return date?.formatted(date: .abbreviated, time: .standard)
    }

    private func dimensionsText(_ metadata: PhotoMetadata) -> String? {
        guard let width = metadata.pixelWidth, let height = metadata.pixelHeight else {
            return nil
        }
        return "\(width) × \(height) px"
    }

    private func cameraText(_ metadata: PhotoMetadata) -> String? {
        switch (metadata.cameraMake, metadata.cameraModel) {
        case let (make?, model?):
            if model.lowercased().hasPrefix(make.lowercased()) {
                return model
            }
            return "\(make) \(model)"
        case let (make?, nil):
            return make
        case let (nil, model?):
            return model
        default:
            return nil
        }
    }

    private func coordinateText(_ metadata: PhotoMetadata) -> String? {
        guard let latitude = metadata.latitude, let longitude = metadata.longitude else {
            return nil
        }
        let latDirection = latitude >= 0 ? "N" : "S"
        let lonDirection = longitude >= 0 ? "E" : "W"
        return String(
            format: "%.6f° %@, %.6f° %@",
            abs(latitude), latDirection, abs(longitude), lonDirection
        )
    }

    private func altitudeText(_ value: Double) -> String {
        "\(numberText(value, maxDecimals: 1)) m"
    }

    private func focalLengthText(_ metadata: PhotoMetadata) -> String? {
        guard let focal = metadata.focalLength, focal > 0 else { return nil }
        let base = "\(numberText(focal)) mm"
        if let equivalent = metadata.focalLength35mm, equivalent > 0 {
            return "\(base) (\(equivalent) mm equiv.)"
        }
        return base
    }

    private func apertureText(_ value: Double) -> String {
        "f/\(numberText(value))"
    }

    private func shutterText(_ value: Double) -> String? {
        guard value > 0 else { return nil }
        if value >= 0.5 {
            return "\(numberText(value, maxDecimals: 1)) s"
        }
        let denominator = Int((1 / value).rounded())
        return "1/\(denominator) s"
    }

    private func exposureBiasText(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        if abs(value) < 0.005 { return "0 EV" }
        return String(format: "%+.1f EV", value)
    }

    private func numberText(_ value: Double, maxDecimals: Int = 1) -> String {
        if abs(value - value.rounded()) < 0.05 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.\(maxDecimals)f", value)
    }
}

/// Small, non-interactive map embedded in the info sidebar.
private struct EmbeddedGeoMap: View {
    let latitude: Double
    let longitude: Double

    var body: some View {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        Map(
            initialPosition: .region(MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            )),
            interactionModes: []
        ) {
            Marker("Photo", systemImage: "camera.fill", coordinate: coordinate)
                .tint(Color.accentColor)
        }
        .mapStyle(.standard)
        .allowsHitTesting(false)
    }
}

/// Larger, interactive map sheet opened from the sidebar map.
private struct GeoMapSheet: View {
    let latitude: Double
    let longitude: Double
    let coordinateText: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        VStack(spacing: 0) {
            HStack {
                Text("Location")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            Map(
                initialPosition: .region(MKCoordinateRegion(
                    center: coordinate,
                    span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
                ))
            ) {
                Marker("Photo", systemImage: "camera.fill", coordinate: coordinate)
                    .tint(Color.accentColor)
            }
            .mapStyle(.standard)

            Divider()

            HStack {
                Text(coordinateText)
                    .font(.caption)
                    .monospacedDigit()
                    .textSelection(.enabled)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 640, height: 500)
    }
}



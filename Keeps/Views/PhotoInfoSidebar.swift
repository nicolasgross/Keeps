import SwiftUI

/// Trailing viewer sidebar showing file details, EXIF and location.
struct PhotoInfoSidebar: View {
    let shot: Shot
    let file: PhotoFile?
    let metadata: PhotoMetadata?
    let fallbackDate: Date?

    @State private var showLargeMap = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isVideo ? "Video Info" : "Photo Info")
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
                    // Exposure settings never apply to videos.
                    if !isVideo {
                        exposureSection
                    }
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
            if isVideo {
                infoRow("Duration", metadata?.duration.map(durationText))
                infoRow("Frame rate", metadata?.frameRate.map { "\(numberText($0, maxDecimals: 2)) fps" })
                infoRow("Codec", metadata?.codec)
            }
            infoRow("Captured", capturedText)
        }
    }

    private var isVideo: Bool {
        shot.video != nil
    }

    private var imageSection: some View {
        infoSection("Camera") {
            infoRow("Camera", metadata.flatMap(cameraText))
            if !isVideo {
                infoRow("Lens", metadata?.lensModel)
                infoRow("Software", metadata?.software)
            }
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
                PhotoMap(latitude: latitude, longitude: longitude, isInteractive: false)
                    .allowsHitTesting(false)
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

    private func durationText(_ seconds: Double) -> String {
        let duration = Duration.seconds(seconds.rounded())
        return duration.formatted(.time(pattern: seconds < 3600 ? .minuteSecond : .hourMinuteSecond))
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

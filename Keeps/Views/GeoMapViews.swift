import SwiftUI
import MapKit

/// Map centred on a photo's coordinates, used embedded and in the large sheet.
struct PhotoMap: View {
    let latitude: Double
    let longitude: Double
    var isInteractive = true

    private var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var body: some View {
        Map(
            initialPosition: .region(MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            )),
            interactionModes: isInteractive ? .all : []
        ) {
            Marker("Photo", systemImage: "camera.fill", coordinate: coordinate)
                .tint(Color.accentColor)
        }
        .mapStyle(.standard)
    }
}

/// Larger, interactive map sheet opened from the sidebar map.
struct GeoMapSheet: View {
    let latitude: Double
    let longitude: Double
    let coordinateText: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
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

            PhotoMap(latitude: latitude, longitude: longitude)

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

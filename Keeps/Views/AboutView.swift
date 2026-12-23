import SwiftUI
import AppKit

/// Small About window with the app icon, version and author.
struct AboutView: View {
    private var appIcon: NSImage {
        NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        if let build = info?["CFBundleVersion"] as? String, !build.isEmpty {
            return "\(version) (\(build))"
        }
        return version
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 128, height: 128)
                .accessibilityLabel("Keeps app icon")

            Text("Keeps")
                .font(.title2.weight(.semibold))

            Text("Version \(versionText)")
                .font(.callout)
                .foregroundStyle(.secondary)

            Text("Created by Nicolas Gross")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(width: 300)
    }
}

import SwiftUI
import AppKit

/// Small About window with the app icon, version, author and license.
struct AboutView: View {
    private var appIcon: NSImage {
        NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    }

    private var versionText: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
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

            Text("Licensed under the GNU General Public License v3.0 (GPLv3)")
                .font(.callout)
                .foregroundStyle(.secondary)

            Link("Source Code on GitHub",
                 destination: URL(string: "https://github.com/nicolasgross/Keeps")!)
                .font(.callout)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(width: 300)
    }
}

import SwiftUI

/// App settings, shown in the standard macOS Settings window
/// (app menu → Settings… / ⌘,).
struct SettingsView: View {
    @Bindable var model: GalleryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Grouped form: one row per setting with header/footer
            // explanations, instead of free-floating text blocks.
            Form {
            Section {
                Picker("Default import mode", selection: $model.defaultImportMode) {
                    ForEach(ImportMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            } header: {
                Text("Import")
            } footer: {
                Text("Used for every picked photo unless you change it per photo in the full-screen viewer.")
            }

            Section {
                LabeledContent("Destination album", value: PhotoImporter.albumTitle)
            } header: {
                Text("Photos")
            } footer: {
                Text("Imported photos are added to this album. iCloud Photos uploads them from there.")
            }
            }
            .formStyle(.grouped)
            .padding(.horizontal, 8)

            Divider()

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 480)
    }
}

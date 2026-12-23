import SwiftUI

/// App settings, shown in the standard macOS Settings window
/// (app menu → Settings… / ⌘,).
struct SettingsView: View {
    @Bindable var model: GalleryModel
    @State private var cacheSize: Int64?
    @State private var isClearingCache = false

    var body: some View {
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
                LabeledContent("Destination album") {
                    TextField(PhotoImporter.defaultAlbumTitle, text: $model.albumTitle)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 200)
                }
            } header: {
                Text("Photos")
            } footer: {
                Text("Imported photos are added to this album. Leave empty to use “\(PhotoImporter.defaultAlbumTitle)”. iCloud Photos uploads them from there.")
            }

            Section {
                Picker("Thumbnail source", selection: $model.thumbnailFormat) {
                    ForEach(ThumbnailFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
            } header: {
                Text("Thumbnails")
            } footer: {
                Text("Which file to show in thumbnails when a photo has both JPEG and RAW. JPEG-only and RAW-only photos always use the available file.")
            }

            Section {
                LabeledContent("Thumbnail cache") {
                    Text(cacheSize.map { $0.formattedFileSize } ?? "Calculating…")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Button {
                    clearCache()
                } label: {
                    HStack(spacing: 6) {
                        if isClearingCache {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text("Clear Cache")
                    }
                }
                .disabled(isClearingCache)
            } header: {
                Text("Cache")
            } footer: {
                Text("Cached thumbnails and previews are always regenerated when needed. Old or oversized cache files are removed automatically.")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 8)
        .frame(width: 500)
        .task {
            cacheSize = await ThumbnailService.diskCacheSize()
        }
    }

    private func clearCache() {
        isClearingCache = true
        Task {
            await ThumbnailService.clearCache()
            cacheSize = await ThumbnailService.diskCacheSize()
            isClearingCache = false
        }
    }
}

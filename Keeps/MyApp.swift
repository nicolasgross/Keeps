import SwiftUI

@main struct MyApp: App {
    @State private var model = GalleryModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}

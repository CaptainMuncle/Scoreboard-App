import SwiftUI

@main
struct ScopedWatch_Watch_AppApp: App {
    @State private var model = WatchModel()

    init() {
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .tint(SD.accent)
                .onAppear { model.activate() }
        }
    }
}

import SwiftUI

@main
struct ScopedWatch_Watch_AppApp: App {
    @State private var model = WatchModel()

    init() {
        Scoped.registerFonts()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .tint(Scoped.amber)
                .onAppear { model.activate() }
        }
    }
}

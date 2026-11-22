import SwiftUI

@main struct MyApp: App {
    init() {
        Scoped.registerFonts()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(Scoped.amber)
                .preferredColorScheme(.dark)
        }
    }
}

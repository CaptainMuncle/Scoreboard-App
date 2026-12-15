import SwiftUI

/// "Share watch link", the same step as the coach web app's main button on Games and Record.
///
/// A live watch link plays the game straight from the coach's own computer, so it can only be
/// made there (the web app says the same when it is signed in to SCOPED Cloud). The phone records
/// to SCOPED Cloud, so this sheet says where to make the live link, sends the watch page itself,
/// and opens the coach web app.
struct WatchLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Parents and players follow along on scopedsports.com/watch.")
                    .font(SD.body(17, weight: .semibold))
                    .foregroundStyle(SD.paper)
                Text("A live link for a game comes from SCOPED Vision on your computer. Open the coach app at app.scopedsports.com there, connect your computer, and tap Share watch link. The link carries your computer's access code, so send it only to people you trust.")
                    .font(SD.body(15))
                    .foregroundStyle(SD.mutedOnInk)

                ShareLink(item: ScopedLinks.watchPage,
                          subject: Text("Watch the game"),
                          message: Text("Follow our games on SCOPED")) {
                    Label("Send the watch page", systemImage: "eye")
                }
                .buttonStyle(SDButtonStyle(.second, onInk: true))

                Spacer(minLength: 0)
            }
            .padding(SD.margin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(SD.ink)
            .safeAreaInset(edge: .top, spacing: 0) {
                SDHeader("Watch link", kicker: "scopedsports.com/watch", onInk: true) {
                    SDIconButton("Close", systemImage: "xmark", onInk: true) { dismiss() }
                }
                .background(SD.ink)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sdMainButton(onInk: true) {
                SDMainButton("Open the coach web app", systemImage: "safari", onInk: true) {
                    openURL(ScopedLinks.coachWebApp)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

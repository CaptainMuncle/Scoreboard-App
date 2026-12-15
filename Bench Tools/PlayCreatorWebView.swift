import SwiftUI
import WebKit

/// The web play creator, shown inside Bench Tools until the native play creator is built.
struct PlayCreatorWebView: UIViewRepresentable {
    var url = URL(string: "https://playcreator-five.vercel.app")!

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.isOpaque = false
        view.backgroundColor = .clear
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

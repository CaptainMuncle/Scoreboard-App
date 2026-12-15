import SwiftUI
import CoreText

/// The Seven Segment font for numbers that need letters or "/" (SegmentText draws pure digits).
enum ScopedFonts {
    static let segmentName = "SevenSegmentRegular"
    private static var registered = false

    /// Registers the bundled font once (runtime registration, no Info.plist change needed).
    static func register() {
        guard !registered else { return }
        registered = true
        let url = Bundle.main.url(forResource: "SevenSegment", withExtension: "ttf")
            ?? Bundle.main.url(forResource: "SevenSegment", withExtension: "ttf", subdirectory: "Fonts")
        #if os(iOS)
        if let url { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        #endif
    }
}

extension Font {
    /// LED-style digits for numbers ("4/5", "1.45", "12:03").
    static func seg(_ size: CGFloat) -> Font {
        ScopedFonts.register()
        return .custom(ScopedFonts.segmentName, size: size)
    }
    /// Condensed bold, for uppercase labels.
    static func cond(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight).width(.condensed)
    }
}

import SwiftUI

/// Font registration. Design guide v6 uses Inter for everything and JetBrains Mono for tiny labels
/// (see `SD.title`, `SD.score`, `SD.stat`, `SD.body`, `SD.mono` in ScopedDesign.swift).
/// The Seven Segment LED face, the condensed face and the script are gone.
enum ScopedFonts {
    /// Registers the bundled Inter and JetBrains Mono files, if any (kept for older call sites).
    static func register() {
        SD.registerFonts()
    }
}

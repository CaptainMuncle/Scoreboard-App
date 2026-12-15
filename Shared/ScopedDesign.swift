import SwiftUI
import CoreText

/// The shared SCOPED design guide ("One foundation for every app"), as code.
/// Every app (SCOPED Vision, Bench Tools, the watch) reads its colors, fonts and sizes from here,
/// so the apps look like one family while doing different jobs.
///
/// Black is for live play, games and film. White (paper) is for planning and lists.
/// Shots are orange. No pixel art.
enum SD {
    // MARK: Ink (black screens)
    static let ink = rgb(0x121110)
    static let inkRaised = rgb(0x1D1B19)
    static let inkLine = rgb(0x2E2B27)
    static let mutedOnInk = rgb(0x9C978E)

    // MARK: Paper (white screens)
    static let paper = rgb(0xF5F2EA)
    static let paperSunk = rgb(0xEAE5DA)
    static let paperLine = rgb(0xD9D3C7)
    static let card = rgb(0xFBF9F4)
    static let mutedOnPaper = rgb(0x615C55)

    // MARK: Court
    static let court = rgb(0xE6CFA3)
    static let courtPaint = rgb(0xDCC08F)
    static let lightBrown = rgb(0xC9A06C)
    static let courtLine = rgb(0xA97E52)
    static let ball = rgb(0xC66A2F)
    static let leather = rgb(0x6E4A2E)
    static let seam = rgb(0x3B2416)

    /// Shots, LIVE and REC are orange (the ball).
    static let shot = ball

    // MARK: The four playstyles
    enum Playstyle: String, CaseIterable, Identifiable {
        case fire, water, earth, air
        var id: String { rawValue }

        /// Fill for player discs, tags and bars.
        var color: Color {
            switch self {
            case .fire: SD.rgb(0xE4523F)
            case .water: SD.rgb(0x4E86E8)
            case .earth: SD.rgb(0x3AAE6E)
            case .air: SD.rgb(0xEFC03A)
            }
        }
        /// Readable text color on black.
        var textOnInk: Color {
            switch self {
            case .fire: SD.rgb(0xFF7A68)
            case .water: SD.rgb(0x86AEFF)
            case .earth: SD.rgb(0x5FD495)
            case .air: SD.rgb(0xF4CD55)
            }
        }
        /// Readable text color on white.
        var textOnPaper: Color {
            switch self {
            case .fire: SD.rgb(0xB5321F)
            case .water: SD.rgb(0x2459C2)
            case .earth: SD.rgb(0x1D7A47)
            case .air: SD.rgb(0x8A6400)
            }
        }
        var name: String {
            switch self {
            case .fire: "Fire"
            case .water: "Water"
            case .earth: "Earth"
            case .air: "Air"
            }
        }
    }

    // MARK: Sizes
    static let corner: CGFloat = 14
    static let buttonHeight: CGFloat = 52
    static let minTouch: CGFloat = 44
    static let grain = 0.09

    // MARK: Fonts
    // The guide uses Caveat Brush (headers on white), Space Grotesk (headers on black, scores,
    // buttons) and JetBrains Mono (small code-style labels like "// 2ND QTR").
    // Drop CaveatBrush-Regular.ttf, SpaceGrotesk-Bold.ttf and JetBrainsMono-Regular.ttf into
    // Shared/Fonts and they switch on by themselves. Until then the system fonts stand in.
    private static let brushName = "CaveatBrush-Regular"
    private static let groteskName = "SpaceGrotesk-Bold"
    private static let monoName = "JetBrainsMono-Regular"
    private static var registered = false
    private static var available: Set<String> = []

    static func registerFonts() {
        guard !registered else { return }
        registered = true
        #if os(iOS)
        for name in [brushName, groteskName, monoName] {
            let url = Bundle.main.url(forResource: name, withExtension: "ttf")
                ?? Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
            if let url, CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) || fontExists(name) {
                available.insert(name)
            }
        }
        #endif
    }

    private static func fontExists(_ name: String) -> Bool {
        CTFontCreateWithName(name as CFString, 12, nil).postScriptName == name
    }

    /// Hand-drawn header for white planning screens.
    static func brush(_ size: CGFloat) -> Font {
        registerFonts()
        return available.contains(brushName) ? .custom(brushName, size: size) : .system(size: size, weight: .heavy, design: .rounded)
    }
    /// Headers on black, scores and buttons.
    static func grotesk(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        registerFonts()
        return available.contains(groteskName) ? .custom(groteskName, size: size) : .system(size: size, weight: weight)
    }
    /// Small code-style labels ("// 2ND QTR").
    static func mono(_ size: CGFloat) -> Font {
        registerFonts()
        return available.contains(monoName) ? .custom(monoName, size: size) : .system(size: size, weight: .medium, design: .monospaced)
    }

    static func rgb(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}

// MARK: - Shared parts

/// "// LABEL" in mono, the guide's small code-style label.
struct SDCodeLabel: View {
    let text: String
    var onInk = true
    init(_ text: String, onInk: Bool = true) { self.text = text; self.onInk = onInk }

    var body: some View {
        Text("// " + text.uppercased())
            .font(SD.mono(12))
            .tracking(1)
            .foregroundStyle(onInk ? SD.mutedOnInk : SD.mutedOnPaper)
    }
}

/// LIVE / REC tag: an orange ball dot and the word.
struct SDLiveTag: View {
    var text = "LIVE"
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(SD.ball).frame(width: 9, height: 9)
                .overlay(Circle().stroke(SD.seam, lineWidth: 1))
            Text(text).font(SD.grotesk(12)).tracking(1.2)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(SD.inkRaised, in: Capsule())
        .foregroundStyle(.white)
    }
}

/// A player disc: playstyle color with an ink outline. Defenders are ink with a light X.
struct SDPlayerDisc: View {
    var style: SD.Playstyle?
    var label = ""
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            Circle().fill(style?.color ?? SD.ink)
            Circle().stroke(SD.ink, lineWidth: 2)
            if style == nil {
                Image(systemName: "xmark").font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(SD.paper)
            } else if !label.isEmpty {
                Text(label).font(SD.grotesk(size * 0.42)).foregroundStyle(SD.ink)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(style == nil ? "Defender" : "\(style!.name) player \(label)")
    }
}

/// The guide's 52-point button. Primary is the orange ball; secondary sits on the surface.
struct SDButtonStyle: ButtonStyle {
    var primary = true
    var onInk = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SD.grotesk(17))
            .frame(maxWidth: .infinity, minHeight: SD.buttonHeight)
            .foregroundStyle(primary ? Color.white : (onInk ? Color.white : SD.ink))
            .background(
                primary ? SD.ball : (onInk ? SD.inkRaised : SD.paperSunk),
                in: RoundedRectangle(cornerRadius: SD.corner)
            )
            .overlay(RoundedRectangle(cornerRadius: SD.corner).stroke(onInk ? SD.inkLine : SD.paperLine, lineWidth: primary ? 0 : 1))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A card on paper (planning screens) or on ink (live screens).
struct SDCard<Content: View>: View {
    var onInk = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onInk ? SD.inkRaised : SD.card, in: RoundedRectangle(cornerRadius: SD.corner))
            .overlay(RoundedRectangle(cornerRadius: SD.corner).stroke(onInk ? SD.inkLine : SD.paperLine))
    }
}

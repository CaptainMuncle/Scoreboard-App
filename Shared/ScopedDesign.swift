import SwiftUI
import CoreText

/// The shared SCOPED design guide (version 4, "One look across every app"), as code.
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
    /// v4: a brighter ball orange with dark brown seams. Never used as text on paper (use `seam`).
    static let ball = rgb(0xE8731F)
    static let leather = rgb(0x6E4A2E)
    static let seam = rgb(0x3B2416)

    /// Shots, LIVE and REC are orange (the ball).
    static let shot = ball

    // MARK: The four elements (playstyles)
    /// Fire: drives, dribbles, quick reads. Water: passes, away screens, triggers.
    /// Earth: ball screens, spacing, defense. Air: cuts, gaps, the rim. Scoring is the ball itself.
    enum Playstyle: String, CaseIterable, Identifiable, Codable {
        case fire, water, earth, air
        var id: String { rawValue }

        /// Line icon for chips and rows.
        var icon: String {
            switch self {
            case .fire: "flame.fill"
            case .water: "drop.fill"
            case .earth: "mountain.2.fill"
            case .air: "wind"
            }
        }
        /// What the element marks, in a few words.
        var plays: String {
            switch self {
            case .fire: "Drives, dribbles, quick reads"
            case .water: "Passes, away screens, triggers"
            case .earth: "Ball screens, spacing, defense"
            case .air: "Cuts, gaps, the rim"
            }
        }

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

    // MARK: Fonts (version 4)
    // Great Vibes (script): one or two words per paper screen, like "Tonight". Never numbers or on black.
    // Barlow Condensed: scores, clocks, stat tables, headers on black.
    // Inter: buttons, lists, body text. JetBrains Mono: small labels like "// 2ND QTR".
    // Drop GreatVibes-Regular.ttf, BarlowCondensed-Bold.ttf, Inter-Regular.ttf and
    // JetBrainsMono-Regular.ttf into Shared/Fonts and they switch on by themselves.
    // Until then iOS's own fonts stand in (Snell Roundhand for the script, the condensed system font).
    private static let scriptName = "GreatVibes-Regular"
    private static let condensedName = "BarlowCondensed-Bold"
    private static let bodyName = "Inter-Regular"
    private static let monoName = "JetBrainsMono-Regular"
    private static var registered = false
    private static var available: Set<String> = []

    static func registerFonts() {
        guard !registered else { return }
        registered = true
        #if os(iOS)
        for name in [scriptName, condensedName, bodyName, monoName] {
            let url = Bundle.main.url(forResource: name, withExtension: "ttf")
                ?? Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
            if let url, CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) || fontExists(name) {
                available.insert(name)
            }
        }
        #endif
    }

    private static func fontExists(_ name: String) -> Bool {
        (CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 12, nil)) as String) == name
    }

    /// Script title for calm paper screens: one or two words.
    static func script(_ size: CGFloat) -> Font {
        registerFonts()
        return available.contains(scriptName) ? .custom(scriptName, size: size) : .custom("SnellRoundhand-Bold", size: size)
    }
    /// Scores, clocks, stat tables and headers on black.
    static func condensed(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        registerFonts()
        return available.contains(condensedName) ? .custom(condensedName, size: size) : .system(size: size, weight: weight).width(.condensed)
    }
    /// Buttons, lists and body text.
    static func body(_ size: CGFloat = 16, weight: Font.Weight = .regular) -> Font {
        registerFonts()
        return available.contains(bodyName) ? .custom(bodyName, size: size) : .system(size: size, weight: weight)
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
            Text(text).font(SD.condensed(12)).tracking(1.2)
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
                Text(label).font(SD.condensed(size * 0.42)).foregroundStyle(SD.ink)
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
            .font(SD.condensed(17))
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

/// Element chip (v4, replaces the old pennant tags): a pill with the element's icon and name.
struct SDElementChip: View {
    let element: SD.Playstyle
    var onInk = false
    var selected = true

    var body: some View {
        Label(element.name, systemImage: element.icon)
            .font(SD.body(13, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .foregroundStyle(selected ? (onInk ? element.textOnInk : element.textOnPaper) : (onInk ? SD.mutedOnInk : SD.mutedOnPaper))
            .background(element.color.opacity(selected ? 0.18 : 0.06), in: Capsule())
            .overlay(Capsule().stroke(element.color.opacity(selected ? 0.7 : 0.25), lineWidth: 1))
    }
}

/// Minutes (or points) by element: one bar so a coach sees the style of a practice or game at a glance.
/// Anything without an element shows as a quiet gray part at the end.
struct SDElementBar: View {
    let amounts: [SD.Playstyle: Double]
    var unmarked: Double = 0
    var onInk = false
    var unit = "min"

    private var total: Double { amounts.values.reduce(0, +) + unmarked }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(SD.Playstyle.allCases) { element in
                        let value = amounts[element] ?? 0
                        if value > 0 {
                            Rectangle().fill(element.color)
                                .frame(width: max(4, geo.size.width * value / max(total, 1)))
                        }
                    }
                    if unmarked > 0 {
                        Rectangle().fill(onInk ? SD.inkLine : SD.paperLine)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            HStack(spacing: 10) {
                ForEach(SD.Playstyle.allCases) { element in
                    let value = amounts[element] ?? 0
                    if value > 0 {
                        Label("\(Int(value.rounded())) \(unit)", systemImage: element.icon)
                            .font(SD.mono(11))
                            .foregroundStyle(onInk ? element.textOnInk : element.textOnPaper)
                    }
                }
                if unmarked > 0 {
                    Text("\(Int(unmarked.rounded())) unmarked")
                        .font(SD.mono(11))
                        .foregroundStyle(onInk ? SD.mutedOnInk : SD.mutedOnPaper)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

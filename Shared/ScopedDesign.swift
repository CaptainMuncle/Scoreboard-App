import SwiftUI
import CoreText

/// The shared SCOPED design guide (version 6, Dec 15), as code.
/// Every app (SCOPED Vision, Bench Tools, the watch) reads its colors, fonts and sizes from here,
/// so the apps look like one family while doing different jobs.
///
/// Version 6 in short:
/// - 60/30/10 color: the ground (ink or paper) is 60, the opposite color (headers, the selected tab,
///   the one main button) is 30, the four element colors are the 10. Ball orange only for live,
///   recording and makes.
/// - One type family: Inter (800 titles, scores and clocks, 700 stats, 500 text). JetBrains Mono only
///   for tiny labels. The system font (SF) stands in until Inter is bundled.
/// - Corners 4, 8 or 14. Buttons 44 tall, the main button 52, score pads 56 to 64.
/// - Flat fills: no waves, flags, grain, textures, pixel badges or hard shadows.
enum SD {
    // MARK: Ink (black screens)
    static let ink = rgb(0x121110)
    static let inkRaised = rgb(0x1D1B19)
    /// A step above `inkRaised`: pads and raised buttons on ink.
    static let inkRaised2 = rgb(0x26231F)
    static let inkLine = rgb(0x34302B)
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
    /// v6.1 ball orange. Only for live, recording and makes. Never text on paper (use `leather`).
    static let ball = rgb(0xFF6A00)
    /// Ball orange as text or a thin mark on ink.
    static let ballOnInk = rgb(0xFF8A2B)
    static let leather = rgb(0x6E4A2E)
    static let seam = rgb(0x3B2416)

    /// Shots, LIVE and REC are orange (the ball).
    static let shot = ball

    /// End and delete: a red outline, never a red fill.
    static let endOnInk = Playstyle.fire.textOnInk
    static let endOnPaper = Playstyle.fire.textOnPaper

    // MARK: The four elements (playstyles)
    /// Fire: drives, dribbles, quick reads. Water: passes, away screens, triggers.
    /// Earth: ball screens, spacing, defense. Air: cuts, gaps, the rim. Scoring is the ball itself.
    enum Playstyle: String, CaseIterable, Identifiable, Codable {
        case fire, water, earth, air
        var id: String { rawValue }

        /// Line icon for chips and rows: a flame, a drop, a tree (v5) and a sun with a breeze (v5).
        var icon: String {
            switch self {
            case .fire: "flame.fill"
            case .water: "drop.fill"
            case .earth: "tree.fill"
            case .air: "sun.haze.fill"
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

        /// Fill for player discs, chips and bars (v6.1).
        var color: Color {
            switch self {
            case .fire: SD.rgb(0xF23B2C)
            case .water: SD.rgb(0x2F7BFF)
            case .earth: SD.rgb(0x14B862)
            case .air: SD.rgb(0xFFC414)
            }
        }
        /// Readable text color on black.
        var textOnInk: Color {
            switch self {
            case .fire: SD.rgb(0xFF6A5C)
            case .water: SD.rgb(0x78A7FF)
            case .earth: SD.rgb(0x3EE08B)
            case .air: SD.rgb(0xFFD23F)
            }
        }
        /// Readable text color on white.
        var textOnPaper: Color {
            switch self {
            case .fire: SD.rgb(0xC4261A)
            case .water: SD.rgb(0x1452D6)
            case .earth: SD.rgb(0x0C7A3F)
            case .air: SD.rgb(0x8A6000)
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

    // MARK: The app accent (the 10%)

    /// Each app owns one element color: Bench Tools (scoreboard, and its watch app) is fire.
    /// SCOPED Vision has no element and uses ball orange.
    static var appElement: Playstyle? {
        #if os(watchOS)
        return .fire
        #else
        return AppFlavor.isBench ? .fire : nil
        #endif
    }
    /// Accent fill: the active tab, the current step, switches that are on, the main button's icon.
    static var accent: Color { appElement?.color ?? ball }
    /// The accent as text or a thin line on ink.
    static var accentOnInk: Color { appElement?.textOnInk ?? ballOnInk }
    /// The accent as text or a thin line on paper (dark brown for Vision: orange is never text on paper).
    static var accentOnPaper: Color { appElement?.textOnPaper ?? leather }
    static func accentText(onInk: Bool) -> Color { onInk ? accentOnInk : accentOnPaper }

    // MARK: Sizes
    /// Corners come in three sizes only. Circles and pills are left alone.
    static let cornerSmall: CGFloat = 4
    static let cornerMedium: CGFloat = 8
    static let corner: CGFloat = 14
    /// The one main button per screen.
    static let buttonHeight: CGFloat = 52
    /// Every other button.
    static let controlHeight: CGFloat = 44
    /// Score pads on the scoreboard keep their bigger sizes.
    static let scorePad: CGFloat = 56
    static let minTouch: CGFloat = 44
    /// Side padding of every screen.
    static let margin: CGFloat = 20

    // MARK: Fonts (version 6)
    // Inter for everything: 800 titles, scores and clocks; 700 stats; 500 text; 600 buttons.
    // JetBrains Mono only for tiny labels ("// 2nd qtr").
    // To switch them on, add the Inter and JetBrains Mono .ttf (or .otf) files to the app targets'
    // resources (for example in Shared/Fonts). Until then the system font (SF) stands in.

    /// The type scale. Nothing under 11; big score numbers may go past 56.
    static let typeScale: [CGFloat] = [11, 13, 15, 17, 20, 24, 28, 34, 40, 48, 56]

    /// Snaps a size to the type scale: small sizes round up (never under 11), larger ones round down.
    static func snap(_ size: CGFloat) -> CGFloat {
        if size > 56 { return size }
        if size <= 17 { return typeScale.first(where: { $0 >= size }) ?? 11 }
        return typeScale.last(where: { $0 <= size }) ?? 17
    }

    private static let interFamily = "Inter"
    private static let monoFamily = "JetBrains Mono"
    private static var registered = false
    private static var hasInter = false
    private static var hasMono = false

    static func registerFonts() {
        guard !registered else { return }
        registered = true
        #if os(iOS)
        var urls: [URL] = []
        for ext in ["ttf", "otf"] {
            urls += Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? []
            urls += Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: "Fonts") ?? []
        }
        for url in urls {
            let name = url.deletingPathExtension().lastPathComponent
            if name.hasPrefix("Inter") || name.hasPrefix("JetBrainsMono") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        #endif
        hasInter = familyExists(interFamily)
        hasMono = familyExists(monoFamily)
    }

    private static func familyExists(_ family: String) -> Bool {
        let font = CTFontCreateWithName(family as CFString, 12, nil)
        return (CTFontCopyFamilyName(font) as String) == family
    }

    private static func inter(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        registerFonts()
        return hasInter ? Font.custom(interFamily, fixedSize: size).weight(weight) : Font.system(size: size, weight: weight)
    }

    /// Titles: Inter 800, 28 on every header.
    static func title(_ size: CGFloat = 28) -> Font { inter(snap(size), .heavy) }
    /// Scores and clocks: Inter 800. Not snapped, so big score numbers can fill the space.
    /// Add `.monospacedDigit()` so the digits don't jump.
    static func score(_ size: CGFloat) -> Font { inter(max(11, size), .heavy) }
    /// Stat numbers and stat rows: Inter 700.
    static func stat(_ size: CGFloat = 17) -> Font { inter(snap(size), .bold) }
    /// Text, lists and buttons: Inter 500 (buttons use `.semibold`).
    static func body(_ size: CGFloat = 15, weight: Font.Weight = .medium) -> Font { inter(snap(size), weight) }
    /// Tiny code-style labels only ("// 2nd qtr").
    static func mono(_ size: CGFloat = 11, weight: Font.Weight = .regular) -> Font {
        registerFonts()
        let s = snap(size)
        return hasMono ? Font.custom(monoFamily, fixedSize: s).weight(weight) : Font.system(size: s, weight: weight, design: .monospaced)
    }

    static func rgb(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}

// MARK: - Shared parts

/// "// label" in mono, the guide's small code-style label.
struct SDCodeLabel: View {
    let text: String
    var onInk = true
    init(_ text: String, onInk: Bool = true) { self.text = text; self.onInk = onInk }

    var body: some View {
        Text("// " + text.lowercased())
            .font(SD.mono(11))
            .foregroundStyle(onInk ? SD.mutedOnInk : SD.mutedOnPaper)
    }
}

/// LIVE / REC tag: ball orange with ink text and a pulsing dot.
struct SDLiveTag: View {
    var text = "LIVE"
    @State private var dim = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(SD.ink).frame(width: 7, height: 7)
                .opacity(dim ? 0.25 : 1)
                .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: dim)
            Text(text).font(SD.score(12)).tracking(0.5)
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(SD.ball, in: RoundedRectangle(cornerRadius: SD.cornerMedium))
        .foregroundStyle(SD.ink)
        .onAppear { dim = true }
        .accessibilityElement(children: .combine)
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
                Text(label).font(SD.score(size * 0.42)).foregroundStyle(SD.ink)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(style == nil ? "Defender" : "\(style!.name) player \(label)")
    }
}

/// A card on paper (planning screens) or on ink (live screens). Flat, no shadow.
struct SDCard<Content: View>: View {
    var onInk = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onInk ? SD.inkRaised : SD.card, in: RoundedRectangle(cornerRadius: SD.corner))
            .overlay(RoundedRectangle(cornerRadius: SD.corner).stroke(onInk ? Color.clear : SD.paperLine, lineWidth: 1.5))
    }
}

/// Element chip: a pill in the element's color with its icon and name in ink.
struct SDElementChip: View {
    let element: SD.Playstyle
    var onInk = false
    var selected = true

    var body: some View {
        Label(element.name, systemImage: element.icon)
            .font(SD.body(13, weight: .bold))
            .padding(.leading, 8).padding(.trailing, 10)
            .frame(minHeight: 28)
            .foregroundStyle(selected ? SD.ink : (onInk ? SD.mutedOnInk : SD.mutedOnPaper))
            .background(selected ? element.color : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.clear : (onInk ? SD.inkLine : SD.paperLine), lineWidth: 1.5))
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
                HStack(spacing: 3) {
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

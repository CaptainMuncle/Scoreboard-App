import SwiftUI
import CoreText

// Shared look for the film-first shell: scoreboard + camera viewfinder.
// Black glass, hairline borders, condensed uppercase labels, LED digits, camera corner brackets.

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
        if let url { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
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

extension Color {
    /// "#RRGGBB"
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt64(s, radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// Small uppercase condensed label ("ON THE FLOOR").
struct Eyebrow: View {
    let text: String
    var color: Color = .secondary
    init(_ text: String, color: Color = .secondary) { self.text = text; self.color = color }
    var body: some View {
        Text(text.uppercased())
            .font(.cond(12))
            .tracking(1.6)
            .foregroundStyle(color)
    }
}

/// Camera corner brackets around a panel.
struct CameraFrame: ViewModifier {
    var padding: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.panel, in: .rect(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line, lineWidth: 1))
            .overlay(Brackets().stroke(Color.white.opacity(0.75), lineWidth: 2).allowsHitTesting(false))
    }

    private struct Brackets: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            let s: CGFloat = 14
            p.move(to: CGPoint(x: r.minX, y: r.minY + s)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + s, y: r.minY))
            p.move(to: CGPoint(x: r.maxX - s, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + s))
            p.move(to: CGPoint(x: r.minX, y: r.maxY - s)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX + s, y: r.maxY))
            p.move(to: CGPoint(x: r.maxX - s, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - s))
            return p
        }
    }
}

/// A plain panel with a hairline border.
struct HairPanel: ViewModifier {
    var padding: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.panel, in: .rect(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line, lineWidth: 1))
    }
}

extension View {
    func cameraFrame(padding: CGFloat = 0) -> some View { modifier(CameraFrame(padding: padding)) }
    func hairPanel(padding: CGFloat = 12) -> some View { modifier(HairPanel(padding: padding)) }
}

/// Outlined condensed button ("PATHS", "STATS"); `on` fills it with the accent.
struct ChipButtonStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.cond(12))
            .tracking(1)
            .textCase(.uppercase)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(on ? Theme.accent : Color.clear, in: .rect(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? Theme.accent : Theme.line2, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Action color groups

/// Color groups for plays, the same list as the website (js/cats.js) and SVLens.
/// One place to change when the coach's own grouping arrives.
struct ActionCategory: Identifiable, Hashable {
    let id: String
    let name: String
    let hex: String
    let kinds: [String]
    var color: Color { Color(hex: hex) }

    static let all: [ActionCategory] = [
        ActionCategory(id: "scoring", name: "Scoring", hex: "#FF8A00", kinds: ["shot", "free_throw", "and_one"]),
        ActionCategory(id: "ball_movement", name: "Ball movement", hex: "#2EC4FF", kinds: ["pass", "handoff", "assist", "dho", "extra_pass", "post_entry", "give_and_go"]),
        ActionCategory(id: "attack", name: "Attack", hex: "#FFD23F", kinds: ["drive", "drive_and_kick", "pick_and_roll", "pick_and_pop", "get", "paint_touch", "off_rebound"]),
        ActionCategory(id: "off_ball", name: "Off ball", hex: "#3DDC84", kinds: ["cut", "ball_screen", "off_ball_screen", "pin_down", "away_screen", "stagger", "pass_and_screen_away", "back_screen", "flare_screen", "cross_screen"]),
        ActionCategory(id: "defense", name: "Defense", hex: "#9B7BFF", kinds: ["steal", "deny", "gap", "help", "contest", "def_rebound", "rebound"]),
        ActionCategory(id: "mistakes", name: "Mistakes", hex: "#FF3B30", kinds: ["turnover", "mistake", "paint_too_long", "in_front_of_ball", "cut_not_through", "fill_empty_spot", "pass_and_screen_away_missed", "drift_lift_missed", "deny_missed", "help_gap_missed"]),
    ]
    static let other = ActionCategory(id: "other", name: "Other", hex: "#8E8E93", kinds: [])

    static func of(_ kind: String) -> ActionCategory {
        all.first { $0.kinds.contains(kind) } ?? other
    }
}

/// The category key: colored squares with names.
struct CategoryKey: View {
    var body: some View {
        FlowRow(spacing: 10) {
            ForEach(ActionCategory.all) { c in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(c.color).frame(width: 8, height: 8)
                    Text(c.name.uppercased()).font(.cond(10.5)).tracking(1).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Wraps its children onto new lines like text.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(maxW, widest), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

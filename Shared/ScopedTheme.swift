import SwiftUI
import CoreText

/// Colors and type that match the SCOPED logo and a classic LED table scoreboard.
enum Scoped {
    static let background = Color(red: 0.063, green: 0.067, blue: 0.063)
    static let panel = Color(red: 0.02, green: 0.02, blue: 0.02)
    static let bezel = Color(red: 0.11, green: 0.11, blue: 0.115)
    static let surface = Color(red: 0.10, green: 0.105, blue: 0.10)
    static let amber = Color(red: 1.0, green: 0.70, blue: 0.0)
    static let led = Color(red: 1.0, green: 0.30, blue: 0.08)
    static let foulGreen = Color(red: 0.70, green: 0.90, blue: 0.18)
    static let go = Color(red: 0.20, green: 0.80, blue: 0.35)
    static let stop = Color(red: 0.95, green: 0.22, blue: 0.18)

    /// Opacity of the unlit "ghost" segments behind each digit, like the logo's dim segments.
    static let ghostOpacity = 0.13

    static let segmentFontName = "SevenSegmentRegular"

    /// Registers the bundled Seven Segment font for this process. Safe to call more than once.
    static func registerFonts() {
        let url = Bundle.main.url(forResource: "SevenSegment", withExtension: "ttf")
            ?? Bundle.main.url(forResource: "SevenSegment", withExtension: "ttf", subdirectory: "Fonts")
        guard let url else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    // MARK: Formatting

    /// "MM:SS" at a minute or more, "SS.t" (tenths) in the final minute, like a real scoreboard.
    static func clockText(_ seconds: TimeInterval) -> String {
        if seconds >= 60 {
            let whole = Int(seconds.rounded(.up))
            return String(format: "%02d:%02d", whole / 60, whole % 60)
        }
        let tenths = Int((seconds * 10).rounded(.down))
        return String(format: "%02d.%d", tenths / 10, tenths % 10)
    }

    /// Right-aligns a number in a fixed count of digit cells (blank cells show as ghost 8s).
    static func digits(_ value: Int, width: Int = 2) -> String {
        let text = String(value)
        return String(repeating: " ", count: max(0, width - text.count)) + text
    }
}

extension Font {
    static func segment(_ size: CGFloat) -> Font {
        .custom(Scoped.segmentFontName, fixedSize: size)
    }
}

/// Seven-segment digits with dim unlit segments behind each lit digit.
/// Supports digits, spaces (an unlit cell), ":" and ".".
///
/// The unlit and lit layers are drawn separately so the glow is one shadow for the whole
/// number, and the result is flattened into a single GPU-rendered layer. This keeps
/// clocks cheap to redraw many times per second.
struct SegmentText: View {
    let text: String
    var color: Color = Scoped.amber
    var size: CGFloat
    var glow = true

    var body: some View {
        ZStack {
            cells(lit: false)
            cells(lit: true)
                .shadow(color: glow ? color.opacity(0.55) : .clear, radius: size * 0.06)
        }
        .padding(size * 0.1)
        .drawingGroup()
        .padding(-size * 0.1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.trimmingCharacters(in: .whitespaces))
    }

    private func cells(lit: Bool) -> some View {
        HStack(spacing: size * 0.05) {
            // Cells are positional, so the character offset is the right identity here.
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                cell(for: character, lit: lit)
            }
        }
    }

    @ViewBuilder
    private func cell(for character: Character, lit: Bool) -> some View {
        switch character {
        case ":":
            VStack(spacing: size * 0.22) {
                dot(visible: lit)
                dot(visible: lit)
            }
            .padding(.horizontal, size * 0.04)
        case ".":
            dot(visible: lit)
                .frame(maxHeight: size * 0.72, alignment: .bottom)
        default:
            // The hidden "8" keeps every cell the same width so narrow digits like "1" line up.
            ZStack(alignment: .trailing) {
                Text("8").hidden()
                if !lit {
                    Text("8").foregroundStyle(color.opacity(Scoped.ghostOpacity))
                } else if character != " " {
                    Text(String(character)).foregroundStyle(color)
                }
            }
            .font(.segment(size))
        }
    }

    private func dot(visible: Bool) -> some View {
        Circle()
            .fill(visible ? color : .clear)
            .frame(width: size * 0.11, height: size * 0.11)
    }
}

/// Redraws a running clock only when its displayed value can change: once per second
/// above one minute, every tenth in the final minute, and not at all while stopped.
nonisolated struct ClockSchedule: TimelineSchedule {
    let clock: GameClock

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        let clock = clock
        var next: Date? = startDate
        return AnyIterator {
            guard let current = next else { return nil }
            let remaining = clock.remaining(at: current)
            if !clock.isRunning || remaining <= 0 {
                next = nil
            } else if remaining > 60 {
                // Display rounds up to whole seconds, so wake just after the next boundary.
                let untilBoundary = remaining - remaining.rounded(.down)
                next = current.addingTimeInterval((untilBoundary == 0 ? 1 : untilBoundary) + 0.005)
            } else {
                next = current.addingTimeInterval(mode == .lowFrequency ? 1 : 0.1)
            }
            return current
        }
    }
}

/// The SCOPED basketball mark drawn as a shape so it scales cleanly anywhere (watch included).
struct ScopedBallMark: View {
    var color: Color = Scoped.amber

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let line = w * 0.07
            ZStack {
                Ellipse().stroke(color, lineWidth: line)
                Path { p in
                    // Center seam and the "+" in the middle.
                    p.move(to: CGPoint(x: 0, y: h / 2))
                    p.addLine(to: CGPoint(x: w * 0.36, y: h / 2))
                    p.move(to: CGPoint(x: w * 0.64, y: h / 2))
                    p.addLine(to: CGPoint(x: w, y: h / 2))
                    p.move(to: CGPoint(x: w * 0.5, y: h * 0.38))
                    p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.62))
                    p.move(to: CGPoint(x: w * 0.42, y: h / 2))
                    p.addLine(to: CGPoint(x: w * 0.58, y: h / 2))
                    // Angled side seams.
                    for side in [CGFloat(1), -1] {
                        let x0 = w / 2 + side * w * 0.20
                        let x1 = w / 2 + side * w * 0.36
                        p.move(to: CGPoint(x: x0, y: h * 0.07))
                        p.addLine(to: CGPoint(x: x1, y: h * 0.30))
                        p.addLine(to: CGPoint(x: x1, y: h * 0.70))
                        p.addLine(to: CGPoint(x: x0, y: h * 0.93))
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: line, lineJoin: .miter))
            }
            .clipShape(Ellipse())
            .overlay(Ellipse().stroke(color, lineWidth: line))
        }
        .aspectRatio(1.1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

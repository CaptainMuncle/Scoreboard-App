import SwiftUI

/// Colors and LED digits for the live (black) screens. These now come from the shared
/// design guide in ScopedDesign.swift (ink, the four playstyles, the orange ball), so every
/// screen that already uses Theme picks up the new look without being rewritten.
enum Theme {
    static let background = SD.ink                                  // was pure black
    static let panel = SD.rgb(0x181715)
    static let surface = SD.inkRaised
    /// Hairline borders.
    static let line = Color.white.opacity(0.09)
    static let line2 = Color.white.opacity(0.16)

    /// Game clock and main accent.
    static let clock = Color(red: 1.0, green: 0.478, blue: 0.102)     // #ff7a1a LED orange
    /// Buttons, tints and highlights: the orange ball from the guide.
    static var accent: Color { SD.ball }
    /// Recording dot.
    static let rec = Color(red: 1.0, green: 0.231, blue: 0.188)
    static let home = Color.white
    static let away = SD.Playstyle.water.textOnInk                  // was #3d9bff
    /// Timeouts, warnings and other secondary highlights.
    static let amber = SD.Playstyle.air.textOnInk                    // was #ffb300
    static let go = SD.Playstyle.earth.textOnInk                     // good, was #2fd06b
    static let stop = SD.Playstyle.fire.textOnInk                    // bad, was #ff453a

    static func color(for side: TeamSide) -> Color {
        side == .home ? home : away
    }

    /// Opacity of the unlit "ghost" segments behind each digit. Kept faint so they barely show.
    static let ghostOpacity = 0.07

    // MARK: Formatting

    /// "M:SS" (3 digits) at a minute or more, "SS.t" with tenths in the final minute.
    /// Ten minutes or more needs a fourth digit ("10:00").
    static func clockText(_ seconds: TimeInterval) -> String {
        if seconds >= 60 {
            let whole = Int(seconds.rounded(.up))
            return String(format: "%d:%02d", whole / 60, whole % 60)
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

/// Seven-segment LED digits drawn as shapes (no custom font), with faint unlit segments
/// behind each digit like a real scoreboard. Supports digits, spaces (an unlit cell), ":" and ".".
struct SegmentText: View {
    let text: String
    var color: Color = Theme.clock
    /// Roughly the point size of a matching text font; the digit is 0.72 × this tall.
    var size: CGFloat
    var glow = true

    private var digitHeight: CGFloat { size * 0.72 }
    private var digitWidth: CGFloat { digitHeight * 0.56 }

    var body: some View {
        HStack(spacing: digitHeight * 0.1) {
            // Cells are positional, so the character offset is the right identity here.
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                cell(for: character)
            }
        }
        .shadow(color: glow ? color.opacity(0.3) : .clear, radius: digitHeight * 0.025)
        .drawingGroup()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.trimmingCharacters(in: .whitespaces))
    }

    @ViewBuilder
    private func cell(for character: Character) -> some View {
        switch character {
        case ":":
            VStack(spacing: digitHeight * 0.26) {
                dot
                dot
            }
            .frame(height: digitHeight)
        case ".":
            dot
                .frame(height: digitHeight, alignment: .bottom)
        default:
            ZStack {
                SegmentShape(segments: SegmentShape.all)
                    .fill(color.opacity(Theme.ghostOpacity))
                if let lit = SegmentShape.segments(for: character) {
                    SegmentShape(segments: lit)
                        .fill(color)
                }
            }
            .frame(width: digitWidth, height: digitHeight)
        }
    }

    private var dot: some View {
        Circle()
            .fill(color)
            .frame(width: digitHeight * 0.13, height: digitHeight * 0.13)
    }
}

/// The seven bevelled bars of an LED digit. Segments are numbered a–g as 0–6:
/// a top, b top-right, c bottom-right, d bottom, e bottom-left, f top-left, g middle.
struct SegmentShape: Shape {
    let segments: Set<Int>

    static let all: Set<Int> = [0, 1, 2, 3, 4, 5, 6]

    static func segments(for character: Character) -> Set<Int>? {
        switch character {
        case "0": [0, 1, 2, 3, 4, 5]
        case "1": [1, 2]
        case "2": [0, 1, 6, 4, 3]
        case "3": [0, 1, 6, 2, 3]
        case "4": [5, 6, 1, 2]
        case "5": [0, 5, 6, 2, 3]
        case "6": [0, 5, 6, 4, 2, 3]
        case "7": [0, 1, 2]
        case "8": all
        case "9": [0, 1, 2, 3, 5, 6]
        case "-": [6]
        default: nil
        }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let t = w * 0.2          // bar thickness
        let half = t / 2
        let gap = t * 0.14       // space between neighbouring bars
        var path = Path()

        func horizontal(_ y: CGFloat) {
            let x1 = rect.minX + half + gap, x2 = rect.maxX - half - gap
            let y = rect.minY + y
            path.addLines([
                CGPoint(x: x1, y: y), CGPoint(x: x1 + half, y: y - half),
                CGPoint(x: x2 - half, y: y - half), CGPoint(x: x2, y: y),
                CGPoint(x: x2 - half, y: y + half), CGPoint(x: x1 + half, y: y + half),
            ])
            path.closeSubpath()
        }

        func vertical(_ x: CGFloat, from top: CGFloat, to bottom: CGFloat) {
            let x = rect.minX + x
            let y1 = rect.minY + top + gap, y2 = rect.minY + bottom - gap
            path.addLines([
                CGPoint(x: x, y: y1), CGPoint(x: x + half, y: y1 + half),
                CGPoint(x: x + half, y: y2 - half), CGPoint(x: x, y: y2),
                CGPoint(x: x - half, y: y2 - half), CGPoint(x: x - half, y: y1 + half),
            ])
            path.closeSubpath()
        }

        if segments.contains(0) { horizontal(half) }
        if segments.contains(1) { vertical(w - half, from: half, to: h / 2) }
        if segments.contains(2) { vertical(w - half, from: h / 2, to: h - half) }
        if segments.contains(3) { horizontal(h - half) }
        if segments.contains(4) { vertical(half, from: h / 2, to: h - half) }
        if segments.contains(5) { vertical(half, from: half, to: h / 2) }
        if segments.contains(6) { horizontal(h / 2) }
        return path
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

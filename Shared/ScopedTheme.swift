import SwiftUI

/// Colors and score digits for the live (black) screens. These come from the shared design guide
/// in ScopedDesign.swift (v6: ink, the four elements, the app accent, ball orange only for live),
/// so every screen that already uses Theme picks up the new look without being rewritten.
enum Theme {
    static let background = SD.ink
    static let panel = SD.inkRaised
    static let surface = SD.inkRaised2
    /// Hairline borders.
    static let line = SD.inkLine
    static let line2 = SD.mutedOnInk.opacity(0.45)

    /// The app accent on ink (Bench Tools: fire, SCOPED Vision: ball orange): the current step,
    /// switches that are on, progress. Scores and clocks themselves use `score`.
    static var clock: Color { SD.accentOnInk }
    /// Scores and clocks: the opposite of the ground (paper on ink).
    static let score = SD.paper
    /// Buttons, tints and highlights: the app accent.
    static var accent: Color { SD.accent }
    /// Recording dot: the ball.
    static let rec = SD.ball
    static let home = SD.paper
    static let away = SD.Playstyle.water.textOnInk
    /// Timeouts, warnings and other secondary highlights.
    static let amber = SD.Playstyle.air.textOnInk
    static let go = SD.Playstyle.earth.textOnInk                     // good
    static let stop = SD.Playstyle.fire.textOnInk                    // bad, end

    static func color(for side: TeamSide) -> Color {
        side == .home ? home : away
    }

    /// Opacity of an unlit mark (a used timeout dot, a possession arrow that points the other way).
    static let ghostOpacity = 0.12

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

    /// Right-aligns a number in a fixed count of digit cells.
    static func digits(_ value: Int, width: Int = 2) -> String {
        let text = String(value)
        return String(repeating: " ", count: max(0, width - text.count)) + text
    }
}

/// Score and clock digits. v6 draws them in Inter 800 with even-width digits (the LED segment
/// face is gone). Leading spaces from `Theme.digits` keep the number right-aligned in its cells.
/// `size` is roughly the point size of a matching text font.
struct SegmentText: View {
    let text: String
    var color: Color = Theme.score
    var size: CGFloat
    /// Kept for older call sites; v6 has no glow.
    var glow = false

    var body: some View {
        Text(text.trimmingCharacters(in: .whitespaces))
            .font(SD.score(size))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .accessibilityLabel(text.trimmingCharacters(in: .whitespaces))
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

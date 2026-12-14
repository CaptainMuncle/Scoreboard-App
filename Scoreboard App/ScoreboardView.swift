import SwiftUI

/// A table scoreboard laid out on a 150 × 100 unit grid that scales to fill any space:
/// red clock on top, fouls in the corners, white home and blue away scores below.
///
/// Pass `onCommand` to make it a live controller (the phone preview): tap the clock to
/// start/stop, tap a score to add 1, tap fouls to add one, tap the period to advance.
/// Long-press any of them for more options. Without it, it's display-only (the iPad).
struct ScoreboardView: View {
    let state: GameState
    var onCommand: ((ScoreCommand) -> Void)?

    @State private var flashingSide: TeamSide?

    private var isInteractive: Bool { onCommand != nil }

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width / 150, geo.size.height / 100)
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    fouls(.home, u)
                    Spacer(minLength: 0)
                    clock(u)
                    Spacer(minLength: 0)
                    fouls(.guest, u)
                }
                .frame(height: 42 * u)

                HStack(spacing: 0) {
                    teamName(.home, u)
                    centerLabel(u)
                    teamName(.guest, u)
                }
                .frame(height: 13 * u)

                HStack(alignment: .center, spacing: 0) {
                    score(.home, u)
                    possession(u)
                    score(.guest, u)
                }
                .frame(height: 39 * u)

                bottomStrip(u)
                    .frame(height: 6 * u)
            }
            .frame(width: 150 * u, height: 100 * u)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.background)
        .onChange(of: state.scoreFlash) { _, flash in
            guard let flash else { return }
            withAnimation(.spring(duration: 0.25)) { flashingSide = flash.side }
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeOut(duration: 0.4)) { flashingSide = nil }
            }
        }
    }

    // MARK: Clock

    private func clock(_ u: CGFloat) -> some View {
        TimelineView(ClockSchedule(clock: state.clock)) { context in
            let text = Theme.clockText(state.clock.remaining(at: context.date))
            // A fourth digit ("10:00") needs a slightly smaller clock to fit.
            let digitCount = text.filter(\.isNumber).count
            SegmentText(text: text, color: Theme.clock, size: (digitCount > 3 ? 44 : 54) * u)
                .frame(maxHeight: .infinity)
        }
        .padding(.top, 2 * u)
        .tappable(isInteractive, label: state.clock.isRunning ? "Stop clock" : "Start clock") {
            onCommand?(.toggleClock)
        }
        .longPressMenu(isInteractive) {
            Button("Reset to Period Length", systemImage: "arrow.counterclockwise") {
                onCommand?(.setClock(state.settings.periodSeconds))
            }
            Button("Add 1 Minute", systemImage: "plus") { onCommand?(.adjustClock(60)) }
            Button("Subtract 1 Minute", systemImage: "minus") { onCommand?(.adjustClock(-60)) }
            Button("Add 10 Seconds", systemImage: "plus") { onCommand?(.adjustClock(10)) }
            Button("Subtract 10 Seconds", systemImage: "minus") { onCommand?(.adjustClock(-10)) }
            Button("Sound Horn", systemImage: "megaphone") { onCommand?(.horn) }
        }
    }

    // MARK: Fouls

    private func fouls(_ side: TeamSide, _ u: CGFloat) -> some View {
        let value = state[side].fouls
        let showFouls = state.settings.showFouls
        let stat = state.settings.sideStat
        return VStack(spacing: 1.5 * u) {
            label(stat.label, size: 7 * u)
            SegmentText(text: Theme.digits(value, width: value > 9 ? 2 : 1), color: Theme.color(for: side), size: 22 * u)
            Text("BONUS")
                .font(.system(size: 4.5 * u, weight: .heavy))
                .fontWidth(.condensed)
                .foregroundStyle(state.inBonus(side) ? Theme.clock : .clear)
        }
        .frame(width: 30 * u)
        .padding(.top, 3 * u)
        .opacity(showFouls ? 1 : 0)
        .tappable(isInteractive && showFouls, label: "\(state[side].name) \(stat.title) \(value). Add one") {
            onCommand?(.foul(side, 1))
        }
        .longPressMenu(isInteractive && showFouls) {
            Button("Add 1", systemImage: "plus") { onCommand?(.foul(side, 1)) }
            Button("Subtract 1", systemImage: "minus") { onCommand?(.foul(side, -1)) }
            Menu("Track Something Else", systemImage: "arrow.triangle.2.circlepath") {
                ForEach(SideStat.allCases) { option in
                    Button(option.title) { onCommand?(.setSideStat(option)) }
                }
            }
        }
    }

    // MARK: Names & period

    private func teamName(_ side: TeamSide, _ u: CGFloat) -> some View {
        Text(state[side].name)
            .font(.system(size: 9 * u, weight: .bold))
            .fontWidth(.condensed)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(width: 60 * u)
    }

    @ViewBuilder
    private func centerLabel(_ u: CGFloat) -> some View {
        Group {
            if state.mode == .practice {
                Text(state.drillName.isEmpty ? "PRACTICE" : state.drillName.uppercased())
            } else {
                Text(state.periodLabel)
            }
        }
        .font(.system(size: 8 * u, weight: .bold))
        .fontWidth(.condensed)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .frame(width: 30 * u)
        .tappable(isInteractive && state.mode == .game, label: "\(state.periodLabel). Next period") {
            onCommand?(.nextPeriod)
        }
        .longPressMenu(isInteractive && state.mode == .game) {
            Button("Next Period", systemImage: "chevron.right") { onCommand?(.nextPeriod) }
            Button("Previous Period", systemImage: "chevron.left") { onCommand?(.previousPeriod) }
        }
    }

    // MARK: Scores

    private func score(_ side: TeamSide, _ u: CGFloat) -> some View {
        let value = state[side].score
        let flashing = flashingSide == side
        // Three digits only when needed, shrunk so they still fit the half.
        let wide = value > 99
        return SegmentText(text: Theme.digits(value, width: wide ? 3 : 2), color: Theme.color(for: side), size: (wide ? 40 : 52) * u)
            .scaleEffect(flashing ? 1.06 : 1)
            .brightness(flashing ? 0.2 : 0)
            .frame(width: 60 * u)
            .tappable(isInteractive, label: "\(state[side].name) \(value). Add 1 point") {
                onCommand?(.points(side, 1))
            }
            .longPressMenu(isInteractive) {
                Button("Add 2 Points", systemImage: "plus") { onCommand?(.points(side, 2)) }
                Button("Add 3 Points", systemImage: "plus") { onCommand?(.points(side, 3)) }
                Button("Subtract 1 Point", systemImage: "minus") { onCommand?(.points(side, -1)) }
                Button("Call Timeout", systemImage: "hand.raised") { onCommand?(.timeout(side)) }
            }
    }

    @ViewBuilder
    private func possession(_ u: CGFloat) -> some View {
        let show = state.settings.showPossession && state.mode == .game
        HStack(spacing: 5 * u) {
            arrow(.home, u)
            arrow(.guest, u)
        }
        .frame(width: 30 * u)
        .opacity(show ? 1 : 0)
        .tappable(isInteractive && show, label: "Possession arrow. Switch") {
            onCommand?(.togglePossession)
        }
    }

    private func arrow(_ side: TeamSide, _ u: CGFloat) -> some View {
        let lit = state.possession == side
        return Triangle(pointsLeft: side == .home)
            .fill(lit ? Theme.clock : Theme.clock.opacity(Theme.ghostOpacity))
            .frame(width: 5 * u, height: 6 * u)
    }

    // MARK: Bottom strip

    /// Timeouts left on each side; timeout countdown, coach message or top scorer in the middle.
    private func bottomStrip(_ u: CGFloat) -> some View {
        HStack(spacing: 0) {
            timeouts(.home, u)
            Group {
                if let timeout = state.timeout {
                    TimelineView(.periodic(from: .now, by: 0.25)) { context in
                        let left = max(0, Int(timeout.endsAt.timeIntervalSince(context.date).rounded(.up)))
                        stripText("TIMEOUT \(state[timeout.side].name.uppercased()) · \(left)", color: Theme.amber, u)
                    }
                } else if !state.message.isEmpty {
                    stripText(state.message.uppercased(), color: Theme.amber, u)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity)
            timeouts(.guest, u)
        }
    }

    private func timeouts(_ side: TeamSide, _ u: CGFloat) -> some View {
        let show = state.settings.showTimeouts
        return HStack(spacing: 1.5 * u) {
            ForEach(0..<state.settings.timeoutsPerGame, id: \.self) { index in
                Circle()
                    .fill(index < state[side].timeoutsLeft ? Theme.color(for: side) : Theme.color(for: side).opacity(Theme.ghostOpacity * 2))
                    .frame(width: 2.4 * u, height: 2.4 * u)
            }
        }
        .frame(width: 30 * u)
        .opacity(show ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(show ? "\(state[side].name) timeouts left \(state[side].timeoutsLeft)" : "")
    }

    private func stripText(_ text: String, color: Color, _ u: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 5 * u, weight: .bold))
            .fontWidth(.condensed)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }

    private func label(_ text: String, size: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .fontWidth(.condensed)
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
    }
}

private extension View {
    /// Adds a long-press menu of extra options when the board is interactive.
    @ViewBuilder
    func longPressMenu<Items: View>(_ enabled: Bool, @ViewBuilder items: () -> Items) -> some View {
        if enabled {
            contextMenu(menuItems: items)
        } else {
            self
        }
    }

    /// Makes a scoreboard element a tap shortcut when the board is interactive.
    @ViewBuilder
    func tappable(_ enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        if enabled {
            self
                .contentShape(.rect)
                .onTapGesture(perform: action)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default) { action() }
        } else {
            self
        }
    }
}

/// Solid arrow used for the possession indicator.
struct Triangle: Shape {
    var pointsLeft: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if pointsLeft {
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

#Preview {
    var state = GameState()
    state.home.score = 28
    state.guest.score = 16
    state.home.fouls = 4
    state.guest.fouls = 7
    state.period = 3
    state.possession = .guest
    state.clock = GameClock(remaining: 7 * 60 + 30)
    return ScoreboardView(state: state)
}

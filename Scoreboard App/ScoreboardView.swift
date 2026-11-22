import SwiftUI

/// A tournament-style LED table scoreboard. Laid out on a 160 × 100 unit grid
/// that scales to any size, from the phone preview to a full-screen iPad.
struct ScoreboardView: View {
    let state: GameState

    @State private var flashingSide: TeamSide?

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width / 160, geo.size.height / 100)
            ZStack {
                RoundedRectangle(cornerRadius: 9 * u)
                    .fill(LinearGradient(colors: [Scoped.bezel, Color.black], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 9 * u).stroke(Color.white.opacity(0.08), lineWidth: 0.6 * u))
                VStack(spacing: 0) {
                    face(u)
                        .padding(.horizontal, 3 * u)
                        .padding(.top, 3 * u)
                    brandBadge(u)
                        .frame(height: 5 * u)
                }
            }
            .frame(width: 160 * u, height: 100 * u)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1.6, contentMode: .fit)
        .onChange(of: state.scoreFlash) { _, flash in
            guard let flash else { return }
            withAnimation(.spring(duration: 0.25)) { flashingSide = flash.side }
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeOut(duration: 0.4)) { flashingSide = nil }
            }
        }
    }

    // MARK: Face

    private func face(_ u: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                bonus(.home, u)
                Spacer(minLength: 0)
                clock(u)
                Spacer(minLength: 0)
                bonus(.guest, u)
            }
            .frame(height: 34 * u)

            HStack(alignment: .center) {
                teamName(state.home.name, u)
                Spacer(minLength: 0)
                centerBlock(u)
                Spacer(minLength: 0)
                teamName(state.guest.name, u)
            }
            .frame(height: 15 * u)

            HStack(alignment: .center, spacing: 2 * u) {
                score(.home, u)
                if state.settings.showFouls { fouls(.home, u) }
                Spacer(minLength: 0)
                if state.settings.showFouls { fouls(.guest, u) }
                score(.guest, u)
            }
            .frame(height: 28 * u)

            HStack {
                timeouts(.home, u)
                Spacer(minLength: 0)
                timeouts(.guest, u)
            }
            .frame(height: 5 * u)

            infoStrip(u)
                .frame(height: 8 * u)
        }
        .padding(.horizontal, 5 * u)
        .padding(.vertical, 2 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6 * u).fill(Scoped.panel))
    }

    private func clock(_ u: CGFloat) -> some View {
        TimelineView(ClockSchedule(clock: state.clock)) { context in
            SegmentText(text: Scoped.clockText(state.clock.remaining(at: context.date)), color: Scoped.amber, size: 32 * u)
        }
    }

    private func bonus(_ side: TeamSide, _ u: CGFloat) -> some View {
        let lit = state.inBonus(side) && state.mode == .game
        return VStack(spacing: 1.5 * u) {
            Triangle(pointsLeft: side == .home)
                .fill(lit ? Scoped.led : Scoped.led.opacity(Scoped.ghostOpacity))
                .frame(width: 6 * u, height: 8 * u)
                .shadow(color: lit ? Scoped.led.opacity(0.7) : .clear, radius: 1.5 * u)
            label("BONUS", u)
        }
        .frame(width: 14 * u)
        .opacity(state.mode == .game ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lit ? "\(state[side].name) in the bonus" : "")
    }

    private func teamName(_ name: String, _ u: CGFloat) -> some View {
        Text(name.uppercased())
            .font(.system(size: 12 * u, weight: .black, design: .default))
            .fontWidth(.condensed)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(width: 52 * u)
    }

    @ViewBuilder
    private func centerBlock(_ u: CGFloat) -> some View {
        if state.mode == .practice {
            VStack(spacing: 1 * u) {
                label("PRACTICE", u)
                Text(state.drillName.isEmpty ? "DRILL" : state.drillName.uppercased())
                    .font(.segment(5 * u))
                    .foregroundStyle(Scoped.amber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .frame(width: 40 * u)
        } else {
            VStack(spacing: 1 * u) {
                label(state.isOvertime ? "OVERTIME" : "PERIOD", u)
                HStack(spacing: 2.2 * u) {
                    ForEach(1...max(state.settings.periodCount, 1), id: \.self) { number in
                        VStack(spacing: 0.6 * u) {
                            let lit = state.period >= number
                            Circle()
                                .fill(lit ? Scoped.led : Scoped.led.opacity(Scoped.ghostOpacity))
                                .frame(width: 3.2 * u, height: 3.2 * u)
                                .shadow(color: lit ? Scoped.led.opacity(0.8) : .clear, radius: 1 * u)
                            Text("\(number)")
                                .font(.system(size: 3.2 * u, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                if state.settings.showPossession {
                    HStack(spacing: 6 * u) {
                        possessionArrow(.home, u)
                        possessionArrow(.guest, u)
                    }
                }
            }
            .frame(width: 40 * u)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Period \(state.period)")
        }
    }

    private func possessionArrow(_ side: TeamSide, _ u: CGFloat) -> some View {
        let lit = state.possession == side
        return Triangle(pointsLeft: side == .home)
            .fill(lit ? Scoped.amber : Scoped.amber.opacity(Scoped.ghostOpacity))
            .frame(width: 2.6 * u, height: 3 * u)
            .shadow(color: lit ? Scoped.amber.opacity(0.7) : .clear, radius: 1 * u)
    }

    private func score(_ side: TeamSide, _ u: CGFloat) -> some View {
        let value = state[side].score
        let flashing = flashingSide == side
        return SegmentText(text: Scoped.digits(value, width: value > 99 ? 3 : 2), color: Scoped.led, size: 30 * u)
            .scaleEffect(flashing ? 1.08 : 1)
            .brightness(flashing ? 0.25 : 0)
            .accessibilityLabel("\(state[side].name) \(value)")
    }

    private func fouls(_ side: TeamSide, _ u: CGFloat) -> some View {
        let value = state[side].fouls
        return VStack(spacing: 0.5 * u) {
            label("FOULS", u)
            SegmentText(text: Scoped.digits(value, width: value > 9 ? 2 : 1), color: Scoped.foulGreen, size: 15 * u)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state[side].name) fouls \(value)")
    }

    @ViewBuilder
    private func timeouts(_ side: TeamSide, _ u: CGFloat) -> some View {
        if state.settings.showTimeouts && state.mode == .game {
            HStack(spacing: 1.2 * u) {
                label("T.O.", u)
                ForEach(0..<state.settings.timeoutsPerGame, id: \.self) { index in
                    let lit = index < state[side].timeoutsLeft
                    Circle()
                        .fill(lit ? Scoped.amber : Scoped.amber.opacity(Scoped.ghostOpacity))
                        .frame(width: 2.2 * u, height: 2.2 * u)
                }
            }
            .frame(width: 48 * u)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(state[side].name) timeouts left \(state[side].timeoutsLeft)")
        }
    }

    /// Bottom message line: timeout countdown, then coach message, then top scorer.
    @ViewBuilder
    private func infoStrip(_ u: CGFloat) -> some View {
        if let timeout = state.timeout {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let left = max(0, Int(timeout.endsAt.timeIntervalSince(context.date).rounded(.up)))
                stripText("TIMEOUT \(state[timeout.side].name.uppercased())  \(left)", u)
            }
        } else if !state.message.isEmpty {
            stripText(state.message.uppercased(), u)
        } else if state.settings.showTopScorer, state.mode == .game, let top = state.topScorer {
            stripText("TOP  #\(top.number) \(top.name.uppercased())  \(top.points) PTS", u)
        } else {
            Color.clear
        }
    }

    private func stripText(_ text: String, _ u: CGFloat) -> some View {
        Text(text)
            .font(.segment(6.5 * u))
            .foregroundStyle(Scoped.amber)
            .shadow(color: Scoped.amber.opacity(0.5), radius: 0.8 * u)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(maxWidth: .infinity)
    }

    private func label(_ text: String, _ u: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 3.6 * u, weight: .heavy))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
    }

    private func brandBadge(_ u: CGFloat) -> some View {
        HStack(spacing: 1.2 * u) {
            ScopedBallMark(color: Scoped.amber.opacity(0.7))
                .frame(height: 2.8 * u)
            Text("SCOPED")
                .font(.segment(3.2 * u))
                .foregroundStyle(Scoped.amber.opacity(0.7))
        }
        .accessibilityHidden(true)
    }
}

/// Solid arrow used for the bonus and possession indicators.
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
    state.clock = GameClock(remaining: 9 * 60 + 30)
    return ScoreboardView(state: state)
        .padding()
        .background(Scoped.background)
        .onAppear { Scoped.registerFonts() }
}

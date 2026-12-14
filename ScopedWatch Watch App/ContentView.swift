import SwiftUI

/// The simplest possible wrist remote: a huge clock and two huge scores.
/// Tap the clock (or double-tap fingers) to start/stop. Tap a score for +1,
/// swipe down on it for −1. Swipe left for the side stat and timeouts.
struct ContentView: View {
    let model: WatchModel

    var body: some View {
        TabView {
            ScorePage(model: model)
            TimeoutPage(model: model)
        }
        .tabViewStyle(.page)
        .background(Color.black)
    }
}

private struct ScorePage: View {
    let model: WatchModel
    private var state: GameState { model.state }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            VStack(spacing: 4) {
                Button {
                    model.send(.toggleClock)
                } label: {
                    TimelineView(ClockSchedule(clock: state.clock)) { context in
                        let text = Theme.clockText(state.clock.remaining(at: context.date))
                        // Fill the width: "8:00" is about 2.1 digit-heights wide, "10:00" about 2.8.
                        let digits = text.filter(\.isNumber).count
                        SegmentText(text: text, color: Theme.clock, size: width / (digits > 3 ? 2.9 : 2.2) / 0.72, glow: false)
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(state.clock.isRunning ? 1 : 0.55)
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction)
                .accessibilityLabel(state.clock.isRunning ? "Stop clock" : "Start clock")

                HStack(spacing: 0) {
                    ScoreZone(model: model, side: .home, width: width / 2)
                    ScoreZone(model: model, side: .guest, width: width / 2)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

/// One team's half of the screen: tap for +1, swipe down for −1.
private struct ScoreZone: View {
    let model: WatchModel
    let side: TeamSide
    let width: CGFloat

    var body: some View {
        let score = model.state[side].score
        SegmentText(text: Theme.digits(score, width: score > 99 ? 3 : 2),
                    color: Theme.color(for: side),
                    size: width / (score > 99 ? 1.9 : 1.3) / 0.72 * 0.9,
                    glow: false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture { model.send(.points(side, 1)) }
            .gesture(
                DragGesture(minimumDistance: 15)
                    .onEnded { value in
                        if value.translation.height > 25, abs(value.translation.height) > abs(value.translation.width) {
                            model.send(.points(side, -1))
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(model.state[side].name) \(score)")
            .accessibilityHint("Tap to add a point. Swipe down to take one away.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.send(.points(side, 1)) }
            .accessibilityAction(named: "Subtract one point") { model.send(.points(side, -1)) }
    }
}

/// Second page: the side stat (tap +1, swipe down −1) and a timeout for each team.
private struct TimeoutPage: View {
    let model: WatchModel

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                statTile(.home)
                statTile(.guest)
            }
            GridRow {
                timeoutButton(.home)
                timeoutButton(.guest)
            }
        }
        .padding(.horizontal, 4)
    }

    private func statTile(_ side: TeamSide) -> some View {
        let value = model.state[side].fouls
        let stat = model.state.settings.sideStat
        let color = Theme.color(for: side)
        return VStack(spacing: 0) {
            Text(stat.label)
                .font(.system(size: 13, weight: .heavy))
            Text("\(value)")
                .font(.system(size: 34, weight: .bold).monospacedDigit())
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(color.opacity(0.18), in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .onTapGesture { model.send(.foul(side, 1)) }
        .gesture(
            DragGesture(minimumDistance: 15)
                .onEnded { value in
                    if value.translation.height > 25, abs(value.translation.height) > abs(value.translation.width) {
                        model.send(.foul(side, -1))
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.state[side].name) \(stat.title) \(value)")
        .accessibilityHint("Tap to add one. Swipe down to take one away.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.send(.foul(side, 1)) }
        .accessibilityAction(named: "Subtract one") { model.send(.foul(side, -1)) }
    }

    private func timeoutButton(_ side: TeamSide) -> some View {
        let left = model.state[side].timeoutsLeft
        let ink = side == .home ? Color.black : Color.white
        return Button {
            model.send(.timeout(side))
        } label: {
            VStack(spacing: 4) {
                Text("T.O.")
                    .font(.system(size: 18, weight: .heavy))
                HStack(spacing: 5) {
                    ForEach(0..<max(model.state.settings.timeoutsPerGame, 1), id: \.self) { index in
                        Circle()
                            .fill(index < left ? ink : ink.opacity(0.25))
                            .frame(width: 7, height: 7)
                    }
                }
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.color(for: side))
        .disabled(left == 0)
        .accessibilityLabel("\(model.state[side].name) timeout, \(left) left")
    }
}

#Preview {
    ContentView(model: WatchModel())
}

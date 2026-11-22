import SwiftUI

/// Wrist controls. Double-tap (finger pinch) starts and stops the clock,
/// so the coach never has to look down to pause the game.
struct ContentView: View {
    let model: WatchModel

    var body: some View {
        NavigationStack {
            TabView {
                ScorePage(model: model)
                MorePage(model: model)
            }
            .tabViewStyle(.verticalPage)
            .background(Color.black)
        }
    }
}

private struct ScorePage: View {
    let model: WatchModel
    private var state: GameState { model.state }

    var body: some View {
        VStack(spacing: 4) {
            Button {
                model.send(.toggleClock)
            } label: {
                TimelineView(ClockSchedule(clock: state.clock)) { context in
                    SegmentText(text: Scoped.clockText(state.clock.remaining(at: context.date)), size: 34)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(state.clock.isRunning ? Scoped.go : Scoped.stop, lineWidth: 2)
                )
            }
            .buttonStyle(.plain)
            .handGestureShortcut(.primaryAction)
            .accessibilityLabel(state.clock.isRunning ? "Stop clock" : "Start clock")

            HStack(alignment: .top, spacing: 6) {
                TeamColumn(model: model, side: .home)
                TeamColumn(model: model, side: .guest)
            }
        }
        .padding(.horizontal, 4)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Undo", systemImage: "arrow.uturn.backward") { model.send(.undo) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Image(systemName: model.isReachable ? "iphone" : "iphone.slash")
                    .foregroundStyle(model.isReachable ? Scoped.go : Scoped.stop)
                    .accessibilityLabel(model.isReachable ? "iPhone connected" : "iPhone not reachable")
            }
        }
    }
}

private struct TeamColumn: View {
    let model: WatchModel
    let side: TeamSide

    var body: some View {
        VStack(spacing: 3) {
            Text(model.state[side].name.uppercased())
                .font(.system(size: 11, weight: .black))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            SegmentText(text: Scoped.digits(model.state[side].score), color: Scoped.led, size: 28)
            HStack(spacing: 3) {
                add(1)
                add(2)
                add(3)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func add(_ points: Int) -> some View {
        Button("+\(points)") { model.send(.points(side, points)) }
            .font(.system(size: 14, weight: .black))
            .buttonStyle(.borderedProminent)
            .tint(Scoped.led)
            .buttonBorderShape(.roundedRectangle(radius: 8))
            .accessibilityLabel("\(model.state[side].name) plus \(points)")
    }
}

private struct MorePage: View {
    let model: WatchModel
    private var state: GameState { model.state }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    foulButton(.home)
                    foulButton(.guest)
                }
                HStack(spacing: 6) {
                    timeoutButton(.home)
                    timeoutButton(.guest)
                }
                HStack(spacing: 6) {
                    Button {
                        model.send(.nextPeriod)
                    } label: {
                        VStack(spacing: 0) {
                            Text("PERIOD").font(.system(size: 10, weight: .heavy))
                            Text("\(state.period) ▸ \(state.period + 1)").font(.footnote.monospacedDigit())
                        }
                        .frame(maxWidth: .infinity)
                    }
                    Button {
                        model.send(.togglePossession)
                    } label: {
                        VStack(spacing: 0) {
                            Text("ARROW").font(.system(size: 10, weight: .heavy))
                            Text(state.possession == .home ? "◀ H" : (state.possession == .guest ? "G ▶" : "—"))
                                .font(.footnote)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                Button {
                    model.send(.horn)
                } label: {
                    Label("Horn", systemImage: "megaphone.fill")
                        .frame(maxWidth: .infinity)
                }
                .tint(Scoped.led)
                HStack(spacing: 6) {
                    Button("−1 H") { model.send(.points(.home, -1)) }
                    Button("−1 G") { model.send(.points(.guest, -1)) }
                }
                .font(.footnote)
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("More")
    }

    private func foulButton(_ side: TeamSide) -> some View {
        Button {
            model.send(.foul(side, 1))
        } label: {
            VStack(spacing: 0) {
                Text("FOUL \(side == .home ? "H" : "G")").font(.system(size: 10, weight: .heavy))
                SegmentText(text: Scoped.digits(state[side].fouls, width: state[side].fouls > 9 ? 2 : 1),
                            color: Scoped.foulGreen, size: 20)
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("\(state[side].name) foul, \(state[side].fouls) fouls")
    }

    private func timeoutButton(_ side: TeamSide) -> some View {
        Button {
            model.send(.timeout(side))
        } label: {
            VStack(spacing: 0) {
                Text("T.O. \(side == .home ? "H" : "G")").font(.system(size: 10, weight: .heavy))
                Text("\(state[side].timeoutsLeft) left").font(.caption2)
            }
            .frame(maxWidth: .infinity)
        }
        .tint(Scoped.amber)
        .accessibilityLabel("\(state[side].name) timeout, \(state[side].timeoutsLeft) left")
    }
}

#Preview {
    ContentView(model: WatchModel())
}

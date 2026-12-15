import SwiftUI

// The box score that pulls down over the scoreboard (design guide v4: one pull-down per
// screen, on a yin-yang ring of at least 44 points; pulling it brings the top half down).
// Numbers use the same LED digits as the board, so it reads like a real scoreboard.
// The ring here is a plain placeholder: swap in the design guide's own art when it lands.

/// A scoreboard with a box score that pulls down over it.
///
/// On the phone (`onCommand` set) a ring above the board pulls the box score down; tap it
/// to open or close it. On the big display (no `onCommand`) the box score shows whenever
/// the coach puts it up with "Show on big screen".
struct ScoreboardWithBoxScore: View {
    let state: GameState
    var onCommand: ((ScoreCommand) -> Void)?
    var cornerRadius: CGFloat = 0
    /// Width ÷ height of the board itself (the ring sits above it). Nil fills the space.
    var boardAspect: CGFloat?
    var outlined = false

    @State private var open = false
    @State private var boardHeight: CGFloat = 1
    @GestureState private var dragOffset: CGFloat = 0

    private var isInteractive: Bool { onCommand != nil }
    private var isOpen: Bool { isInteractive ? open : (state.boxScoreOnDisplay ?? false) }

    var body: some View {
        VStack(spacing: 4) {
            if isInteractive { handle }
            ZStack(alignment: .top) {
                ScoreboardView(state: state, onCommand: onCommand)
                panel
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
            .overlay {
                if outlined { RoundedRectangle(cornerRadius: cornerRadius).stroke(Color.white.opacity(0.12)) }
            }
            .modifier(BoardAspect(ratio: boardAspect))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { boardHeight = max(1, $0) }
        }
        .animation(.spring(duration: 0.35), value: isOpen)
    }

    /// How far the box score has come down, in points.
    private var shown: CGFloat {
        min(boardHeight, max(0, (isOpen ? boardHeight : 0) + dragOffset))
    }

    private var panel: some View {
        BoxScoreView(state: state, onCommand: onCommand)
            .frame(height: boardHeight)
            .offset(y: shown - boardHeight)
            .opacity(shown > 0.5 ? 1 : 0)
            .allowsHitTesting(isOpen)
            .gesture(pull, isEnabled: isInteractive)
    }

    private var handle: some View {
        Button {
            open.toggle()
        } label: {
            YinYangRing(turn: shown / boardHeight)
        }
        .buttonStyle(.plain)
        .gesture(pull)
        .sensoryFeedback(.selection, trigger: open)
        .accessibilityLabel(open ? "Hide box score" : "Show box score")
        .accessibilityHint("Pull down or tap")
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($dragOffset) { value, offset, _ in offset = value.translation.height }
            .onEnded { value in
                let landed = (open ? boardHeight : 0) + value.predictedEndTranslation.height
                open = landed > boardHeight / 2
            }
    }
}

/// Keeps the board at its shape when a ratio is given.
private struct BoardAspect: ViewModifier {
    let ratio: CGFloat?

    func body(content: Content) -> some View {
        if let ratio {
            content.aspectRatio(ratio, contentMode: .fit)
        } else {
            content
        }
    }
}

/// Broadcast-style box score: points by period, made baskets, the side stat, and how
/// the game has gone (lead changes, ties, biggest leads, the current run).
struct BoxScoreView: View {
    let state: GameState
    var onCommand: ((ScoreCommand) -> Void)?

    /// Regulation periods, plus every overtime that has started.
    private var periods: [Int] { Array(1...max(state.settings.periodCount, state.period)) }

    var body: some View {
        GeometryReader { geo in
            // Same idea as the board: one unit scales everything to the space.
            let u = min(geo.size.width / 150, geo.size.height / 100)
            VStack(alignment: .leading, spacing: 3 * u) {
                header(u)
                periodTable(u)
                Rectangle().fill(Theme.line).frame(height: max(1, 0.3 * u))
                statRows(u)
                flowLine(u)
            }
            .padding(.horizontal, 6 * u)
            .padding(.vertical, 4 * u)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.line2).frame(height: 1)
        }
    }

    // MARK: Header

    private func header(_ u: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("BOX SCORE")
                .font(SD.condensed(7 * u, weight: .heavy))
                .foregroundStyle(.white)
            Text(state.mode == .practice ? "PRACTICE" : state.periodLabel)
                .font(SD.mono(4.5 * u))
                .foregroundStyle(SD.mutedOnInk)
            Spacer(minLength: 0)
            if let onCommand {
                let onDisplay = state.boxScoreOnDisplay ?? false
                Button {
                    onCommand(.showBoxScore(!onDisplay))
                } label: {
                    Label(onDisplay ? "On big screen" : "Show on big screen",
                          systemImage: onDisplay ? "rectangle.inset.filled.on.rectangle" : "rectangle.on.rectangle")
                        .font(SD.body(max(11, 4.6 * u), weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: SD.minTouch)
                        .foregroundStyle(onDisplay ? SD.ink : .white)
                        .background(onDisplay ? Theme.accent : Theme.surface, in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Points by period

    private func periodTable(_ u: CGFloat) -> some View {
        let cellWidth = min(16 * u, 92 * u / CGFloat(periods.count + 1))
        return Grid(alignment: .center, horizontalSpacing: 1.5 * u, verticalSpacing: 1.5 * u) {
            GridRow {
                Color.clear.frame(width: 28 * u, height: 1)
                ForEach(periods, id: \.self) { period in
                    columnLabel(periodName(period), u).frame(width: cellWidth)
                }
                columnLabel("T", u).frame(width: cellWidth)
            }
            ForEach(TeamSide.allCases, id: \.self) { side in
                GridRow {
                    teamLabel(side, u).frame(width: 28 * u, alignment: .leading)
                    ForEach(periods, id: \.self) { period in
                        let played = period <= state.period
                        digits(played ? state[side].points(inPeriod: period) : nil, side, size: 9 * u)
                            .frame(width: cellWidth)
                    }
                    digits(state[side].score, side, size: 11 * u)
                        .frame(width: cellWidth)
                }
            }
        }
    }

    private func periodName(_ period: Int) -> String {
        if period > state.settings.periodCount {
            let overtime = period - state.settings.periodCount
            return overtime == 1 ? "OT" : "OT\(overtime)"
        }
        return "\(state.settings.periodCount == 2 ? "H" : "Q")\(period)"
    }

    // MARK: Made baskets and the side stat

    private func statRows(_ u: CGFloat) -> some View {
        let stat = state.settings.sideStat
        return Grid(alignment: .center, horizontalSpacing: 1.5 * u, verticalSpacing: 1.5 * u) {
            GridRow {
                Color.clear.frame(width: 28 * u, height: 1)
                columnLabel("FT", u)
                columnLabel("2PT", u)
                columnLabel("3PT", u)
                columnLabel(stat.label, u)
                columnLabel("TOL", u)
            }
            ForEach(TeamSide.allCases, id: \.self) { side in
                GridRow {
                    teamLabel(side, u).frame(width: 28 * u, alignment: .leading)
                    digits(state[side].made(worth: 1), side, size: 7 * u)
                    digits(state[side].made(worth: 2), side, size: 7 * u)
                    digits(state[side].made(worth: 3), side, size: 7 * u)
                    digits(state[side].fouls, side, size: 7 * u)
                    digits(state[side].timeoutsLeft, side, size: 7 * u)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: How the game has gone

    @ViewBuilder
    private func flowLine(_ u: CGFloat) -> some View {
        let flow = state.flow ?? GameFlow()
        HStack(spacing: 4 * u) {
            flowFact("LEAD CHANGES", "\(flow.leadChanges)", u)
            flowFact("TIES", "\(flow.ties)", u)
            flowFact("BIG LEAD", "\(state.home.name.uppercased()) \(flow.biggestLead(.home)) · \(state.guest.name.uppercased()) \(flow.biggestLead(.guest))", u)
            if let runSide = flow.runSide, flow.runPoints >= 4 {
                flowFact("RUN", "\(state[runSide].name.uppercased()) \(flow.runPoints)-0", u, tint: Theme.color(for: runSide))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }

    private func flowFact(_ title: String, _ value: String, _ u: CGFloat, tint: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 0.5 * u) {
            Text(title)
                .font(SD.mono(3.6 * u))
                .foregroundStyle(SD.mutedOnInk)
            Text(value)
                .font(SD.condensed(6 * u))
                .foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Pieces

    private func digits(_ value: Int?, _ side: TeamSide, size: CGFloat) -> some View {
        // A period not played yet shows as an unlit cell, like a real board.
        SegmentText(text: value.map { Theme.digits($0, width: $0 > 9 ? 2 : 1) } ?? " ",
                    color: Theme.color(for: side), size: size, glow: false)
    }

    private func columnLabel(_ text: String, _ u: CGFloat) -> some View {
        Text(text)
            .font(SD.condensed(4.8 * u, weight: .semibold))
            .foregroundStyle(SD.mutedOnInk)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    private func teamLabel(_ side: TeamSide, _ u: CGFloat) -> some View {
        Text(state[side].name.uppercased())
            .font(SD.condensed(6 * u))
            .foregroundStyle(Theme.color(for: side))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
}

/// The pull-down ring: a solid circle with a yin-yang inside (no dotted lines).
/// It turns as the box score comes down, so you can see it is the thing to pull.
struct YinYangRing: View {
    /// 0 closed, 1 fully open.
    var turn: CGFloat = 0

    var body: some View {
        ZStack {
            Circle().fill(Theme.surface)
            Circle().stroke(Theme.line2, lineWidth: 1.5)
            Circle().fill(SD.ink).frame(width: 26, height: 26)
            YinYangHalf().fill(SD.paper).frame(width: 26, height: 26)
            Circle().stroke(SD.paper, lineWidth: 1.5).frame(width: 26, height: 26)
        }
        .frame(width: SD.minTouch, height: SD.minTouch)
        .rotationEffect(.degrees(Double(turn) * 180))
        .contentShape(.circle)
    }
}

/// The light half of a yin-yang: the right half of the circle, bulging into the lower
/// left and giving way in the upper right, so the line between the halves is an S.
struct YinYangHalf: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        // Right half of the big circle, top to bottom.
        path.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        // Lower small circle, bottom to centre, bulging left.
        path.addArc(center: CGPoint(x: c.x, y: c.y + r / 2), radius: r / 2,
                    startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        // Upper small circle, centre to top, bulging right.
        path.addArc(center: CGPoint(x: c.x, y: c.y - r / 2), radius: r / 2,
                    startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        path.closeSubpath()
        return path
    }
}

#Preview {
    var state = GameState()
    for command: ScoreCommand in [.points(.home, 2), .points(.guest, 3), .points(.home, 2), .nextPeriod,
                                  .points(.guest, 2), .points(.guest, 1), .points(.home, 3), .points(.home, 2)] {
        state.apply(command)
    }
    return ScoreboardWithBoxScore(state: state, onCommand: { _ in }, cornerRadius: 18, boardAspect: 1.5, outlined: true)
        .padding()
        .background(Theme.background)
}

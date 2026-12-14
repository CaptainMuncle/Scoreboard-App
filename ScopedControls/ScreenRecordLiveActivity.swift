import ActivityKit
import SwiftUI
import WidgetKit

/// While SCOPED records the screen: a timer, how many clips have gone to SCOPED Cloud, and the score
/// and last play once the stats start coming in.
struct ScreenRecordLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScreenRecordAttributes.self) { context in
            LockScreenView(context: context)
                .padding(16)
                .activityBackgroundTint(Color(red: 0.06, green: 0.18, blue: 0.12))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("SCOPED", systemImage: "record.circle")
                        .font(.caption.bold())
                        .foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.state.stopped {
                        Text(context.attributes.startedAt, style: .timer)
                            .font(.caption.monospacedDigit())
                            .multilineTextAlignment(.trailing)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    ScoreLine(context: context).font(.title3.bold().monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(detail(context.state)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "record.circle").foregroundStyle(.red)
            } compactTrailing: {
                if let s = context.state.score, s.count == 2 {
                    Text("\(s[0])–\(s[1])").font(.caption.monospacedDigit())
                } else {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.caption.monospacedDigit())
                        .frame(maxWidth: 44)
                }
            } minimal: {
                Image(systemName: "record.circle").foregroundStyle(.red)
            }
        }
    }
}

private func detail(_ s: ScreenRecordAttributes.ContentState) -> String {
    if s.stopped { return "Recording stopped. Stats finish on SCOPED Cloud." }
    if let last = s.lastPlay { return "Last: \(last)" }
    return s.clipsSent == 0 ? "Play the game in any app." : "\(s.clipsSent) clips sent to SCOPED Cloud"
}

private struct ScoreLine: View {
    let context: ActivityViewContext<ScreenRecordAttributes>

    var body: some View {
        if let s = context.state.score, s.count == 2 {
            Text("\(context.attributes.homeName) \(s[0]) – \(s[1]) \(context.attributes.awayName)")
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            Text("Recording screen")
        }
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<ScreenRecordAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("SCOPED", systemImage: "record.circle")
                    .font(.caption.bold())
                    .foregroundStyle(context.state.stopped ? .secondary : Color.red)
                Spacer()
                if !context.state.stopped {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                }
            }
            ScoreLine(context: context).font(.title2.bold().monospacedDigit())
            Text(detail(context.state)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .foregroundStyle(.white)
    }
}

#Preview("Lock Screen", as: .content, using: ScreenRecordAttributes(startedAt: .now.addingTimeInterval(-754), homeName: "Hazen", awayName: "Stowe")) {
    ScreenRecordLiveActivity()
} contentStates: {
    ScreenRecordAttributes.ContentState(clipsSent: 3)
    ScreenRecordAttributes.ContentState(clipsSent: 41, score: [12, 9], lastPlay: "3PT ✓ #12")
}

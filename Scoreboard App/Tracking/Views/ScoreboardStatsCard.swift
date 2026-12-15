import Combine
import SwiftUI

/// Advanced stats on the Scoreboard tab: a compact team line for the game being tracked
/// (or the last one), refreshed while the game runs. Tap to open the full stats pages
/// (shot chart, box score, plays, replay).
struct ScoreboardStatsCard: View {
    @ObservedObject private var game = TrackingHub.shared.game
    @ObservedObject private var settings = TrackingHub.shared.settings
    @State private var report: GameReport?
    @State private var reportFor: String?
    @State private var showing: GameSource?
    @State private var note: String?

    /// The tracked game this card follows: the one recording now, else the last one.
    private var sessionID: String? {
        if let s = game.sessionID, !s.hasPrefix("offline-") { return s }
        return settings.lastSessionID.isEmpty ? nil : settings.lastSessionID
    }

    private var source: GameSource {
        if let sid = sessionID { return .server(id: sid, name: game.sessionName.isEmpty ? "Tracked game" : game.sessionName) }
        return .demo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { showing = source } label: {
                HStack {
                    Label(sessionID == nil ? "Game stats (example)" : "Game stats", systemImage: "chart.bar.xaxis")
                        .font(SD.body(17, weight: .semibold))
                    if game.recordingStarted != nil {
                        Text("LIVE").font(SD.body(11).bold()).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Theme.clock, in: Capsule())
                    }
                    Image(systemName: "chevron.right").font(SD.body(13).weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)

            if let r = report {
                statsGrid(r)
            } else if let live = game.live, sessionID != nil {
                Text("Tracked score \(live.score.first ?? 0)–\(live.score.count > 1 ? live.score[1] : 0). Full stats appear as the video is processed.")
                    .font(SD.body(13)).foregroundStyle(.secondary)
            } else {
                Text(note ?? "Shot chart, box score, efficiency and replay for the game you track. Tap Track Game to start.")
                    .font(SD.body(13)).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.panel, in: .rect(cornerRadius: 14))
        .sheet(item: $showing) { src in
            NavigationStack {
                GameDetailView(source: src)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { showing = nil } }
                    }
            }
        }
        // refresh every 20 s while the game is tracked (the report grows as video is processed)
        .task(id: sessionID) {
            await load()
            while !Task.isCancelled && game.recordingStarted != nil {
                try? await Task.sleep(for: .seconds(20))
                await load()
            }
        }
    }

    private func load() async {
        guard let sid = sessionID else {
            report = try? VideoLocator.demoReport()
            reportFor = "demo"
            return
        }
        guard settings.hasServer else { note = "Sign in with Apple in Tracking settings to see stats here."; return }
        do {
            report = try await game.client.report(sessionID: sid)
            reportFor = sid
            note = nil
        } catch {
            if reportFor != sid { report = nil }
            note = "Stats for the last tracked game aren't ready yet."
        }
    }

    private func statsGrid(_ r: GameReport) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 4) {
            GridRow {
                Text("").gridColumnAlignment(.leading)
                ForEach(["PTS", "FG", "3PT", "eFG", "TO", "PPP"], id: \.self) {
                    Text($0).font(SD.body(11).bold()).foregroundStyle(.secondary)
                }
            }
            ForEach([0, 1], id: \.self) { t in
                let s = r.stats(team: t)
                GridRow {
                    Text(r.teamName(t)).font(SD.body(13).bold()).lineLimit(1)
                        .foregroundStyle(t == 0 ? Theme.home : Theme.away)
                    Text("\(s.int("pts"))").bold()
                    Text("\(s.int("fgm"))/\(s.int("fga"))")
                    Text("\(s.int("tpm"))/\(s.int("tpa"))")
                    Text(StatFormat.pct(Advanced.eFG(s)))
                    Text("\(s.int("tov"))")
                    Text(StatFormat.number(Advanced.pointsPerPossession(s), digits: 2))
                }
                .font(SD.body(13).monospacedDigit())
            }
        }
    }
}

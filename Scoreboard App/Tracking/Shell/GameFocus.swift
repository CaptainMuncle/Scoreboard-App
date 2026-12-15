import SwiftUI
import Observation

/// The one game shown across Replay, Stats and Players (like the website's game bar).
@Observable
final class GameFocus {
    static let shared = GameFocus()

    private(set) var source: GameSource
    private(set) var report: GameReport?
    private(set) var summary: SessionSummary?
    private(set) var loadError: String?
    private(set) var lens: LensSummary?
    private(set) var loading = false
    private var loadedID: String?

    private init() {
        let d = UserDefaults.standard
        switch d.string(forKey: "focusKind") {
        case "server": source = .server(id: d.string(forKey: "focusID") ?? "", name: d.string(forKey: "focusName") ?? "Game")
        case "local": source = .local(id: d.string(forKey: "focusID") ?? "", name: d.string(forKey: "focusName") ?? "Game")
        default: source = .demo
        }
    }

    func select(_ s: GameSource) {
        guard s.id != source.id else { return }
        source = s
        report = nil; summary = nil; lens = nil; loadError = nil; loadedID = nil
        let d = UserDefaults.standard
        switch s {
        case .demo: d.set("demo", forKey: "focusKind")
        case .server(let id, let name): d.set("server", forKey: "focusKind"); d.set(id, forKey: "focusID"); d.set(name, forKey: "focusName")
        case .local(let id, let name): d.set("local", forKey: "focusKind"); d.set(id, forKey: "focusID"); d.set(name, forKey: "focusName")
        }
        Task { await load() }
    }

    /// Video for any moment of the focused game.
    var locator: VideoLocator {
        switch source {
        case .demo: return .demo
        case .server(let id, _):
            let client = TrackingHub.shared.game.client
            return VideoLocator(segments: summary?.segments ?? []) { client.videoURL(sessionID: id, segment: $0) }
        case .local: return VideoLocator(segments: []) { _ in nil }
        }
    }

    /// Loads the report (once per game) and then the Lens analysis.
    func load(force: Bool = false) async {
        if !force, loadedID == source.id, report != nil { return }
        if loading { return }
        loading = true
        defer { loading = false }
        let s = source
        switch s {
        case .demo:
            do { report = GameFocus.nameDemo(try VideoLocator.demoReport()) } catch { loadError = "The demo game is missing from this build." }
        case .server(let id, _):
            let client = TrackingHub.shared.game.client
            do {
                let sum = try await client.summary(sessionID: id)
                summary = sum
                if sum.has_report == true { report = try await client.report(sessionID: id) }
                loadError = nil
            } catch {
                loadError = "Can't reach SCOPED Cloud. Check your internet connection and try again."
            }
        case .local(let id, _):
            do { report = try LocalGameStore.report(id) } catch { loadError = "This game's stats couldn't be opened." }
        }
        guard s.id == source.id else { return }
        if let r = report {
            loadedID = s.id
            lens = await LensProvider.analyze(r)
        }
    }

    /// Re-runs Lens (after a rule or level change).
    func refreshLens() async {
        guard let r = report else { return }
        lens = await LensProvider.analyze(r)
    }

    /// Every game that can be picked: demo, server games with stats, games tracked on this iPad.
    var choices: [GameSource] {
        let lib = TrackingHub.shared.library
        var out: [GameSource] = [.demo]
        out += lib.sessions.filter { $0.has_report == true }.map { .server(id: $0.id, name: $0.name) }
        out += lib.localGames.map { .local(id: $0.id, name: $0.name) }
        return out
    }

    // MARK: Demo names (same as the website's nameDemo)

    private static let demoNames: [[(String, String)]] = [
        [("3", "Vale"), ("11", "Okafor"), ("23", "Reyes"), ("5", "Lund"), ("32", "Kai"), ("14", "Mbaye"), ("21", "Price"), ("2", "Harlan")],
        [("4", "Booker"), ("10", "Paige"), ("12", "Ortiz"), ("24", "Nash"), ("33", "Cole"), ("7", "Diaz"), ("15", "Ito"), ("1", "Shaw")],
    ]

    static func nameDemo(_ report: GameReport) -> GameReport {
        var r = report
        var used = [0, 0]
        let order = r.players.indices.sorted { r.players[$0].label < r.players[$1].label }
        for i in order {
            let team = r.players[i].team
            guard team == 0 || team == 1, r.players[i].name.isEmpty, used[team] < demoNames[team].count else { continue }
            let n = demoNames[team][used[team]]
            r.players[i].number = n.0
            r.players[i].name = n.1
            used[team] += 1
        }
        return r
    }
}

/// The game picker shown at the top of Replay, Stats and Players.
struct GameBar<Trailing: View>: View {
    @ViewBuilder var trailing: () -> Trailing
    private var focus: GameFocus { GameFocus.shared }

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(focus.choices) { c in
                    Button(c.name) { focus.select(c) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(focus.source.name.uppercased()).font(SD.stat(15)).tracking(1).lineLimit(1)
                    Image(systemName: "chevron.down").font(SD.body(11).weight(.bold))
                }
                .foregroundStyle(SD.paper)
                .padding(.horizontal, 12)
                .frame(minHeight: SD.minTouch)
                .background(Theme.panel, in: .rect(cornerRadius: SD.cornerMedium))
                .overlay(RoundedRectangle(cornerRadius: SD.cornerMedium).stroke(Theme.line, lineWidth: 1.5))
            }
            if let r = focus.report {
                Text("\(r.teamName(0)) vs \(r.teamName(1)) · \(StatFormat.clock(r.meta.durationS))")
                    .font(SD.body(13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }
    }
}

/// Waiting / error state while the focused game loads.
struct FocusNotReady: View {
    let focus: GameFocus
    var body: some View {
        VStack(spacing: 14) {
            if let e = focus.loadError {
                Image(systemName: "wifi.exclamationmark").font(SD.title(34)).foregroundStyle(Theme.amber)
                Text(e).multilineTextAlignment(.center)
            } else if let s = focus.summary, s.has_report != true {
                ProgressView(value: s.progress ?? 0).tint(Theme.accent).frame(maxWidth: 240)
                Text(s.statusText).font(SD.body(17, weight: .semibold))
                Text("Stats fill in while it works.").foregroundStyle(.secondary)
                if s.isWorking || (s.segments_received ?? 0) > 0 {
                    NavigationLink { LiveProcessingView(sessionID: s.id) } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Theme.rec).frame(width: 7, height: 7)
                            Text("Watch it live")
                        }
                    }
                    .buttonStyle(SDButtonStyle(.live, onInk: true))
                    .frame(maxWidth: 240)
                }
            } else {
                ProgressView()
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity)
    }
}

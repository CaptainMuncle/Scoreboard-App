import Observation
import SwiftUI

/// Plays since a drill started, from the computer (GET /api/sessions/<id>/window).
nonisolated struct DrillWindow: Decodable, Sendable {
    var since: Double
    var now: Double
    var events: [ReportEvent]
}

extension ServerClient {
    func drillWindow(sessionID: String, since: Double) async throws -> DrillWindow {
        let (d, r) = try await session.data(for: try request("/api/sessions/\(sessionID)/window?since=\(since)"))
        try checkStatus(d, r)
        return try JSONDecoder().decode(DrillWindow.self, from: d)
    }
}

/// The camera as a practice "quality inspector": counts reps, makes and mistakes for the
/// drill that's on, and suggests switching or pausing. The coach always decides.
@MainActor
@Observable
final class PracticeCoach {
    static let shared = PracticeCoach()

    private(set) var summary: PracticeInspector.Summary?
    private(set) var status = ""
    var dismissed: Set<String> = []
    private var loop: Task<Void, Never>?

    func watch(_ store: GameStore) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(store)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func refresh(_ store: GameStore) async {
        guard let drill = store.currentDrill, !store.isOnBreak else { summary = nil; status = ""; return }
        let game = TrackingHub.shared.game
        guard let started = game.recordingStarted else {
            summary = nil
            status = "Start the camera (Games › Record) and it will count reps and flag spacing, cutting and defense mistakes for each drill."
            return
        }
        let t0 = max(0, (store.drillStartedAt ?? Date()).timeIntervalSince(started))
        var now = Date().timeIntervalSince(started)
        var events: [ReportEvent]?
        if let report = await game.onDevice.liveReport() {
            events = report.events
            status = "Camera on this iPad"
        } else if let sid = game.sessionID, !sid.hasPrefix("offline-"),
                  let w = try? await game.client.drillWindow(sessionID: sid, since: t0) {
            events = w.events
            now = max(w.now, t0)
            status = "Camera via SCOPED Cloud"
        }
        guard let events else { summary = nil; status = "Waiting for the camera's first plays…"; return }
        summary = PracticeInspector.inspect(events, since: t0, now: now, section: drill.section, goal: drill.goal)
    }
}

/// Shown under the NOW bar while a drill runs.
struct PracticeCoachCard: View {
    @Bindable var store: GameStore
    private var coach: PracticeCoach { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Camera coach", systemImage: "camera.viewfinder").font(SD.body(15).weight(.bold))
                Spacer()
                if let s = coach.summary { Text(s.section.isEmpty ? "Shooting" : "\(s.section) focus").font(SD.body(13)).foregroundStyle(.secondary) }
            }
            if let s = coach.summary, let drill = store.currentDrill {
                ProgressView(value: Double(min(s.reps, s.goal)), total: Double(max(s.goal, 1))) {
                    Text("\(s.reps) / \(s.goal) \(s.repsLabel)").font(SD.body(13).weight(.semibold))
                }
                .tint(Theme.clock)
                HStack(spacing: 10) {
                    Text("**\(s.makes)/\(s.attempts)** makes")
                    if let q = s.quality { Text("**\(q)%** clean reps") }
                    Spacer(minLength: 0)
                }
                .font(SD.body(13))
                HStack(spacing: 6) {
                    chip("Spacing", s.mistakes["spacing"] ?? 0)
                    chip("Cutting", s.mistakes["cutting"] ?? 0)
                    chip("Defense", s.mistakes["defense"] ?? 0)
                }
                ForEach(s.suggestions.filter { !coach.dismissed.contains(drill.id.uuidString + $0.id) }) { sug in
                    suggestion(sug, drill: drill)
                }
                if !s.recentMistakes.isEmpty {
                    Text("Latest: " + s.recentMistakes.joined(separator: " · ")).font(SD.body(11)).foregroundStyle(.secondary).lineLimit(2)
                }
            } else {
                Text(coach.status).font(SD.body(13)).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(Color.gray.opacity(0.1), in: .rect(cornerRadius: 14))
        .onAppear { coach.watch(store) }
    }

    private func chip(_ title: String, _ n: Int) -> some View {
        Text("\(title) \(n)")
            .font(SD.body(11).weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background((n > 0 ? Theme.stop : Color.gray).opacity(0.18), in: .capsule)
            .foregroundStyle(n > 0 ? Theme.stop : Color.primary)
    }

    private func suggestion(_ s: PracticeInspector.Suggestion, drill: Drill) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.text).font(SD.body(13).weight(.semibold))
                if !s.note.isEmpty { Text(s.note).font(SD.body(11)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            switch s.kind {
            case .switch:
                Button("Next drill") { dismiss(s, drill); store.goToNextDrill() }.buttonStyle(SDButtonStyle(.second, onInk: false))
            case .pause:
                Button("Pause") { dismiss(s, drill); if store.state.clock.isRunning { store.send(.stopClock) } }.buttonStyle(.bordered)
            case .info:
                EmptyView()
            }
            Button("Dismiss", systemImage: "xmark") { dismiss(s, drill) }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .padding(8)
        .background(color(s.kind).opacity(0.15), in: .rect(cornerRadius: 8))
    }

    private func color(_ k: PracticeInspector.Suggestion.Kind) -> Color {
        switch k { case .switch: Theme.go; case .pause: Theme.amber; case .info: .gray }
    }

    private func dismiss(_ s: PracticeInspector.Suggestion, _ drill: Drill) {
        coach.dismissed.insert(drill.id.uuidString + s.id)
    }
}

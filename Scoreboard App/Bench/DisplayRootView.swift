import SwiftUI
import UIKit

/// Receives game state from the coach's iPhone and shows it on the big board.
@Observable
final class DisplayModel {
    private(set) var state: GameState?
    let link: PeerLink
    @ObservationIgnored private let horn = HornPlayer()

    init(boardName: String) {
        link = PeerLink(role: .display, displayName: boardName)
        link.onReceive = { [weak self] data in self?.receive(data) }
    }

    private func receive(_ data: Data) {
        guard let incoming = GameState.decode(data) else { return }
        if let previous = state, incoming.hornCount > previous.hornCount {
            horn.play()
        }
        state = incoming
    }
}

struct DisplayRootView: View {
    @AppStorage("boardName") private var boardName = "iPad Scoreboard"
    @State private var model: DisplayModel?
    @State private var showingSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            SD.ink.ignoresSafeArea()
            if let model {
                if let state = model.state {
                    // Edge to edge: the clock and scores get every pixel.
                    // Shows the box score when the coach puts it up from the phone.
                    ScoreboardWithBoxScore(state: state)
                        .ignoresSafeArea()
                } else {
                    waiting(model)
                }
                connectionBadge(model)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // Long-press anywhere for board settings (keeps players from changing it by accident).
        .onLongPressGesture(minimumDuration: 1.5) { showingSettings = true }
        .sheet(isPresented: $showingSettings) {
            DisplaySettingsView(boardName: $boardName) {
                model?.link.rename(to: boardName)
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if model == nil {
                let created = DisplayModel(boardName: boardName)
                created.link.start()
                model = created
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model?.link.resume() }
        }
    }

    private func waiting(_ model: DisplayModel) -> some View {
        let link = model.link
        let name = link.advertisedName ?? boardName
        return VStack(spacing: 28) {
            Image(systemName: link.isConnecting ? "antenna.radiowaves.left.and.right" : "ipad.landscape")
                .font(.system(size: 64))
                .foregroundStyle(Theme.clock)
            HStack(spacing: 10) {
                SDMark(size: 10)
                Text("// big board").font(SD.mono(17)).foregroundStyle(SD.mutedOnInk)
            }
            Text(link.isConnecting ? "Coach connecting…" : "Waiting for coach")
                .font(SD.title(48))
                .foregroundStyle(Theme.score)
            if let problem = link.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(SD.body(20, weight: .semibold))
                    .foregroundStyle(Theme.stop)
                    .frame(maxWidth: 620)
            } else {
                Text("Open Scoreboard on your iPhone. It connects to “\(name)” on its own.")
                    .font(SD.body(20))
                    .foregroundStyle(SD.mutedOnInk)
                    .frame(maxWidth: 620)
            }
            Text("Keep Wi-Fi and Bluetooth on and any VPN off. No internet needed. Press and hold anywhere to rename this board.")
                .font(SD.body(15))
                .foregroundStyle(SD.mutedOnInk)
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    @ViewBuilder
    private func connectionBadge(_ model: DisplayModel) -> some View {
        // Only show when the link drops mid-game, so the board stays clean otherwise.
        if model.state != nil && !model.link.isConnected {
            VStack {
                HStack {
                    Spacer()
                    Label("Reconnecting to coach…", systemImage: "antenna.radiowaves.left.and.right.slash")
                        .font(SD.body(15, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect()
                }
                Spacer()
            }
            .padding()
        }
    }
}

struct DisplaySettingsView: View {
    @Binding var boardName: String
    var onRename: () -> Void
    @AppStorage("deviceRole") private var deviceRole = DeviceRole.automatic
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Board name") {
                    TextField("Board name", text: $boardName)
                        .onSubmit(onRename)
                }
                Section {
                    Picker("This device is", selection: $deviceRole) {
                        ForEach(DeviceRole.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("Switch to Controller to run the game from this device instead.")
                }
            }
            .navigationTitle("Scoreboard")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onRename()
                        dismiss()
                    }
                }
            }
        }
    }
}

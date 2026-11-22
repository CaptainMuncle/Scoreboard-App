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
    @AppStorage("boardName") private var boardName = "SCOPED Board"
    @State private var model: DisplayModel?
    @State private var showingSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Scoped.background.ignoresSafeArea()
            if let model {
                if let state = model.state {
                    ScoreboardView(state: state)
                        .padding(24)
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
            if phase == .active { model?.link.restart() }
        }
    }

    private func waiting(_ model: DisplayModel) -> some View {
        VStack(spacing: 28) {
            Image("ScopedLogo")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 560)
            Text("WAITING FOR COACH")
                .font(.segment(34))
                .foregroundStyle(Scoped.amber)
            Text("On your iPhone, open SCOPED and connect to “\(boardName)”.")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("Press and hold anywhere to rename this board.")
                .font(.footnote)
                .foregroundStyle(.tertiary)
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
                        .font(.footnote.weight(.semibold))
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

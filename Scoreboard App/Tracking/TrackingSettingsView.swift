import SwiftUI

struct TrackingSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var game: GameModel
    @EnvironmentObject var camera: CameraController
    @EnvironmentObject var quality: QualityGovernor
    @EnvironmentObject var account: AccountManager
    @Environment(\.dismiss) private var dismiss
    @State private var showAdvanced = false

    var body: some View {
        NavigationStack {
            Form {
                AccountSection(account: account)

                Section {
                    Picker("Tracking", selection: $settings.processingMode) {
                        Text("SCOPED Cloud + live shots here").tag("both")
                        Text("SCOPED Cloud only").tag("server")
                        Text("On this device only").tag("device")
                    }
                } header: { Text("Where tracking runs") } footer: {
                    Text(processingFooter)
                }

                qualitySection

                Section {
                    TextField("Home team", text: $settings.homeName)
                    TextField("Away team", text: $settings.awayName)
                    Picker("Court", selection: $settings.court) {
                        Text("College").tag("ncaa"); Text("NBA").tag("nba"); Text("High school").tag("highschool"); Text("FIBA").tag("fiba")
                    }
                    Toggle("Re-use last court setup", isOn: $settings.reuseCalibration)
                    Picker("Lens", selection: $settings.lens) {
                        Text("Ultra wide (0.5×) — whole court").tag("ultrawide")
                        Text("Wide (1×) — half court").tag("wide")
                    }
                } header: { Text("Game") } footer: {
                    Text("Re-use the court setup only if the camera is in exactly the same spot as last time.")
                }

                Section {
                    Toggle("Help SCOPED learn courts", isOn: $settings.shareCourtPictures)
                    NavigationLink("Check court guesses") { CourtReviewView(client: game.client) }
                } header: { Text("Court finder") } footer: {
                    Text("When on, each court setup you finish (the camera picture and your dots) is sent to train SCOPED's court finder. The picture may show players. Check court guesses: say if the lines on 100 game pictures are right.")
                }

                Section("Uploads") {
                    LabeledContent("Waiting", value: "\(game.uploads.pending.count) pieces")
                    LabeledContent("Sent", value: "\(game.uploads.uploadedCount)")
                    if let up = game.uploads.uploadMbps { LabeledContent("Upload speed", value: "\(Int(up)) Mbps") }
                    if let e = game.uploads.lastError { Text(e).font(SD.body(13)).foregroundColor(Theme.amber) }
                    Toggle("Keep copies on this device", isOn: $settings.keepLocalCopies)
                    Button("Delete waiting uploads", role: .destructive) { game.uploads.clearAll() }
                }

                Section("Setup tips") {
                    Text("• Tripod as high as you can (8–12 ft), at half court on the sideline, angled down.")
                    Text("• Whole floor in the picture, including the baseline corners if you can.")
                    Text("• Don't move or zoom once the court is set up.")
                    Text("• Plug in power for full games; use Lock exposure once the lights are on.")
                }.font(SD.body(15))

                LegalSection()
            }
            .navigationTitle("Tracking settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        camera.configure(settings: settings)
                        Task { await game.checkServer() }
                        dismiss()
                    }
                }
            }
        }
    }

    private var processingFooter: String {
        switch settings.processingMode {
        case "device":
            return "Tracks and builds the stats right on this device: box score, shots and plays. Set up the court first. When you're signed in, what it saw is also sent to SCOPED Cloud."
        case "server":
            return "Sends the video to SCOPED Cloud, which does all the tracking. Uses the least battery."
        default:
            return "Best of both: SCOPED Cloud gets the video for the full stats, and you see makes and misses here right away."
        }
    }

    private var qualitySection: some View {
        Section {
            Picker("Quality", selection: $settings.qualityMode) {
                Text("Auto (recommended)").tag("auto")
                Text("Manual").tag("manual")
            }
            .pickerStyle(.segmented)
            LabeledContent("Right now", value: quality.current.label)
            Text(quality.reason).font(SD.body(13)).foregroundStyle(.secondary)
            if settings.qualityMode == "manual" || showAdvanced {
                Picker("Resolution", selection: $settings.resolution) {
                    Text("720p").tag("720p"); Text("1080p").tag("1080p")
                    Text("4K").tag("4k")
                }
                Picker("Frame rate", selection: $settings.fps) {
                    Text("30 fps").tag(30)
                    Text("60 fps (better ball tracking)").tag(60)
                }
                Stepper("Bitrate \(Int(settings.bitrateMbps)) Mbps", value: $settings.bitrateMbps, in: 2...40, step: 1)
                Stepper("Send every \(Int(settings.segmentSeconds)) s", value: $settings.segmentSeconds, in: 4...60, step: 2)
            } else {
                Button("Show advanced options") { showAdvanced = true }
            }
        } header: { Text("Video quality") } footer: {
            Text(settings.qualityMode == "manual"
                 ? "Manual uses exactly these settings. 1080p at 10 Mbps is about 75 MB per minute of upload."
                 : "Auto tests your camera spot and keeps the cheapest quality that still tracks every player and the ball, stepping down if uploads, heat or battery need it. Higher quality uses more data.")
        }
    }
}

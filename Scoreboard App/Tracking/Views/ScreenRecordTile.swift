import SwiftUI

/// "Record screen": record Hudl, YouTube, Instagram or any app and SCOPED Cloud tracks it.
/// While recording, the tile shows the time and how many clips have gone, with a Stop button.
struct ScreenRecordTile: View {
    private var recorder = ScreenRecorder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if recorder.isRecording { recording } else { idle }
            if let problem = recorder.problem {
                Text(problem).font(SD.body(13)).foregroundStyle(Theme.amber)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SD.inkRaised, in: .rect(cornerRadius: SD.corner))
    }

    private var idle: some View {
        Button { recorder.start() } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(SD.title(24))
                    .foregroundStyle(SD.ballOnInk)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record another app").font(SD.stat(17))
                    Text("Play a game in Hudl, YouTube or any app. SCOPED tracks it.")
                        .font(SD.body(13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Apple's screen sharing sheet. Pick the whole screen.")
    }

    private var recording: some View {
        HStack(spacing: 12) {
            Circle().fill(Theme.rec).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                if let start = recorder.startedAt {
                    Text("Recording screen · \(Text(start, style: .timer))").font(SD.body(17, weight: .semibold).monospacedDigit())
                }
                Text(recorder.clipsSent == 0 ? "Open the app with the game and press play."
                     : "\(recorder.clipsSent) clips sent to SCOPED Cloud")
                    .font(SD.body(13)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Stop", role: .destructive) { recorder.stop() }
                .buttonStyle(SDButtonStyle(.end, onInk: true))
                .fixedSize()
        }
    }
}

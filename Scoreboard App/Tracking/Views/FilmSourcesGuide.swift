import SwiftUI

/// "Where's my film?": the fastest way into SCOPED from each place game film lives.
struct FilmSourcesGuide: View {
    struct Source: Identifiable {
        let id: String
        let icon: String
        let steps: [String]
        let tip: String?
    }

    static let sources: [Source] = [
        Source(id: "YouTube", icon: "play.rectangle.fill",
               steps: ["Open the video in YouTube.", "Tap Share → More → SCOPED.", "Check the team names and tap Track this game."],
               tip: "Fastest. SCOPED Cloud downloads it, so nothing uploads from your phone. Unlisted videos work."),
        Source(id: "Hudl", icon: "sportscourt.fill",
               steps: ["In Hudl, open the game and tap Download (coaches and admins can).", "Open the video in Files or Photos.", "Tap Share → SCOPED."],
               tip: "Turn on “The camera moves”: Hudl Focus and sideline film pan with the play."),
        Source(id: "Veo", icon: "video.fill",
               steps: ["In the Veo app or editor, download the match (Follow-cam view).", "Tap Share → SCOPED, or pick it under Files here."],
               tip: "Use the follow-cam video, not the panorama, and turn on “The camera moves”."),
        Source(id: "NFHS Network", icon: "tv.fill",
               steps: ["Start the game on your phone.", "Open Control Center and tap Screen Recording.", "When it ends, open the recording in Photos and tap Share → SCOPED."],
               tip: "Recordings of streams you're allowed to watch. Turn on “The camera moves”."),
        Source(id: "Instagram or TikTok", icon: "camera.fill",
               steps: ["Tap Share → Copy link.", "Paste it in Import film → Link."],
               tip: "Public posts only. If a link doesn't work, save the video and share it from Photos."),
        Source(id: "Photos or a camera", icon: "photo.on.rectangle",
               steps: ["Open the video in Photos.", "Tap Share → SCOPED. Or pick it under Photos here."],
               tip: "Your phone shrinks it to what tracking needs and uploads it in the background, even with the app closed."),
        Source(id: "Filming a TV", icon: "rectangle.on.rectangle",
               steps: ["Hold the phone sideways and fill the screen with the TV.", "Rest it on something so the TV stays still.", "Share the video to SCOPED."],
               tip: "Turn on “The camera moves”. A little shake is fine; the court setup follows it."),
        Source(id: "Android phone or a computer", icon: "laptopcomputer",
               steps: ["Upload the video to YouTube as Unlisted (or AirDrop it to your iPhone).", "Share the YouTube link to SCOPED."],
               tip: nil),
    ]

    var body: some View {
        List(Self.sources) { s in
            VStack(alignment: .leading, spacing: 8) {
                Label(s.id, systemImage: s.icon).font(SD.body(17, weight: .semibold))
                ForEach(Array(s.steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)").font(SD.mono(13, weight: .semibold)).foregroundStyle(Theme.clock).frame(width: 14)
                        Text(step).font(SD.body(15))
                    }
                }
                if let tip = s.tip {
                    Text(tip).font(SD.body(13)).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
        .navigationTitle("Where's my film?")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack { FilmSourcesGuide() }.preferredColorScheme(.dark)
}

import SwiftUI

/// "Check court guesses": one game picture at a time with the court finder's lines drawn on it.
/// Right or Wrong takes a second each; the Right ones become training pictures for the court finder.
struct CourtReviewView: View {
    let client: ServerClient
    @State private var next: ServerClient.ReviewNext?
    @State private var image: UIImage?
    @State private var loading = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 14) {
            if let problem {
                ContentUnavailableView {
                    Label("Couldn't load the pictures", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Try again") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else if let next, next.item == nil {
                ContentUnavailableView("All checked", systemImage: "checkmark.seal.fill",
                                       description: Text("You checked \(next.done) pictures. Thanks: they go into the next court finder."))
            } else {
                Text("Are the yellow lines on the court's lines?")
                    .font(SD.body(17, weight: .semibold))
                    .multilineTextAlignment(.center)
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.black)
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .accessibilityLabel("Game picture with the court finder's lines drawn in yellow")
                    } else {
                        ProgressView()
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                if let n = next {
                    Text("\(n.done + 1) of \(n.total)").font(SD.body(13).monospacedDigit()).foregroundStyle(.secondary)
                    if let credit = n.credit, !credit.isEmpty {
                        Text(credit).font(SD.body(11)).foregroundStyle(.secondary).lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                }
                Text("Close counts as right only if every line is within about a line's width.")
                    .font(SD.body(13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    Button("Skip") { Task { await answer("skip") } }
                        .buttonStyle(.bordered)
                        .frame(minWidth: 64, minHeight: 44)
                    Spacer()
                    Button { Task { await answer("wrong") } } label: {
                        Label("Wrong", systemImage: "xmark").frame(minWidth: 90, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.stop)
                    Button { Task { await answer("right") } } label: {
                        Label("Right", systemImage: "checkmark").frame(minWidth: 90, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.go)
                }
                .disabled(loading || image == nil)
            }
        }
        .padding()
        .navigationTitle("Check court guesses")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        problem = nil
        image = nil
        do {
            let n = try await client.reviewNext()
            next = n
            if let item = n.item {
                image = UIImage(data: try await client.reviewImage(item))
            }
        } catch {
            problem = "Check your connection and that you're signed in, then try again."
        }
    }

    private func answer(_ a: String) async {
        guard let item = next?.item else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        do {
            try await client.reviewAnswer(item, answer: a)
        } catch {
            problem = "Your answer wasn't saved. Check your connection, then try again."
            return
        }
        await load()
    }
}

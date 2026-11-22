import SwiftUI

/// Tap a player, then tap a stat. Scoring stats also add to your team's score,
/// and fouls add to your team fouls, so there's no double entry.
struct StatsView: View {
    let store: GameStore

    @State private var selectedID: Player.ID?
    @State private var subtracting = false
    @State private var showingAddPlayer = false

    private var roster: [Player] { store.state.roster }
    private var selected: Player? { roster.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            List {
                if roster.isEmpty {
                    ContentUnavailableView {
                        Label("No Players Yet", systemImage: "person.3.fill")
                    } description: {
                        Text("Add your roster to track points, rebounds, assists and more for \(store.state.home.name).")
                    } actions: {
                        Button("Add Player") { showingAddPlayer = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    Section {
                        playerChips
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    }
                    Section {
                        statButtons
                        Toggle("Subtract mode (fix mistakes)", isOn: $subtracting)
                            .tint(Scoped.stop)
                    } header: {
                        Text(selected.map { "#\($0.number) \($0.name)" } ?? "Select a player")
                    }
                    Section("Box score") {
                        boxScore
                    }
                    Section("Roster") {
                        ForEach(roster) { player in
                            Text("#\(player.number)  \(player.name)")
                        }
                        .onDelete { offsets in
                            store.edit { $0.roster.remove(atOffsets: offsets) }
                        }
                        .onMove { source, destination in
                            store.edit { $0.roster.move(fromOffsets: source, toOffset: destination) }
                        }
                        Button("Add Player", systemImage: "plus") { showingAddPlayer = true }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Scoped.background)
            .navigationTitle("\(store.state.home.name.capitalized) Stats")
            .toolbar {
                if !roster.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: boxScoreText) {
                            Label("Share Box Score", systemImage: "square.and.arrow.up")
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
            }
            .sheet(isPresented: $showingAddPlayer) {
                AddPlayerView(store: store)
                    .presentationDetents([.medium])
            }
            .onAppear {
                if selectedID == nil { selectedID = roster.first?.id }
            }
        }
    }

    private var playerChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(roster) { player in
                    let isSelected = player.id == selectedID
                    Button {
                        selectedID = player.id
                    } label: {
                        VStack(spacing: 2) {
                            Text(player.number)
                                .font(.segment(26))
                                .foregroundStyle(isSelected ? .black : Scoped.amber)
                            Text(player.name)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(isSelected ? .black : .secondary)
                        }
                        .frame(width: 70, height: 62)
                        .background(isSelected ? Scoped.amber : Scoped.surface, in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal)
        }
    }

    private var statButtons: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(StatKind.allCases) { kind in
                Button {
                    guard let id = selectedID else { return }
                    store.send(.stat(playerID: id, kind: kind, delta: subtracting ? -1 : 1))
                } label: {
                    VStack(spacing: 2) {
                        Text("\(subtracting ? "−" : "+") \(kind.shortLabel)")
                            .font(.headline.weight(.black))
                        Text("\(selected?[kind] ?? 0)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.bordered)
                .tint(kind.points > 0 ? Scoped.led : (kind == .foul ? Scoped.foulGreen : Scoped.amber))
                .disabled(selectedID == nil)
            }
        }
        .padding(.vertical, 4)
    }

    private static let boxColumns: [StatKind] = [.rebound, .assist, .steal, .block, .turnover, .foul]

    private var boxScore: some View {
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                Text("PLAYER").gridColumnAlignment(.leading)
                Text("PTS")
                ForEach(Self.boxColumns) { Text($0 == .foul ? "F" : $0.shortLabel) }
            }
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.secondary)
            ForEach(roster.sorted { $0.points > $1.points }) { player in
                GridRow {
                    Text("#\(player.number) \(player.name)")
                        .lineLimit(1)
                        .gridColumnAlignment(.leading)
                    Text("\(player.points)").foregroundStyle(Scoped.led).bold()
                    ForEach(Self.boxColumns) { Text("\(player[$0])") }
                }
                .font(.footnote.monospacedDigit())
            }
        }
    }

    private var boxScoreText: String {
        let s = store.state
        var lines = ["\(s.home.name) \(s.home.score) – \(s.guest.name) \(s.guest.score)", ""]
        lines.append("PLAYER  PTS REB AST STL BLK TO F")
        for p in roster.sorted(by: { $0.points > $1.points }) {
            let cols = Self.boxColumns.map { String(p[$0]) }.joined(separator: " ")
            lines.append("#\(p.number) \(p.name)  \(p.points) \(cols)")
        }
        lines.append("")
        lines.append("Tracked with SCOPED")
        return lines.joined(separator: "\n")
    }
}

struct AddPlayerView: View {
    let store: GameStore
    @Environment(\.dismiss) private var dismiss
    @State private var number = ""
    @State private var name = ""
    @FocusState private var focusedField: Field?

    private enum Field { case number, name }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Jersey number", text: $number)
                    .keyboardType(.numberPad)
                    .focused($focusedField, equals: .number)
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.words)
                    .focused($focusedField, equals: .name)
                    .submitLabel(.next)
                    .onSubmit(addAndContinue)
            }
            .navigationTitle("Add Player")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: addAndContinue)
                        .disabled(number.isEmpty && name.isEmpty)
                }
            }
            .onAppear { focusedField = .number }
        }
    }

    /// Adds the player and clears the form so a whole roster can be entered quickly.
    private func addAndContinue() {
        guard !(number.isEmpty && name.isEmpty) else { return }
        let player = Player(number: number.isEmpty ? "00" : number, name: name.isEmpty ? "Player" : name)
        store.edit { $0.roster.append(player) }
        number = ""
        name = ""
        focusedField = .number
    }
}

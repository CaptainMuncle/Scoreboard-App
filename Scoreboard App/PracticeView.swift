import SwiftUI

/// Practice planner: tap a drill to load its time and name onto the scoreboard.
/// With auto-advance on, the next drill loads as soon as the horn sounds.
struct PracticeView: View {
    @Bindable var store: GameStore
    @State private var showingAddDrill = false
    @State private var showingMessages = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    currentDrill
                }

                Section {
                    ForEach(store.drills) { drill in
                        Button {
                            store.load(drill)
                        } label: {
                            HStack {
                                if store.currentDrillID == drill.id {
                                    Image(systemName: "play.fill").foregroundStyle(Scoped.amber)
                                }
                                Text(drill.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(Scoped.clockText(drill.minutes * 60))
                                    .font(.segment(20))
                                    .foregroundStyle(Scoped.amber)
                            }
                        }
                    }
                    .onDelete { store.drills.remove(atOffsets: $0) }
                    .onMove { store.drills.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add Drill", systemImage: "plus") { showingAddDrill = true }
                } header: {
                    Text("Practice plan")
                } footer: {
                    Text("Total \(Int(store.drills.reduce(0) { $0 + $1.minutes })) minutes")
                }

                Section {
                    Toggle("Auto-load next drill at the horn", isOn: $store.autoAdvanceDrills)
                    Button("Board Message…", systemImage: "text.bubble") { showingMessages = true }
                    if store.state.mode == .practice {
                        Button("Switch to Game Mode", systemImage: "sportscourt") {
                            store.edit {
                                $0.mode = .game
                                $0.drillName = ""
                                $0.clock = GameClock(remaining: $0.settings.periodSeconds)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Scoped.background)
            .navigationTitle("Practice")
            .toolbar { EditButton() }
            .sheet(isPresented: $showingAddDrill) {
                AddDrillView(store: store)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $showingMessages) {
                NavigationStack { MessageComposer(store: store) }
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var currentDrill: some View {
        VStack(spacing: 10) {
            Text(store.state.mode == .practice && !store.state.drillName.isEmpty ? store.state.drillName : "Pick a drill below")
                .font(.headline)
                .foregroundStyle(.secondary)
            TimelineView(ClockSchedule(clock: store.state.clock)) { context in
                SegmentText(text: Scoped.clockText(store.state.clock.remaining(at: context.date)), size: 60)
            }
            Button {
                store.send(.toggleClock)
            } label: {
                Label(store.state.clock.isRunning ? "STOP" : "START", systemImage: store.state.clock.isRunning ? "pause.fill" : "play.fill")
                    .font(.headline.weight(.black))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.glassProminent)
            .tint(store.state.clock.isRunning ? Scoped.stop : Scoped.go)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

struct AddDrillView: View {
    let store: GameStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var minutes = 5.0

    var body: some View {
        NavigationStack {
            Form {
                TextField("Drill name", text: $name)
                    .textInputAutocapitalization(.characters)
                Stepper("\(minutes.formatted()) minutes", value: $minutes, in: 0.5...60, step: 0.5)
            }
            .navigationTitle("Add Drill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        store.drills.append(Drill(name: name.uppercased(), minutes: minutes))
                        dismiss()
                    }
                    .disabled(name.isEmpty)
                }
            }
        }
    }
}

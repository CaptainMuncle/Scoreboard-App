import SwiftUI
import UIKit

/// Bench Tools' five tabs from the design guide: Home, Practice, Score, Library, You.
/// Planning tabs are white paper; Score is black because it is live. The app accent is fire
/// (the selected tab, the current step, switches that are on).
enum BenchTab: Hashable {
    case home, practice, score, library, you
}

struct BenchRootView: View {
    @State private var store = GameStore.shared
    @State private var tab = BenchTab.home
    /// The scoreboard screen still reports where to go with the older AppTab values.
    @State private var scoreTab = AppTab.game
    @AppStorage("keepAwake") private var keepAwake = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: .home) {
                BenchHomeView(store: store, tab: $tab)
                    .environment(\.colorScheme, .light)
            }
            Tab("Practice", systemImage: "stopwatch.fill", value: .practice) {
                PracticeView(store: store)
                    .environment(\.colorScheme, .light)
            }
            Tab("Score", systemImage: "sportscourt.fill", value: .score) {
                NavigationStack {
                    GameControlView(store: store, tab: $scoreTab)
                }
                .environment(\.colorScheme, .dark)
            }
            Tab("Library", systemImage: "books.vertical.fill", value: .library) {
                BenchLibraryView(store: store, tab: $tab)
                    .environment(\.colorScheme, .light)
            }
            Tab("You", systemImage: "person.crop.circle", value: .you) {
                SettingsView(store: store, showsAccount: false, onPaper: true)
                    .environment(\.colorScheme, .light)
            }
        }
        .tint(SD.accent)
        .font(SD.body())
        .onChange(of: scoreTab) { _, new in
            switch new {
            case .practice: tab = .practice
            case .settings, .team: tab = .you
            default: break
            }
            scoreTab = .game
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: store.actionCount)
        .task { store.start() }
        .onChange(of: scenePhase) { _, phase in
            // iOS pauses the iPad link while the phone is locked; repair it on return.
            if phase == .active { store.board.resume() }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            SD.registerFonts()
        }
        .onChange(of: keepAwake) { _, value in UIApplication.shared.isIdleTimerDisabled = value }
    }
}

/// Home: what's next today, on paper. Practice and the game can be run from here.
/// v6 layout: header, cards, and one main button above the tabs (start or move on in practice).
struct BenchHomeView: View {
    let store: GameStore
    @Binding var tab: BenchTab

    private var drillCount: Int { store.drills.count }
    private var minutes: Int { Int(store.totalMinutes.rounded()) }
    private var practiceRunning: Bool { store.currentDrill != nil || store.isOnBreak }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SDHeader("Today", kicker: "bench.tools · " + Date.now.formatted(.dateTime.weekday(.wide).month().day()), onInk: false)
                        .padding(.horizontal, -SD.margin)

                    practiceCard
                    gameCard
                    libraryCard
                }
                .padding(.horizontal, SD.margin)
                .padding(.bottom, 20)
            }
            .background(SD.paper)
            .toolbar(.hidden, for: .navigationBar)
            .sdMainButton(onInk: false) { mainButton }
        }
    }

    /// The most common next step: start practice, or move to the next drill while it runs.
    @ViewBuilder
    private var mainButton: some View {
        if practiceRunning {
            SDMainButton("Next drill", systemImage: "forward.fill", onInk: false) { store.goToNextDrill() }
                .disabled(store.nextDrill == nil)
        } else if drillCount == 0 {
            SDMainButton("Plan practice", systemImage: "list.bullet", onInk: false) { tab = .practice }
        } else {
            SDMainButton("Start practice", systemImage: "play.fill", onInk: false) {
                store.startPractice()
                tab = .practice
            }
        }
    }

    // MARK: Practice

    private var practiceCard: some View {
        SDCard {
            HStack {
                SDCodeLabel("Practice", onInk: false)
                Spacer()
                if practiceRunning { SDLiveTag(text: store.isOnBreak ? "BREAK" : "LIVE") }
            }
            Text(store.planName.isEmpty ? "Practice plan" : store.planName)
                .font(SD.title(24))
                .foregroundStyle(SD.ink)
                .lineLimit(2)
            Text(drillCount == 0 ? "No drills yet" : "\(drillCount) drills, \(minutes) min, starts \(store.todaysStart.formatted(date: .omitted, time: .shortened))")
                .font(SD.body(13))
                .foregroundStyle(SD.mutedOnPaper)

            if drillCount > 0 {
                let split = store.minutesByElement
                SDElementBar(amounts: split.marked, unmarked: split.unmarked)
            }

            if practiceRunning {
                VStack(alignment: .leading, spacing: 4) {
                    if let drill = store.currentDrill {
                        Text("Now: \(drill.name)").font(SD.body(15, weight: .semibold)).foregroundStyle(SD.ink)
                    }
                    if let next = store.nextDrill {
                        Text("Next: \(next.name)").font(SD.body(13)).foregroundStyle(SD.mutedOnPaper)
                    }
                }
                HStack(spacing: 10) {
                    Button("Open practice") { tab = .practice }
                        .buttonStyle(SDButtonStyle(.second, onInk: false))
                    Button("End") { store.endPractice() }
                        .buttonStyle(SDButtonStyle(.end, onInk: false))
                        .frame(maxWidth: 110)
                }
            } else {
                Button("Edit plan") { tab = .practice }
                    .buttonStyle(SDButtonStyle(.second, onInk: false))
            }
        }
    }

    // MARK: Game

    private var gameCard: some View {
        SDCard(onInk: true) {
            HStack {
                SDCodeLabel("Game day")
                Spacer()
                if store.state.clock.isRunning { SDLiveTag(text: "LIVE") }
            }
            HStack(alignment: .firstTextBaseline) {
                scoreColumn(store.state.home.name, store.state.home.score)
                Spacer()
                VStack(spacing: 2) {
                    Text("// q\(store.state.period)").font(SD.mono(11)).foregroundStyle(SD.mutedOnInk)
                    TimelineView(.periodic(from: .now, by: 0.2)) { context in
                        Text(Theme.clockText(store.state.clock.remaining(at: context.date)))
                            .font(SD.score(24).monospacedDigit())
                            .foregroundStyle(Theme.score)
                    }
                }
                Spacer()
                scoreColumn(store.state.guest.name, store.state.guest.score)
            }
            Button("Open scoreboard") { tab = .score }
                .buttonStyle(SDButtonStyle(.second, onInk: true))
        }
    }

    private func scoreColumn(_ name: String, _ score: Int) -> some View {
        VStack(spacing: 2) {
            Text(name.lowercased()).font(SD.mono(11)).foregroundStyle(SD.mutedOnInk).lineLimit(1)
            Text("\(score)").font(SD.score(48).monospacedDigit()).foregroundStyle(Theme.score)
        }
        .frame(minWidth: 80)
    }

    // MARK: Library

    private var libraryCard: some View {
        SDCard {
            SDCodeLabel("Library", onInk: false)
            Text("Plays and drills")
                .font(SD.title(24))
                .foregroundStyle(SD.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SD.Playstyle.allCases) { element in
                        SDElementChip(element: element)
                    }
                }
            }
            Button("Open library") { tab = .library }
                .buttonStyle(SDButtonStyle(.second, onInk: false))
        }
    }
}

/// Library: every drill in the plan, searchable and filtered by element, and the play creator
/// (the main button). Tap a drill to run it now; press and hold to mark its element.
struct BenchLibraryView: View {
    @Bindable var store: GameStore
    @Binding var tab: BenchTab
    @State private var search = ""
    @State private var filter: SD.Playstyle?
    @State private var showingPlays = false

    private struct DrillGroup: Identifiable {
        let name: String
        let drills: [Drill]
        var id: String { name }
    }

    private var shown: [Drill] {
        store.drills.filter { drill in
            (filter == nil || drill.element == filter)
                && (search.isEmpty || drill.name.localizedCaseInsensitiveContains(search) || drill.notes.localizedCaseInsensitiveContains(search))
        }
    }

    /// Drills grouped by practice block ("FAST", "FLOW"), in plan order.
    private var sections: [DrillGroup] {
        var order: [String] = []
        var groups: [String: [Drill]] = [:]
        for drill in shown {
            let key = drill.section.isEmpty ? "Other" : drill.section
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(drill)
        }
        return order.map { DrillGroup(name: $0, drills: groups[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.drills) { drill in
                            drillRow(drill)
                        }
                    } header: {
                        SDCodeLabel(section.name, onInk: false)
                    }
                }

                if shown.isEmpty {
                    Section {
                        if store.drills.isEmpty {
                            Button("Add drills in the practice plan") { tab = .practice }
                                .buttonStyle(SDButtonStyle(.second, onInk: false))
                        } else {
                            Text("No drills match.").font(SD.body(15)).foregroundStyle(SD.mutedOnPaper)
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    EmptyView()
                } footer: {
                    Text("Tap a drill to load it on the practice clock. Press and hold to mark its element. The play creator uses the same court, players and lines as the SCOPED game; it opens the web play creator until the native one is built.")
                        .font(SD.body(13))
                        .foregroundStyle(SD.mutedOnPaper)
                }
            }
            .scrollContentBackground(.hidden)
            .background(SD.paper)
            .safeAreaInset(edge: .top, spacing: 0) { top }
            .toolbar(.hidden, for: .navigationBar)
            .sdMainButton(onInk: false) {
                SDMainButton("Open play creator", systemImage: "point.topleft.down.to.point.bottomright.curvepath", onInk: false) {
                    showingPlays = true
                }
            }
            .navigationDestination(isPresented: $showingPlays) {
                PlayCreatorWebView()
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Play creator")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.visible, for: .navigationBar)
            }
        }
    }

    /// Header, search and the element filter, on paper above the list.
    private var top: some View {
        VStack(alignment: .leading, spacing: 10) {
            SDHeader("Library", kicker: "library.drills = \(store.drills.count)", onInk: false) {
                SDIconButton("New drill", systemImage: "plus", onInk: false) { tab = .practice }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(SD.mutedOnPaper)
                    TextField("Search drills", text: $search)
                        .font(SD.body(15))
                        .foregroundStyle(SD.ink)
                        .submitLabel(.search)
                    if !search.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(SD.mutedOnPaper)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: SD.controlHeight)
                .background(SD.card, in: RoundedRectangle(cornerRadius: SD.corner))
                .overlay(RoundedRectangle(cornerRadius: SD.corner).stroke(SD.paperLine, lineWidth: 1.5))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SD.Playstyle.allCases) { element in
                            Button {
                                filter = filter == element ? nil : element
                            } label: {
                                SDElementChip(element: element, selected: filter == nil || filter == element)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(filter == element ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(.horizontal, SD.margin)
        }
        .padding(.bottom, 8)
        .background(SD.paper)
    }

    private func drillRow(_ drill: Drill) -> some View {
        Button {
            store.load(drill, autoStart: false)
            tab = .practice
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: drill.element?.icon ?? "circle.dashed")
                    .foregroundStyle(drill.element?.textOnPaper ?? SD.mutedOnPaper)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(drill.name).font(SD.body(15, weight: .semibold)).foregroundStyle(SD.ink)
                    Text("\(drill.minutes.formatted()) min" + (drill.notes.isEmpty ? "" : " · \(drill.notes)"))
                        .font(SD.body(13))
                        .foregroundStyle(SD.mutedOnPaper)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: SD.minTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(SD.card)
        .contextMenu {
            ForEach(SD.Playstyle.allCases) { element in
                Button(element.name, systemImage: element.icon) { setElement(element, for: drill) }
            }
            Button("No element", systemImage: "circle.dashed") { setElement(nil, for: drill) }
        }
        .accessibilityHint("Loads this drill on the practice clock")
    }

    private func setElement(_ element: SD.Playstyle?, for drill: Drill) {
        if let i = store.drills.firstIndex(where: { $0.id == drill.id }) { store.drills[i].element = element }
    }
}

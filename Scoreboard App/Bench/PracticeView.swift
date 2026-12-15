import SwiftUI
import UIKit

/// The practice plan, laid out like the printed sheet: Mins | Time | Exercises | Notes,
/// grouped under "— SECTION —" headers. Everything is edited right in the table, and
/// drills are reordered by press-and-hold and drag. Print makes the same table on paper.
struct PracticeView: View {
    @Bindable var store: GameStore
    @State private var showingStartPicker = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// iPad and landscape show Notes in its own column, like the printout.
    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    planHeader
                }
                Section {
                    TableHeaderRow(wide: wide)
                        .listRowInsets(EdgeInsets())
                    ForEach($store.drills) { $drill in
                        VStack(spacing: 0) {
                            if startsSection(drill) {
                                SectionHeaderRow(store: store, drill: drill)
                            }
                            DrillTableRow(store: store, drill: $drill, wide: wide)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(store.currentDrill?.id == drill.id ? SD.accent.opacity(0.12) : SD.card)
                        .contextMenu {
                            Button("Start This Drill Now", systemImage: "play.fill") { store.load(drill, autoStart: true) }
                            Menu("Element: \(drill.element?.name ?? "None")", systemImage: drill.element?.icon ?? "circle.dashed") {
                                ForEach(SD.Playstyle.allCases) { element in
                                    Button(element.name, systemImage: element.icon) { setElement(element, for: drill) }
                                }
                                Button("None", systemImage: "circle.dashed") { setElement(nil, for: drill) }
                            }
                            #if !BENCH_TOOLS
                                Menu("Camera Goal: \(drill.goal ?? PracticeInspector.rules(for: drill.section).goal) \(PracticeInspector.rules(for: drill.section).label)", systemImage: "camera.viewfinder") {
                                    ForEach([5, 8, 10, 12, 15, 20, 25, 30], id: \.self) { n in
                                        Button("\(n) \(PracticeInspector.rules(for: drill.section).label)") {
                                            if let i = store.drills.firstIndex(where: { $0.id == drill.id }) { store.drills[i].goal = n }
                                        }
                                    }
                                }
                            #endif
                            Button("Start a New Section Here", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                startNewSection(at: drill)
                            }
                            Button("Delete Drill", systemImage: "trash", role: .destructive) {
                                store.drills.removeAll { $0.id == drill.id }
                            }
                        }
                    }
                    .onMove(perform: move)
                    .onDelete { store.drills.remove(atOffsets: $0) }

                    Button("Add Drill", systemImage: "plus") { addDrill() }
                        .font(SD.body(15, weight: .semibold))
                        .foregroundStyle(SD.ink)
                        .frame(minHeight: SD.minTouch)
                        .listRowBackground(SD.card)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(SD.paper)
            .safeAreaInset(edge: .top, spacing: 0) {
                SDHeader("Practice", kicker: "practice.plan · \(store.drills.count) drills", onInk: false) {
                    SDIconButton("Print", systemImage: "printer", onInk: false) { printPlan() }
                }
                .background(SD.paper)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sdMainButton(onInk: false) { practiceControl }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .sheet(isPresented: $showingStartPicker) {
                StartTimePicker(store: store)
                    .presentationDetents([.height(340)])
            }
        }
        // Paper, like the printout.
        .environment(\.colorScheme, .light)
    }

    // MARK: Header

    private var planHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Practice plan name", text: $store.planName, axis: .vertical)
                .font(SD.title(24))
                .foregroundStyle(SD.ink)
            // Minutes by element (design guide v4): the style of this practice at a glance.
            if !store.drills.isEmpty {
                let split = store.minutesByElement
                SDElementBar(amounts: split.marked, unmarked: split.unmarked)
            }
            HStack(spacing: 6) {
                Button {
                    showingStartPicker = true
                } label: {
                    Label(scheduleText, systemImage: "clock")
                }
                .buttonStyle(SDButtonStyle(.second, onInk: false))
                Menu {
                    Picker("Break between drills", selection: $store.breakMinutes) {
                        Text("No breaks").tag(0.0)
                        Text("1 min breaks").tag(1.0)
                        Text("2 min breaks").tag(2.0)
                        Text("3 min breaks").tag(3.0)
                    }
                } label: {
                    Label(store.breakMinutes == 0 ? "No breaks" : "\(Int(store.breakMinutes)) min breaks", systemImage: "cup.and.saucer")
                }
                .buttonStyle(SDButtonStyle(.second, onInk: false))
            }
            if store.state.mode == .practice {
                nowBar
                #if !BENCH_TOOLS
                if !store.isOnBreak { PracticeCoachCard(store: store) }
                #endif
            }
        }
        .padding(.vertical, 4)
    }

    private var scheduleText: String {
        let start = store.todaysStart
        let end = start.addingTimeInterval(store.totalMinutes * 60)
        return "\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
    }

    private var nowBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.isOnBreak ? "// break" : "// now")
                    .font(SD.mono(11, weight: .bold))
                    .foregroundStyle(SD.accentOnPaper)
                Text(store.isOnBreak ? "Next: \(store.nextDrill?.name ?? "—")" : (store.currentDrill?.name ?? store.state.drillName))
                    .font(SD.body(15, weight: .semibold))
                    .foregroundStyle(SD.ink)
                    .lineLimit(1)
            }
            Spacer()
            TimelineView(ClockSchedule(clock: store.state.clock)) { context in
                Text(Theme.clockText(store.state.clock.remaining(at: context.date)))
                    .font(SD.score(28).monospacedDigit())
                    .foregroundStyle(SD.ink)
            }
            Button("End", role: .destructive) { store.endPractice() }
                .buttonStyle(SDButtonStyle(.end, onInk: false))
                .frame(width: 72)
                .accessibilityLabel("End practice")
        }
        .padding(10)
        .background(SD.card, in: .rect(cornerRadius: SD.corner))
        .overlay(RoundedRectangle(cornerRadius: SD.corner).stroke(SD.accent, lineWidth: 1.5))
    }

    /// The screen's main button: Start practice, then Next drill while it runs.
    /// End practice is the red outline button in the Now bar.
    @ViewBuilder
    private var practiceControl: some View {
        if store.currentDrill == nil {
            SDMainButton("Start practice", systemImage: "play.fill", onInk: false) { store.startPractice() }
                .disabled(store.drills.isEmpty)
        } else {
            SDMainButton("Next drill", systemImage: "forward.fill", onInk: false) { store.goToNextDrill() }
                .disabled(store.nextDrill == nil)
        }
    }

    // MARK: Editing

    private func setElement(_ element: SD.Playstyle?, for drill: Drill) {
        if let i = store.drills.firstIndex(where: { $0.id == drill.id }) { store.drills[i].element = element }
    }

    private func startsSection(_ drill: Drill) -> Bool {
        guard let index = store.drills.firstIndex(where: { $0.id == drill.id }) else { return false }
        if drill.section.isEmpty { return false }
        return index == 0 || store.drills[index - 1].section != drill.section
    }

    /// A moved drill joins the section it was dropped into (the drill above it, or below at the top).
    private func move(from source: IndexSet, to destination: Int) {
        let movedIDs = source.map { store.drills[$0].id }
        store.drills.move(fromOffsets: source, toOffset: destination)
        for id in movedIDs {
            guard let index = store.drills.firstIndex(where: { $0.id == id }) else { continue }
            if index > 0 {
                store.drills[index].section = store.drills[index - 1].section
            } else if store.drills.count > 1 {
                store.drills[index].section = store.drills[1].section
            }
        }
    }

    private func startNewSection(at drill: Drill) {
        guard let start = store.drills.firstIndex(where: { $0.id == drill.id }) else { return }
        let old = store.drills[start].section
        var index = start
        while index < store.drills.count, store.drills[index].section == old {
            store.drills[index].section = "NEW SECTION"
            index += 1
        }
    }

    private func addDrill() {
        store.drills.append(Drill(name: "", minutes: 10, section: store.drills.last?.section ?? ""))
    }

    /// Builds the PDF only when printing. The print screen also offers Share and Save to Files.
    private func printPlan() {
        guard let url = PracticePrinter.makePDF(for: store) else { return }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = store.planName
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true)
    }
}

// MARK: - Table rows

private enum Column {
    static let mins: CGFloat = 44
    static let time: CGFloat = 64
}

private struct TableHeaderRow: View {
    let wide: Bool

    var body: some View {
        HStack(spacing: 0) {
            cell("Mins").frame(width: Column.mins, alignment: .leading)
            cell("Time").frame(width: Column.time, alignment: .leading)
            cell(wide ? "Exercises" : "Exercises & Notes").frame(maxWidth: .infinity, alignment: .leading)
            if wide { cell("Notes").frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SD.paperSunk)
        .accessibilityElement(children: .combine)
    }

    private func cell(_ text: String) -> some View {
        Text(text.lowercased()).font(SD.mono(11, weight: .bold)).foregroundStyle(SD.mutedOnPaper)
    }
}

/// "— FAST —" style header; editing it renames the whole block.
private struct SectionHeaderRow: View {
    let store: GameStore
    let drill: Drill
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            Text("—")
            // The hidden text sizes the field to its contents, so the dashes hug the name.
            Text(text.isEmpty ? "SECTION" : text)
                .hidden()
                .overlay {
                    TextField("SECTION", text: $text)
                        .textInputAutocapitalization(.characters)
                        .multilineTextAlignment(.center)
                        .onSubmit(rename)
                }
            Text("—")
        }
        .font(SD.stat(13))
        .foregroundStyle(SD.ink)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .onAppear { text = drill.section }
        .onChange(of: drill.section) { _, value in text = value }
        .onChange(of: text) { rename() }
    }

    private func rename() {
        let newName = text.uppercased()
        guard let start = store.drills.firstIndex(where: { $0.id == drill.id }), newName != drill.section else { return }
        let old = drill.section
        var index = start
        while index < store.drills.count, store.drills[index].section == old {
            store.drills[index].section = newName
            index += 1
        }
    }
}

private struct DrillTableRow: View {
    let store: GameStore
    @Binding var drill: Drill
    let wide: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 3) {
                TextField("10", value: $drill.minutes, format: .number)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Minutes")
            }
            .font(SD.stat(15))
            .frame(width: Column.mins, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(elapsed(store.offsetMinutes(of: drill)))
                    .font(SD.stat(15).monospacedDigit())
                Text(store.startTime(of: drill).formatted(date: .omitted, time: .shortened))
                    .font(SD.mono(11))
                    .foregroundStyle(SD.mutedOnPaper)
            }
            .frame(width: Column.time, alignment: .leading)

            if wide {
                nameField.frame(maxWidth: .infinity, alignment: .leading)
                notesField.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    nameField
                    notesField
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var nameField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let element = drill.element {
                Image(systemName: element.icon)
                    .font(SD.body(13))
                    .foregroundStyle(element.textOnPaper)
                    .accessibilityLabel(element.name)
            }
            TextField("Drill name", text: $drill.name, axis: .vertical)
                .font(SD.body(15, weight: .semibold))
        }
    }

    private var notesField: some View {
        TextField("Notes", text: $drill.notes, axis: .vertical)
            .font(SD.body(13))
            .foregroundStyle(SD.mutedOnPaper)
    }

    /// Elapsed time from the start of practice, like the printout: "0:15", "1:20".
    private func elapsed(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}

private struct StartTimePicker: View {
    @Bindable var store: GameStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DatePicker("Start time", selection: $store.practiceStart, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .navigationTitle("Practice Start Time")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

// MARK: - Printing

/// Renders the plan as a letter-size PDF in the same table layout as the printed sheet.
enum PracticePrinter {
    static let pageSize = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 36

    static func makePDF(for store: GameStore) -> URL? {
        let content = PrintablePlan(
            title: store.planName,
            breakMinutes: store.breakMinutes,
            rows: store.drills.map { drill in
                PrintablePlan.Row(id: drill.id, section: drill.section, minutes: drill.minutes,
                                  offset: store.offsetMinutes(of: drill), name: drill.name, notes: drill.notes)
            }
        )
        .frame(width: pageSize.width - margin * 2)

        let renderer = ImageRenderer(content: content)
        let fileName = store.planName.isEmpty ? "Practice Plan" : store.planName
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName.replacingOccurrences(of: "/", with: "-"))
            .appendingPathExtension("pdf")

        var made = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: pageSize)
            guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            let usable = pageSize.height - margin * 2
            let pages = max(1, Int((size.height / usable).rounded(.up)))
            for page in 0..<pages {
                pdf.beginPDFPage(nil)
                pdf.saveGState()
                // Clip to the printable area, then shift the tall table up for each page.
                pdf.clip(to: CGRect(x: margin, y: margin, width: pageSize.width - margin * 2, height: usable))
                pdf.translateBy(x: margin, y: pageSize.height - margin - size.height + CGFloat(page) * usable)
                draw(pdf)
                pdf.restoreGState()
                pdf.endPDFPage()
            }
            pdf.closePDF()
            made = true
        }
        return made ? url : nil
    }
}

/// The printed sheet: title, then a bordered Mins | Time | Exercises | Notes table.
private struct PrintablePlan: View {
    struct Row: Identifiable {
        let id: UUID
        let section: String
        let minutes: Double
        let offset: Double
        let name: String
        let notes: String
    }

    let title: String
    let breakMinutes: Double
    let rows: [Row]

    private let border = Color(white: 0.85)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.isEmpty ? "Practice Plan" : title)
                .font(SD.title(24))
            if breakMinutes > 0 {
                Text("\(Int(breakMinutes)) min break between drills")
                    .font(SD.body(11))
                    .foregroundStyle(.gray)
            }
            VStack(spacing: 0) {
                tableRow(mins: "Mins", time: "Time", name: "Exercises", notes: "Notes", bold: true)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if !row.section.isEmpty, index == 0 || rows[index - 1].section != row.section {
                        Text("— \(row.section) —")
                            .font(SD.stat(11))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .overlay(Rectangle().stroke(border, lineWidth: 0.5))
                    }
                    tableRow(mins: "\(row.minutes.formatted()) min", time: elapsed(row.offset),
                             name: row.name, notes: row.notes, bold: false)
                }
            }
        }
        .foregroundStyle(.black)
        .padding(.bottom, 8)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func tableRow(mins: String, time: String, name: String, notes: String, bold: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            cell(mins, bold: bold).frame(width: 52, alignment: .leading)
            cell(time, bold: bold).frame(width: 44, alignment: .leading)
            cell(name, bold: true).frame(width: 150, alignment: .leading)
            cell(notes, bold: bold).frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(bold ? Color(white: 0.96) : .white)
    }

    private func cell(_ text: String, bold: Bool) -> some View {
        Text(text)
            .font(SD.body(11, weight: bold ? .semibold : .medium))
            .fixedSize(horizontal: false, vertical: true)
            .padding(6)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .overlay(Rectangle().stroke(border, lineWidth: 0.5))
    }

    private func elapsed(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}

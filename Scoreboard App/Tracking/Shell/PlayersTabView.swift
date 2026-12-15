import SwiftUI
import PhotosUI

/// What the coach adds to a player's card. Stays on this device.
nonisolated struct PlayerProfile: Codable, Equatable, Sendable {
    var position = ""
    var height = ""
    var weight = ""
    var age = ""
    var photo: Data? = nil
}

enum ProfileStore {
    private static func key(_ report: GameReport, _ p: ReportPlayer) -> String {
        "profile:\(report.teamName(p.team)):\(p.number.isEmpty ? p.label : p.number)"
    }
    static func load(_ report: GameReport, _ p: ReportPlayer) -> PlayerProfile {
        guard let d = UserDefaults.standard.data(forKey: key(report, p)),
              let v = try? JSONDecoder().decode(PlayerProfile.self, from: d) else { return PlayerProfile() }
        return v
    }
    static func save(_ v: PlayerProfile, _ report: GameReport, _ p: ReportPlayer) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key(report, p)) }
    }
}

/// Players tab: trading cards for everyone in the focused game.
struct PlayersTab: View {
    @AppStorage("cardsTeam") private var team = 0
    @State private var profileTick = 0
    private var focus: GameFocus { GameFocus.shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GameBar { EmptyView() }
                    if let r = focus.report {
                        Picker("Team", selection: $team) {
                            Text(r.teamName(0)).tag(0)
                            Text(r.teamName(1)).tag(1)
                        }
                        .pickerStyle(.segmented)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 200), spacing: 10)], spacing: 10) {
                            ForEach(r.roster(team: team)) { p in
                                NavigationLink(value: p.key) {
                                    PlayerCard(report: r, player: p, grades: focus.lens?.grades[p.key], profile: ProfileStore.load(r, p))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .id(profileTick)
                        Text(focus.lens == nil ? "Grades appear once the film is read." : "Grades compare each player to the level set on the Team tab, from this game's film. Tap a card to add a photo, height, weight and age.")
                            .font(SD.body(13)).foregroundStyle(.secondary)
                    } else {
                        FocusNotReady(focus: focus)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .safeAreaInset(edge: .top, spacing: 0) {
                SDHeader("Teams", kicker: "teams.cards" + (focus.report.map { " · " + $0.teamName(team).lowercased() } ?? ""), onInk: true)
                    .background(Theme.background)
            }
            .toolbar(.hidden, for: .navigationBar)
            .task { await focus.load() }
            .navigationDestination(for: Int.self) { key in
                if let r = focus.report, let p = r.player(key) {
                    PlayerCardPage(report: r, player: p, grades: focus.lens?.grades[key]) { profileTick += 1 }
                }
            }
        }
    }
}

/// A trading card: number, overall, photo or initials, name, three stats, six grades.
struct PlayerCard: View {
    let report: GameReport
    let player: ReportPlayer
    let grades: LensPlayerGrades?
    let profile: PlayerProfile

    var body: some View {
        let s = player.stats
        VStack(spacing: 6) {
            HStack(alignment: .top) {
                Text(player.number.isEmpty ? "–" : player.number).font(SD.score(26).monospacedDigit()).foregroundStyle(teamColor(player.team))
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(grades?.overall.map { "\(Int($0.rounded()))" } ?? "–").font(SD.score(20).monospacedDigit()).foregroundStyle(Theme.accent)
                    Text("OVR").font(SD.mono(11, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
                }
            }
            PlayerFace(player: player, profile: profile, size: 64)
            Text((player.name.isEmpty ? player.displayName : player.name).uppercased())
                .font(SD.stat(14)).tracking(1).lineLimit(1).minimumScaleFactor(0.7)
            Text(meta).font(SD.body(11)).foregroundStyle(.secondary).lineLimit(1)
            if let g = grades {
                HStack(spacing: 0) {
                    ForEach(g.skills, id: \.letter) { k in
                        VStack(spacing: 0) {
                            Text(k.letter).font(SD.mono(11, weight: .semibold)).foregroundStyle(.secondary)
                            Text(k.grade ?? "–").font(SD.mono(11, weight: .semibold)).foregroundStyle(gradeColor(k.grade))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack {
                mini("\(s.int("pts"))", "PTS"); mini("\(s.int("reb"))", "REB"); mini("\(s.int("ast"))", "AST")
            }
        }
        .padding(8)
        .background(SD.inkRaised, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line2, lineWidth: 1))
        .overlay(alignment: .top) { Rectangle().fill(teamColor(player.team)).frame(height: 3).clipShape(.rect(topLeadingRadius: 8, topTrailingRadius: 8)) }
    }

    private var meta: String {
        let parts = [profile.position, profile.height, profile.age.isEmpty ? "" : "\(profile.age) yrs"].filter { !$0.isEmpty }
        return parts.isEmpty ? "\(StatFormat.number(player.topSpeedMph)) mph top" : parts.joined(separator: " · ")
    }

    private func mini(_ v: String, _ l: String) -> some View {
        VStack(spacing: 0) {
            Text(v).font(SD.score(15).monospacedDigit())
            Text(l).font(SD.mono(11, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

func gradeColor(_ g: String?) -> Color {
    switch g?.first ?? " " {
    case "A": Theme.go
    case "B": SD.Playstyle.earth.textOnInk.opacity(0.75)
    case "C": Theme.amber
    case "D": SD.Playstyle.fire.textOnInk.opacity(0.75)
    case "F": Theme.stop
    default: .secondary
    }
}

/// Photo if the coach added one, else the number (or initials) in the team color.
struct PlayerFace: View {
    let player: ReportPlayer
    let profile: PlayerProfile
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            Circle().fill(SD.inkRaised2)
            if let d = profile.photo, let img = UIImage(data: d) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Text(player.number.isEmpty ? String((player.name.isEmpty ? player.label : player.name).prefix(2)) : player.number)
                    .font(SD.stat(size * 0.36))
                    .foregroundStyle(teamColor(player.team))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Theme.line2, lineWidth: 1))
    }
}

/// Six-spoke web chart in the scope style: S C O P E D, rings at 25/50/75/100.
struct SkillWebChart: View {
    let grades: LensPlayerGrades?
    var color: Color = Theme.accent

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = min(size.width, size.height) / 2 - 26
            let n = LensProvider.skillOrder.count
            func pt(_ i: Int, _ v: Double) -> CGPoint {
                let a = -Double.pi / 2 + Double(i) * 2 * .pi / Double(n)
                return CGPoint(x: c.x + CGFloat(cos(a)) * R * CGFloat(v), y: c.y + CGFloat(sin(a)) * R * CGFloat(v))
            }
            for ring in [0.25, 0.5, 0.75, 1.0] {
                var p = Path()
                p.addLines((0..<n).map { pt($0, ring) }); p.closeSubpath()
                ctx.stroke(p, with: .color(.white.opacity(ring == 1 ? 0.35 : 0.12)), lineWidth: 1)
            }
            for i in 0..<n {
                var p = Path(); p.move(to: c); p.addLine(to: pt(i, 1))
                ctx.stroke(p, with: .color(.white.opacity(0.12)), lineWidth: 1)
            }
            var cross = Path()
            cross.move(to: CGPoint(x: c.x - 8, y: c.y)); cross.addLine(to: CGPoint(x: c.x + 8, y: c.y))
            cross.move(to: CGPoint(x: c.x, y: c.y - 8)); cross.addLine(to: CGPoint(x: c.x, y: c.y + 8))
            ctx.stroke(cross, with: .color(.white.opacity(0.4)), lineWidth: 1)
            if let g = grades {
                let pts = g.skills.enumerated().map { pt($0.offset, max(0.04, ($0.element.score ?? 0) / 100)) }
                var shape = Path(); shape.addLines(pts); shape.closeSubpath()
                ctx.fill(shape, with: .color(color.opacity(0.18)))
                ctx.stroke(shape, with: .color(color), lineWidth: 2)
                for q in pts { ctx.fill(Path(ellipseIn: CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)), with: .color(color)) }
            }
            for (i, s) in LensProvider.skillOrder.enumerated() {
                let q = pt(i, 1.22)
                ctx.draw(Text(s.letter).font(SD.mono(12, weight: .semibold)).foregroundStyle(SD.paper), at: CGPoint(x: q.x, y: q.y - 6))
                if let gr = grades?.skill(s.letter)?.grade {
                    ctx.draw(Text(gr).font(SD.mono(11, weight: .semibold)).foregroundStyle(gradeColor(gr)), at: CGPoint(x: q.x, y: q.y + 8))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 300)
        .accessibilityLabel("Skill grades")
    }
}

/// One player's card page: photo and body info, the web chart, then the film numbers.
struct PlayerCardPage: View {
    let report: GameReport
    let player: ReportPlayer
    let grades: LensPlayerGrades?
    var onSaved: () -> Void

    @State private var profile = PlayerProfile()
    @State private var editing = false
    @State private var clip: ClipRequest?

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 12) {
                    HStack(spacing: 14) {
                        PlayerFace(player: player, profile: profile, size: 96)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.number.isEmpty ? "–" : player.number).font(SD.score(36).monospacedDigit()).foregroundStyle(teamColor(player.team))
                            Text((player.name.isEmpty ? player.displayName : player.name).uppercased()).font(SD.title(22)).tracking(1.4)
                            Text([report.teamName(player.team), profile.position].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(SD.body(13)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Edit") { editing = true }.buttonStyle(ChipButtonStyle())
                    }
                    HStack(spacing: 6) {
                        info(profile.height, "Height"); info(profile.weight.isEmpty ? "" : "\(profile.weight) lb", "Weight")
                        info(profile.age, "Age"); info(StatFormat.number(player.topSpeedMph), "Top mph")
                    }
                }
                .cameraFrame(padding: 14)

                VStack(spacing: 8) {
                    Eyebrow("SCOPED skill grades").frame(maxWidth: .infinity, alignment: .leading)
                    SkillWebChart(grades: grades, color: player.team == 1 ? Theme.away : Theme.accent)
                    if let g = grades {
                        HStack(spacing: 6) {
                            ForEach(g.skills, id: \.letter) { k in
                                VStack(spacing: 2) {
                                    Text(k.grade ?? "–").font(SD.stat(18)).foregroundStyle(gradeColor(k.grade))
                                    Text(k.name.components(separatedBy: " ").first?.uppercased() ?? "").font(SD.mono(11, weight: .semibold)).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 6)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line, lineWidth: 1))
                            }
                        }
                    } else {
                        Text("Grades appear once the film is read.").font(SD.body(13)).foregroundStyle(.secondary)
                    }
                }
                .cameraFrame(padding: 14)

                NavigationLink {
                    PlayerDetailView(report: report, playerKey: player.key) { clip = $0 }
                } label: {
                    HStack {
                        Text("Film numbers: shot chart, plays, movement").font(SD.body(15))
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .hairPanel()
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .navigationTitle(player.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { profile = ProfileStore.load(report, player) }
        .sheet(isPresented: $editing) {
            ProfileEditor(profile: profile, player: player) { new in
                profile = new
                ProfileStore.save(new, report, player)
                onSaved()
            }
        }
        .sheet(item: $clip) { ClipPlayerView(request: $0, locator: GameFocus.shared.locator) }
    }

    private func info(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v.isEmpty ? "–" : v).font(SD.score(17).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(l.uppercased()).font(SD.mono(11, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line, lineWidth: 1))
    }
}

/// Photo, position, height, weight, age.
struct ProfileEditor: View {
    @State var profile: PlayerProfile
    let player: ReportPlayer
    var onSave: (PlayerProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pick: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        PlayerFace(player: player, profile: profile, size: 72)
                        VStack(alignment: .leading, spacing: 6) {
                            PhotosPicker("Choose photo", selection: $pick, matching: .images)
                            if profile.photo != nil { Button("Remove photo", role: .destructive) { profile.photo = nil } }
                        }
                    }
                } footer: {
                    Text("Stays on this device. For players under 13, use initials instead of a photo.")
                }
                Section {
                    Picker("Position", selection: $profile.position) {
                        ForEach(["", "PG", "SG", "SF", "PF", "C", "G", "F"], id: \.self) { Text($0.isEmpty ? "—" : $0).tag($0) }
                    }
                    TextField("Height (6'1\")", text: $profile.height)
                    TextField("Weight (lb)", text: $profile.weight).keyboardType(.numberPad)
                    TextField("Age", text: $profile.age).keyboardType(.numberPad)
                }
            }
            .navigationTitle("Player card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(profile); dismiss() } }
            }
            .onChange(of: pick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        profile.photo = Self.square(img, 256)
                    }
                }
            }
        }
    }

    /// Center-cropped square JPEG, small enough for UserDefaults.
    static func square(_ img: UIImage, _ side: CGFloat) -> Data? {
        let m = min(img.size.width, img.size.height)
        let crop = CGRect(x: (img.size.width - m) / 2, y: (img.size.height - m) / 2, width: m, height: m)
        let r = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let out = r.image { _ in
            img.draw(in: CGRect(x: -crop.minX * side / m, y: -crop.minY * side / m, width: img.size.width * side / m, height: img.size.height * side / m))
        }
        return out.jpegData(compressionQuality: 0.82)
    }
}

import SwiftUI

// The v6 screen layout, shared by both apps and the watch:
//   status bar, header (SCOPED mark + mono label, 28 pt title, at most two icon buttons),
//   content, ONE main button above the tabs (the most common next step), tabs.
// Other actions are second (outline) buttons or live in a menu.

// MARK: - SCOPED mark

/// The SCOPED mark: the four element colors as four small dots. The app's own element is a
/// wider pill; SCOPED Vision (no element) adds an orange ball pill at the end.
struct SDMark: View {
    var size: CGFloat = 6

    var body: some View {
        HStack(spacing: 3) {
            ForEach(SD.Playstyle.allCases) { element in
                Capsule()
                    .fill(element.color)
                    .frame(width: element == SD.appElement ? size * 2 : size, height: size)
            }
            if SD.appElement == nil {
                Capsule().fill(SD.ball).frame(width: size * 2, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Header

/// The one header: the SCOPED mark and a mono kicker over a 28 pt Inter 800 title,
/// with at most two icon buttons on the right (use `SDIconButton`, or a `Menu` with an `SDIconLabel`).
struct SDHeader<Trailing: View>: View {
    let kicker: String
    let title: String
    var onInk: Bool
    @ViewBuilder var trailing: Trailing

    init(_ title: String, kicker: String, onInk: Bool, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.kicker = kicker
        self.onInk = onInk
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    SDMark()
                    Text("// " + kicker.lowercased())
                        .font(SD.mono(11))
                        .foregroundStyle(onInk ? SD.mutedOnInk : SD.mutedOnPaper)
                        .lineLimit(1)
                }
                Text(title)
                    .font(SD.title(28))
                    .foregroundStyle(onInk ? SD.paper : SD.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { trailing }
        }
        .padding(.horizontal, SD.margin)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SDHeader where Trailing == EmptyView {
    init(_ title: String, kicker: String, onInk: Bool) {
        self.init(title, kicker: kicker, onInk: onInk) { EmptyView() }
    }
}

// MARK: - Icon buttons

/// The look of a 44 pt round icon button: an outline circle with the icon.
/// Use it as a `Menu` label; `SDIconButton` wraps it in a button.
struct SDIconLabel: View {
    let systemImage: String
    var onInk: Bool
    var filled = false

    init(_ systemImage: String, onInk: Bool, filled: Bool = false) {
        self.systemImage = systemImage
        self.onInk = onInk
        self.filled = filled
    }

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(filled ? (onInk ? SD.ink : SD.paper) : (onInk ? SD.paper : SD.ink))
            .frame(width: SD.minTouch, height: SD.minTouch)
            .background(filled ? (onInk ? SD.paper : SD.ink) : Color.clear, in: Circle())
            .overlay(Circle().stroke(filled ? Color.clear : (onInk ? SD.inkLine : SD.paperLine), lineWidth: 1.5))
            .contentShape(Circle())
    }
}

/// A header icon button (at most two per header).
struct SDIconButton: View {
    let systemImage: String
    let label: String
    var onInk: Bool
    let action: () -> Void

    init(_ label: String, systemImage: String, onInk: Bool, action: @escaping () -> Void) {
        self.label = label
        self.systemImage = systemImage
        self.onInk = onInk
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            SDIconLabel(systemImage, onInk: onInk)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Buttons

/// The v6 buttons. Main: the opposite of the ground (ink on paper, paper on ink), one per screen,
/// 52 tall, its icon in the app accent. Second: an outline, 44 tall. Live: ball orange, only for
/// Record and Go live. End: a red outline, only for end or delete.
struct SDButtonStyle: ButtonStyle {
    enum Kind { case main, second, live, end }

    var kind: Kind
    var onInk: Bool
    var height: CGFloat?

    init(_ kind: Kind = .main, onInk: Bool = true, height: CGFloat? = nil) {
        self.kind = kind
        self.onInk = onInk
        self.height = height
    }

    /// Older call sites: primary is the main button, otherwise a second (outline) button.
    init(primary: Bool, onInk: Bool = true) {
        self.init(primary ? .main : .second, onInk: onInk)
    }

    func makeBody(configuration: Configuration) -> some View {
        SDButtonBody(configuration: configuration, kind: kind, onInk: onInk,
                     height: height ?? (kind == .main ? SD.buttonHeight : SD.controlHeight))
    }
}

private struct SDButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: SDButtonStyle.Kind
    let onInk: Bool
    let height: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    private var fill: Color {
        switch kind {
        case .main: onInk ? SD.paper : SD.ink
        case .live: SD.ball
        case .second, .end: Color.clear
        }
    }
    private var text: Color {
        switch kind {
        case .main: onInk ? SD.ink : SD.paper
        case .live: SD.ink
        case .second: onInk ? SD.paper : SD.ink
        case .end: onInk ? SD.endOnInk : SD.endOnPaper
        }
    }
    private var outline: Color {
        switch kind {
        case .main, .live: Color.clear
        case .second: onInk ? SD.inkLine : SD.paperLine
        case .end: onInk ? SD.endOnInk : SD.endOnPaper
        }
    }
    /// The main button's icon carries the app accent; other buttons keep one color.
    private var icon: Color {
        guard kind == .main else { return text }
        return onInk ? SD.accentOnPaper : SD.accent
    }

    var body: some View {
        configuration.label
            .labelStyle(SDButtonLabelStyle(iconColor: icon))
            .font(SD.body(15, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(text)
            .background(fill, in: RoundedRectangle(cornerRadius: SD.corner))
            .overlay(RoundedRectangle(cornerRadius: SD.corner).stroke(outline, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: SD.corner))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
    }
}

/// Icon and title side by side, the icon in its own color.
struct SDButtonLabelStyle: LabelStyle {
    var iconColor: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.foregroundStyle(iconColor)
            configuration.title
        }
    }
}

/// The one main button of a screen: the most common next step.
struct SDMainButton: View {
    let title: String
    var systemImage: String?
    var onInk: Bool
    var live = false
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, onInk: Bool, live: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.onInk = onInk
        self.live = live
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(title)
            }
        }
        .buttonStyle(SDButtonStyle(live ? .live : .main, onInk: onInk, height: SD.buttonHeight))
    }
}

extension View {
    /// Puts the screen's one main button above the tab bar, on the screen's ground.
    func sdMainButton<Content: View>(onInk: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            content()
                .padding(.horizontal, SD.margin)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .background(onInk ? SD.ink : SD.paper)
        }
    }
}

// MARK: - Rows

/// A list row from the kit: a 34 pt icon tile, a title and a quiet line under it.
struct SDListRow<Trailing: View>: View {
    let systemImage: String
    let title: String
    var subtitle: String = ""
    var onInk: Bool
    @ViewBuilder var trailing: Trailing

    init(_ title: String, subtitle: String = "", systemImage: String, onInk: Bool, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.onInk = onInk
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(onInk ? SD.paper : SD.ink)
                .frame(width: 34, height: 34)
                .background(onInk ? SD.inkRaised : SD.paperSunk, in: RoundedRectangle(cornerRadius: SD.cornerMedium))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(SD.body(15, weight: .semibold)).foregroundStyle(onInk ? SD.paper : SD.ink).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(SD.body(13)).foregroundStyle(onInk ? SD.mutedOnInk : SD.mutedOnPaper).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

extension SDListRow where Trailing == EmptyView {
    init(_ title: String, subtitle: String = "", systemImage: String, onInk: Bool) {
        self.init(title, subtitle: subtitle, systemImage: systemImage, onInk: onInk) { EmptyView() }
    }
}

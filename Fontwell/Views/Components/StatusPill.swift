import SwiftUI

// MARK: - Status pill

/// A font's state as a pill (owner decision, 14 Nov 2026). On is a solid ink pill with a green
/// mark; everything else is an empty outlined pill. Each state has its own mark and word, and
/// on and off differ by fill, so it never depends on colour. The mark sits on the pill's own
/// ink, never on the band, so it reads the same on every band colour.
///
/// Band colours are random and mean nothing; the green mark is the one colour in the window
/// that does.
struct StatusPill: View {
    var status: FontStatus
    /// On an ink surface (a selected list row), where the pill swaps to paper.
    var onInk = false
    /// What a click does; nil draws the pill as plain status.
    var toggle: FontStatus.Toggle? = nil
    var action: () -> Void = {}

    static let height: CGFloat = 24

    var body: some View {
        if let toggle {
            Button(action: action) { EmptyView() }
                .buttonStyle(StatusPillButtonStyle(status: status, onInk: onInk))
                .fwHelp(Self.help(status, toggle: toggle))
                .accessibilityLabel(Text(status.title))
                .accessibilityHint(Text(toggle == .activate ? "Activates the font" : "Deactivates the font"))
        } else {
            StatusPillBody(status: status, onInk: onInk)
                .fwHelp(status.detail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(status.title))
                .accessibilityHint(Text(status.detail))
        }
    }

    /// The tooltip: what the state means, and what a click does.
    static func help(_ status: FontStatus, toggle: FontStatus.Toggle?) -> String {
        switch toggle {
        case .activate: status.detail + " " + String(localized: "Click to activate.")
        case .deactivate: status.detail + " " + String(localized: "Click to deactivate.")
        case nil: status.detail
        }
    }
}

private struct StatusPillButtonStyle: ButtonStyle {
    var status: FontStatus
    var onInk: Bool

    func makeBody(configuration: Configuration) -> some View {
        StatusPillHover(status: status, onInk: onInk, isPressed: configuration.isPressed)
    }
}

private struct StatusPillHover: View {
    var status: FontStatus
    var onInk: Bool
    var isPressed: Bool
    @State private var isHovered = false

    var body: some View {
        StatusPillBody(status: status, onInk: onInk, emphasis: isPressed ? 2 : (isHovered ? 1 : 0))
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

private struct StatusPillBody: View {
    var status: FontStatus
    var onInk: Bool
    /// 0 at rest, 1 under the pointer, 2 while pressed.
    var emphasis = 0

    var body: some View {
        // On an ink row the pill is drawn in the row's paper; anywhere else in ink.
        let ink = onInk ? Palette.onInk : Palette.ink
        let paper = onInk ? Palette.ink : Palette.onInk
        let text = status.isOn ? paper : ink
        let markColor = status.isOn && !status.isLocked ? (onInk ? Palette.success : Palette.successOnInk) : text
        HStack(spacing: 6) {
            StatusMark(mark: status.mark, color: markColor)
            Text(status.title)
                .font(.fw(.small, status.isOn ? .bold : .medium))
                .foregroundStyle(text)
                .lineLimit(1)
        }
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .frame(height: StatusPill.height)
        .background {
            if status.isOn {
                Capsule().fill(ink)
                    .overlay(Capsule().fill(paper.opacity(emphasis == 0 ? 0 : (emphasis == 1 ? 0.16 : 0.28))))
            } else {
                Capsule().fill(ink.opacity(emphasis == 0 ? 0 : (emphasis == 1 ? 0.1 : 0.18)))
                    .overlay(PillOutline(lineWidth: 1.2).stroke(onInk ? ink.opacity(0.7) : Palette.statusLine, lineWidth: 1.2))
            }
        }
        .fixedSize()
    }
}

/// A capsule's outline, drawn inside its frame as one path.
private struct PillOutline: Shape {
    var lineWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        return Path(roundedRect: inset, cornerRadius: inset.height / 2, style: .circular)
    }
}

/// The shape before the word: a dot (on), a ring (off), half a dot (some styles on), a dot in
/// a ring (until quit), a lock, a warning triangle, a question mark or an eye.
struct StatusMark: View {
    var mark: FontStatus.Mark
    var color: Color

    var body: some View {
        Group {
            switch mark {
            case .dot:
                Circle().fill(color).frame(width: 9, height: 9)
            case .ring:
                Circle().strokeBorder(color, lineWidth: 1.5).frame(width: 9, height: 9)
            case .halfDot:
                Circle().strokeBorder(color, lineWidth: 1.5)
                    .background(Circle().fill(color).mask(alignment: .leading) { Rectangle().frame(width: 4.5) })
                    .frame(width: 9, height: 9)
            case .dotInRing:
                Circle().strokeBorder(color, lineWidth: 1.2)
                    .overlay(Circle().fill(color).padding(2.8))
                    .frame(width: 10, height: 10)
            case .lock:
                IndexGlyph("lock.closed", size: 12).foregroundStyle(color)
            case .triangle:
                IndexGlyph("exclamationmark.triangle", size: 12).foregroundStyle(color)
            case .question:
                IndexGlyph("questionmark", size: 12).foregroundStyle(color)
            case .eye:
                IndexGlyph("eye", size: 12).foregroundStyle(color)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The pill for some faces

/// The status pill for a family's or a style's faces. A click turns them on or off (owner
/// decision, 14 Nov 2026); states Fontwell can't change (System, Installed, Preview only,
/// Missing) are plain status. Further clicks are ignored until the change has landed.
struct FontStatusPill: View {
    var faces: [FontFace]
    var onInk = false
    /// False where another control beside the pill already turns the font on and off.
    var isInteractive = true

    @Environment(AppModel.self) private var model
    @State private var isBusy = false

    var body: some View {
        let status = FontStatus(faces.map { model.activation.state(for: $0) })
        let switchable = isInteractive ? Self.switchable(faces) : []
        let toggle = FontStatus.toggle(for: switchable.map { model.activation.state(for: $0) })
        StatusPill(status: status, onInk: onInk, toggle: toggle) {
            guard !isBusy, let toggle else { return }
            isBusy = true
            Task {
                switch toggle {
                case .activate: await model.activation.activate(switchable)
                case .deactivate: await model.activation.deactivate(switchable)
                }
                isBusy = false
            }
        }
    }

    /// The faces Fontwell can turn on and off: not web fonts, macOS's own or Adobe's.
    static func switchable(_ faces: [FontFace]) -> [FontFace] {
        faces.filter { $0.format.canActivate && $0.location != .system && $0.location != .adobe }
    }
}

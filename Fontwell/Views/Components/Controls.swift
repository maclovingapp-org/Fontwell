import AppKit
import SwiftUI

// MARK: - Fontwell's own controls (owner, 12 Nov 2026)
//
// No macOS control shows inside Fontwell: dropdown menus, dialogs, sheets, lists, progress,
// tooltips, the date and colour pickers are all drawn here in the Bands look. What stays native:
// the menu bar, right-click menus, and the Open and Save panels. `docs/design-system.md` has the
// rules; `ComponentGallery` (Debug) shows every control in Light and Dark.

// MARK: - Popup windows

/// Holds the AppKit view under a SwiftUI control, so a popup can open next to it.
@MainActor
final class FWAnchorBox {
    weak var view: NSView?
}

struct FWAnchorReader: NSViewRepresentable {
    let box: FWAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}

/// A borderless panel for menus, tooltips and the date and colour pickers.
final class FWPopupPanel: NSPanel {
    var acceptsKey = true
    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }
}

/// A floating Fontwell panel anchored to a control: opens below it (above when there is no
/// room), closes on Escape, a click elsewhere or when the app goes to the background.
@MainActor
final class FWPopup {
    /// Room around the content for its shadow.
    static let shadowMargin: CGFloat = 18

    private let panel: FWPopupPanel
    private weak var parent: NSWindow?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private let onClose: () -> Void
    private var isClosed = false

    /// Shows `content` next to `anchor`. `takesKey` lets the panel handle the keyboard (menus,
    /// pickers); tooltips don't. `keyHandler` sees key presses first and returns true to eat them.
    init<Content: View>(anchor: NSView, takesKey: Bool, followsPointer: Bool = false, gap: CGFloat = 6,
                        keyHandler: ((NSEvent) -> Bool)? = nil, onClose: @escaping () -> Void,
                        @ViewBuilder content: () -> Content) {
        self.onClose = onClose
        parent = anchor.window
        panel = FWPopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.acceptsKey = takesKey
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.ignoresMouseEvents = !takesKey && !followsPointer ? true : false
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.appearance = anchor.window?.effectiveAppearance
        let hosting = NSHostingView(rootView: content()
            .fontwellDesign()
            .padding(Self.shadowMargin))
        hosting.sizingOptions = [.intrinsicContentSize]
        panel.contentView = hosting
        let size = hosting.fittingSize
        panel.setContentSize(size)
        panel.setFrameOrigin(Self.origin(for: size, anchor: anchor, gap: gap, followsPointer: followsPointer))
        if takesKey {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFront(nil)
        }

        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak panel] event in
            if event.window !== panel { MainActor.assumeIsolated { self?.close() } }
            return event
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } as Any)
        if takesKey {
            monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak panel] event in
                guard event.window === panel else { return event }
                if event.keyCode == 53 { MainActor.assumeIsolated { self?.close() }; return nil }
                if let keyHandler, MainActor.assumeIsolated({ keyHandler(event) }) { return nil }
                return event
            } as Any)
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
        if let parent {
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let wasKey = panel.isKeyWindow
        panel.orderOut(nil)
        if wasKey { parent?.makeKey() }
        onClose()
    }

    private static func origin(for size: NSSize, anchor: NSView, gap: CGFloat, followsPointer: Bool) -> NSPoint {
        guard let window = anchor.window else { return .zero }
        let margin = shadowMargin
        let rect: NSRect
        if followsPointer {
            let mouse = NSEvent.mouseLocation
            rect = NSRect(x: mouse.x, y: mouse.y - 18, width: 1, height: 18)
        } else {
            rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        }
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        var x = rect.minX - margin
        // Keep it on screen: line up with the anchor's trailing edge when it would overflow.
        if x + size.width > screen.maxX { x = rect.maxX - size.width + margin }
        x = max(screen.minX, x)
        var y = rect.minY - gap - size.height + margin
        if y < screen.minY { y = rect.maxY + gap - margin }
        return NSPoint(x: x, y: y)
    }
}

// MARK: - Menus

/// One line in a Fontwell menu.
struct FWMenuEntry: Identifiable {
    enum Kind {
        case item(title: String, glyph: String?, shortcut: String?, isChecked: Bool, isDestructive: Bool, isEnabled: Bool, action: @MainActor () -> Void)
        case submenu(title: String, glyph: String?, entries: [FWMenuEntry])
        case header(String)
        case divider
    }

    let id = UUID()
    var kind: Kind

    var isSelectable: Bool {
        switch kind {
        case .item(_, _, _, _, _, let enabled, _): enabled
        case .submenu: true
        default: false
        }
    }

    var title: String {
        switch kind {
        case .item(let title, _, _, _, _, _, _), .submenu(let title, _, _), .header(let title): title
        case .divider: ""
        }
    }
}

/// A menu item: a title, an optional check mark, glyph and shortcut, and its action.
func FWMenuItem(_ title: String, glyph: String? = nil, shortcut: String? = nil, checked: Bool = false,
                destructive: Bool = false, enabled: Bool = true, action: @escaping @MainActor () -> Void) -> FWMenuEntry {
    FWMenuEntry(kind: .item(title: title, glyph: glyph, shortcut: shortcut, isChecked: checked, isDestructive: destructive, isEnabled: enabled, action: action))
}

/// An on/off menu item: shows a check mark when on and flips the binding.
func FWMenuToggle(_ title: String, isOn: Binding<Bool>, shortcut: String? = nil, enabled: Bool = true) -> FWMenuEntry {
    FWMenuItem(title, shortcut: shortcut, checked: isOn.wrappedValue, enabled: enabled) { isOn.wrappedValue.toggle() }
}

func FWMenuSubmenu(_ title: String, glyph: String? = nil, @FWMenuBuilder _ entries: () -> [FWMenuEntry]) -> FWMenuEntry {
    FWMenuEntry(kind: .submenu(title: title, glyph: glyph, entries: entries()))
}

func FWMenuHeader(_ title: String) -> FWMenuEntry { FWMenuEntry(kind: .header(title)) }
func FWMenuDivider() -> FWMenuEntry { FWMenuEntry(kind: .divider) }

@resultBuilder
enum FWMenuBuilder {
    static func buildExpression(_ entry: FWMenuEntry) -> [FWMenuEntry] { [entry] }
    static func buildExpression(_ entries: [FWMenuEntry]) -> [FWMenuEntry] { entries }
    static func buildBlock(_ parts: [FWMenuEntry]...) -> [FWMenuEntry] { parts.flatMap { $0 } }
    static func buildOptional(_ part: [FWMenuEntry]?) -> [FWMenuEntry] { part ?? [] }
    static func buildEither(first part: [FWMenuEntry]) -> [FWMenuEntry] { part }
    static func buildEither(second part: [FWMenuEntry]) -> [FWMenuEntry] { part }
    static func buildArray(_ parts: [[FWMenuEntry]]) -> [FWMenuEntry] { parts.flatMap { $0 } }
    static func buildLimitedAvailability(_ part: [FWMenuEntry]) -> [FWMenuEntry] { part }
}

/// The keyboard state of an open menu: which row is highlighted and which submenus are open.
@MainActor @Observable
final class FWMenuModel {
    var entries: [FWMenuEntry]
    var highlighted: UUID?
    var expanded: Set<UUID> = []
    var dismiss: () -> Void = {}
    private var typed = ""
    private var typedAt = Date.distantPast

    init(entries: [FWMenuEntry]) {
        self.entries = entries
    }

    /// Rows in display order with their indent level, submenus opened inline.
    var rows: [(entry: FWMenuEntry, level: Int)] {
        var result: [(FWMenuEntry, Int)] = []
        func add(_ entries: [FWMenuEntry], _ level: Int) {
            for entry in entries {
                result.append((entry, level))
                if case .submenu(_, _, let children) = entry.kind, expanded.contains(entry.id) { add(children, level + 1) }
            }
        }
        add(entries, 0)
        return result
    }

    func activate(_ entry: FWMenuEntry) {
        switch entry.kind {
        case .item(_, _, _, _, _, let enabled, let action):
            guard enabled else { return }
            dismiss()
            action()
        case .submenu:
            if expanded.contains(entry.id) { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
            highlighted = entry.id
        default: break
        }
    }

    /// Up and Down move, Return and Space choose, Right and Left open and close submenus, and
    /// typing jumps to the first item starting with what you typed.
    func handle(_ event: NSEvent) -> Bool {
        let selectable = rows.map(\.entry).filter(\.isSelectable)
        let index = selectable.firstIndex { $0.id == highlighted }
        switch event.keyCode {
        case 125: // down
            highlighted = selectable.isEmpty ? nil : selectable[index.map { ($0 + 1) % selectable.count } ?? 0].id
            return true
        case 126: // up
            highlighted = selectable.isEmpty ? nil : selectable[index.map { ($0 - 1 + selectable.count) % selectable.count } ?? selectable.count - 1].id
            return true
        case 36, 76, 49: // return, enter, space
            if let index { activate(selectable[index]) }
            return true
        case 124: // right
            if let index, case .submenu = selectable[index].kind { expanded.insert(selectable[index].id) }
            return true
        case 123: // left
            if let index, case .submenu = selectable[index].kind { expanded.remove(selectable[index].id) }
            return true
        default:
            guard let characters = event.charactersIgnoringModifiers, !characters.isEmpty,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
            typed = Date.now.timeIntervalSince(typedAt) < 1 ? typed + characters : characters
            typedAt = .now
            if let match = selectable.first(where: { $0.title.lowercased().hasPrefix(typed.lowercased()) }) { highlighted = match.id }
            return true
        }
    }
}

/// An open menu: rows on a paper card. The highlighted row is ink with paper text.
struct FWMenuPanel: View {
    @Bindable var model: FWMenuModel
    var minWidth: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.rows, id: \.entry.id) { row in
                rowView(row.entry, level: row.level)
            }
        }
        .padding(6)
        .frame(minWidth: minWidth, alignment: .leading)
        .fixedSize()
        .fwCard(radius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Menu")
        .accessibilityIdentifier("fw-menu")
    }

    @ViewBuilder
    private func rowView(_ entry: FWMenuEntry, level: Int) -> some View {
        switch entry.kind {
        case .divider:
            Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1).padding(.vertical, 5).padding(.horizontal, 6)
        case .header(let title):
            Text(title)
                .font(.fw(.caption, .semibold))
                .foregroundStyle(Palette.ink3)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)
        case .item(let title, let glyph, let shortcut, let checked, let destructive, let enabled, _):
            itemRow(entry, title: title, glyph: glyph, trailing: shortcut, checked: checked, destructive: destructive, enabled: enabled, level: level, chevron: nil)
        case .submenu(let title, let glyph, _):
            itemRow(entry, title: title, glyph: glyph, trailing: nil, checked: false, destructive: false, enabled: true, level: level,
                    chevron: model.expanded.contains(entry.id) ? "chevron.down" : "chevron.right")
        }
    }

    private func itemRow(_ entry: FWMenuEntry, title: String, glyph: String?, trailing: String?, checked: Bool,
                         destructive: Bool, enabled: Bool, level: Int, chevron: String?) -> some View {
        let isHighlighted = model.highlighted == entry.id && enabled
        let ink = isHighlighted ? Palette.onInk : (destructive ? Palette.critical : Palette.ink)
        return Button { model.activate(entry) } label: {
            HStack(spacing: 8) {
                IndexGlyph("checkmark", size: 10)
                    .opacity(checked ? 1 : 0)
                    .frame(width: 12)
                if let glyph { IndexGlyph(glyph, size: 12).frame(width: 14) }
                Text(title)
                    .font(.fw(.body, .medium))
                    .lineLimit(1)
                Spacer(minLength: 18)
                if let trailing {
                    Text(verbatim: trailing)
                        .font(.fwCode(.small))
                        .foregroundStyle(isHighlighted ? Palette.onInk.opacity(0.75) : Palette.ink3)
                }
                if let chevron { IndexGlyph(chevron, size: 9) }
            }
            .padding(.leading, 6 + CGFloat(level) * 14)
            .padding(.trailing, 10)
            .frame(height: 28)
            .foregroundStyle(ink)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isHighlighted ? Palette.ink : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { if $0 && enabled { model.highlighted = entry.id } }
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(title)
        .accessibilityIdentifier("fw-menu-item-\(title)")
    }
}

/// A button that opens a Fontwell menu. Style the label with any button style (a strip pill, a
/// place pill); the menu opens below it.
struct FWMenu<Label: View>: View {
    var minWidth: CGFloat = 200
    var entries: () -> [FWMenuEntry]
    var label: Label

    @State private var anchor = FWAnchorBox()

    init(minWidth: CGFloat = 200, @FWMenuBuilder entries: @escaping () -> [FWMenuEntry], @ViewBuilder label: () -> Label) {
        self.minWidth = minWidth
        self.entries = entries
        self.label = label()
    }

    var body: some View {
        Button {
            open()
        } label: {
            label
        }
        .background(FWAnchorReader(box: anchor))
        .accessibilityHint("Shows a menu")
    }

    // Native menus (owner, 21 Nov 2026): the button keeps Fontwell's look, and a click opens a
    // real NSMenu below it, so macOS draws the menu, its glass, keyboard and VoiceOver.
    private func open() {
        guard let view = anchor.view else { return }
        let menu = FWNativeMenu.make(entries())
        menu.minimumWidth = minWidth
        let point = NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4)
        menu.popUp(positioning: nil, at: point, in: view)
    }
}

/// Builds an NSMenu from Fontwell's menu entries.
@MainActor
enum FWNativeMenu {
    /// Runs a menu entry's action; NSMenuItem keeps a strong reference through `representedObject`.
    @MainActor final class Target: NSObject {
        let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        @objc func run(_ sender: Any?) { action() }
    }

    static func make(_ entries: [FWMenuEntry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries { menu.addItem(item(for: entry)) }
        return menu
    }

    private static func item(for entry: FWMenuEntry) -> NSMenuItem {
        switch entry.kind {
        case .divider:
            return .separator()
        case .header(let title):
            return .sectionHeader(title: title)
        case .submenu(let title, let glyph, let children):
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = glyph.flatMap(image)
            item.submenu = make(children)
            return item
        case .item(let title, let glyph, let shortcut, let checked, let destructive, let enabled, let action):
            let target = Target(action)
            let item = NSMenuItem(title: title, action: #selector(Target.run(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = target
            item.state = checked ? .on : .off
            item.isEnabled = enabled
            item.image = glyph.flatMap(image)
            if destructive {
                item.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.systemRed])
            }
            if let shortcut { applyShortcut(shortcut, to: item) }
            return item
        }
    }

    private static func image(_ glyph: String) -> NSImage? {
        IndexGlyph.symbolName(for: glyph).flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }

    /// "⇧⌘R" → key "r" with Shift and Command, shown on the right as macOS shows shortcuts.
    private static func applyShortcut(_ shortcut: String, to item: NSMenuItem) {
        var modifiers: NSEvent.ModifierFlags = []
        var key = ""
        for character in shortcut {
            switch character {
            case "⌘": modifiers.insert(.command)
            case "⇧": modifiers.insert(.shift)
            case "⌥": modifiers.insert(.option)
            case "⌃": modifiers.insert(.control)
            case " ", "+": continue
            default: key.append(character)
            }
        }
        let named: [String: String] = ["↩": "\r", "⌫": "\u{8}", "Space": " ", "Esc": "\u{1b}", "←": "\u{F702}", "→": "\u{F703}", "↑": "\u{F700}", "↓": "\u{F701}"]
        let equivalent = named[key] ?? (key.count == 1 ? key.lowercased() : "")
        guard !equivalent.isEmpty else { return }
        item.keyEquivalent = equivalent
        item.keyEquivalentModifierMask = modifiers
    }
}

/// A choice from a short list, shown as a pill with the current value; opens a Fontwell menu.
/// A native pop-up button (owner, 21 Nov 2026).
struct FWPicker<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: String)]
    var accessibilityLabel: String = ""

    var body: some View {
        Picker(selection: $selection) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Text(option.title).tag(option.value)
            }
        } label: {
            Text(accessibilityLabel)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}

/// A button drawn like a text field: a paper pill with a hairline (pickers, date and colour wells).
struct FWFieldButtonStyle: ButtonStyle {
    var height: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        FWFieldButton(configuration: configuration, height: height)
    }
}

private struct FWFieldButton: View {
    var configuration: ButtonStyleConfiguration
    var height: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(.fw(.body, .medium))
            .lineLimit(1)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: height)
            .background(Capsule().fill(Palette.surface))
            .overlay(Capsule().fill(Palette.ink.opacity(isHovered || configuration.isPressed ? 0.06 : 0)))
            .overlay(Capsule().strokeBorder(Palette.ink.opacity(0.16), lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

// MARK: - Radio group

/// A short vertical list of choices with round marks (replaces inline pickers).
/// A native radio group (owner, 21 Nov 2026).
struct FWRadioGroup<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: String)]
    var spacing: CGFloat = 8

    var body: some View {
        Picker(selection: $selection) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Text(option.title).tag(option.value)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
    }
}

// MARK: - Cards, dialogs and sheet panels

extension View {
    /// A floating Fontwell card: paper surface, hairline and a soft shadow.
    func fwCard(radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(Palette.surface))
            .overlay(shape.strokeBorder(Palette.ink.opacity(0.12), lineWidth: 1))
            .clipShape(shape)
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
    }
}

/// One action of a dialog.
struct FWDialogAction: Identifiable {
    enum Role {
        case cancel, primary, destructive, secondary

        /// The native button role.
        var buttonRole: ButtonRole? {
            switch self {
            case .cancel: .cancel
            case .destructive: .destructive
            case .primary, .secondary: nil
            }
        }
    }
    let id = UUID()
    var title: String
    var role: Role
    var action: @MainActor () -> Void

    static func cancel(_ title: String = String(localized: "Cancel"), action: @escaping @MainActor () -> Void = {}) -> FWDialogAction {
        FWDialogAction(title: title, role: .cancel, action: action)
    }
    static func primary(_ title: String, action: @escaping @MainActor () -> Void) -> FWDialogAction {
        FWDialogAction(title: title, role: .primary, action: action)
    }
    static func destructive(_ title: String, action: @escaping @MainActor () -> Void) -> FWDialogAction {
        FWDialogAction(title: title, role: .destructive, action: action)
    }
    static func secondary(_ title: String, action: @escaping @MainActor () -> Void) -> FWDialogAction {
        FWDialogAction(title: title, role: .secondary, action: action)
    }
}

/// A confirmation or alert: title, message and pill buttons, the default on the right.
/// Return chooses the primary (or destructive) action; Escape cancels.
struct FWDialogCard: View {
    var title: String
    var message: String?
    var actions: [FWDialogAction]
    var dismiss: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.fw(size: 17, .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let message, !message.isEmpty {
                Text(message)
                    .font(.fw(.body))
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ForEach(actions) { action in
                    button(for: action)
                }
            }
            .padding(.top, 8)
        }
        .padding(22)
        .frame(width: 380, alignment: .leading)
        .fwCard(radius: 20)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("fw-dialog")
    }

    @ViewBuilder
    private func button(for action: FWDialogAction) -> some View {
        let run = { dismiss(); action.action() }
        switch action.role {
        case .cancel:
            Button(action.title, action: run).buttonStyle(IndexButtonStyle(kind: .secondary)).keyboardShortcut(.cancelAction)
        case .secondary:
            Button(action.title, action: run).buttonStyle(IndexButtonStyle(kind: .secondary))
        case .primary:
            Button(action.title, action: run).buttonStyle(IndexButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
        case .destructive:
            Button(action.title, action: run).buttonStyle(FWDestructiveButtonStyle()).keyboardShortcut(.defaultAction)
        }
    }
}

/// A solid red pill for actions that delete or remove.
struct FWDestructiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FWDestructiveButton(configuration: configuration)
    }
}

private struct FWDestructiveButton: View {
    var configuration: ButtonStyleConfiguration
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        configuration.label
            .font(.fw(.body, .semibold))
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(minHeight: Ink.controlHeight)
            // White on the deep red of Light Mode, near-black on the lighter red of Dark Mode.
            .foregroundStyle(colorScheme == .dark ? Palette.paper : Color.white)
            .background(Capsule().fill(Palette.critical.opacity(configuration.isPressed ? 0.75 : 1)))
            .contentShape(Capsule())
    }
}

/// A sheet's panel: a large paper card with an optional title row and a footer of buttons.
struct FWSheetCard<Content: View>: View {
    var title: String?
    var width: CGFloat?
    var content: Content

    init(title: String? = nil, width: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.width = width
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.fw(size: 20, .semibold))
                    .padding(.horizontal, 24)
                    .padding(.top, 22)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .frame(width: width, alignment: .leading)
        // Inside a native sheet, which draws its own background and corners.
    }
}

// MARK: - Overlays (sheets and dialogs inside the window)

/// What a window shows over its content: sheets and dialogs, last on top.
@MainActor @Observable
final class FWOverlayCenter {
    struct Item: Identifiable {
        let id: UUID
        var content: AnyView
        var onDismiss: () -> Void
        var dismissible: Bool
    }

    var items: [Item] = []
    var isPresenting: Bool { !items.isEmpty }

    func present(id: UUID, dismissible: Bool, onDismiss: @escaping () -> Void, content: AnyView) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].content = content
        } else {
            items.append(Item(id: id, content: content, onDismiss: onDismiss, dismissible: dismissible))
        }
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// Escape: dismisses the top overlay if it allows it.
    func dismissTop() {
        guard let top = items.last, top.dismissible else { return }
        top.onDismiss()
    }

    /// Shows a dialog that is not tied to a view's state (errors, confirmations from models).
    /// A native NSAlert (owner, 21 Nov 2026), as a sheet on the key window when there is one.
    @MainActor
    func alert(title: String, message: String? = nil, actions: [FWDialogAction] = [.primary(String(localized: "OK")) {}]) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message ?? ""
        // The first button is the default (Return): the safe action. Cancel answers Esc.
        let ordered = actions.sorted { rank($0.role) < rank($1.role) }
        for action in ordered {
            let button = alert.addButton(withTitle: action.title)
            if action.role == .destructive { button.hasDestructiveAction = true }
            if action.role == .cancel { button.keyEquivalent = "\u{1b}" }
        }
        let run: (NSApplication.ModalResponse) -> Void = { response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if ordered.indices.contains(index) { ordered[index].action() }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: run)
        } else {
            run(alert.runModal())
        }
    }

    private func rank(_ role: FWDialogAction.Role) -> Int {
        switch role {
        case .primary: 0
        case .secondary: 1
        case .destructive: 2
        case .cancel: 3
        }
    }
}

private struct FWOverlayCenterKey: EnvironmentKey {
    static let defaultValue: FWOverlayCenter? = nil
}

extension EnvironmentValues {
    var fwOverlays: FWOverlayCenter? {
        get { self[FWOverlayCenterKey.self] }
        set { self[FWOverlayCenterKey.self] = newValue }
    }
}

/// The root of a window that can show Fontwell sheets and dialogs.
struct FWOverlayHost: ViewModifier {
    @State private var center = FWOverlayCenter()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.fwOverlays, center)
            .accessibilityHidden(center.isPresenting)
            .overlay {
                if center.isPresenting {
                    ZStack {
                        Color.black.opacity(0.32)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {}
                            .accessibilityHidden(true)
                        ForEach(center.items) { item in
                            item.content
                                .environment(\.fwOverlays, center)
                                .padding(28)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
                        }
                        // Escape closes the top sheet or dialog.
                        Button("Close") { center.dismissTop() }
                            .keyboardShortcut(.cancelAction)
                            .opacity(0)
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true)
                    }
                    .transition(.opacity)
                }
            }
            .animation(Motion.gated(Motion.sheet, reduceMotion: reduceMotion), value: center.items.map(\.id))
    }
}

extension View {
    /// Call at the root of every window (inside its environment) that shows sheets or dialogs.
    func fwOverlayHost() -> some View { modifier(FWOverlayHost()) }

    /// A Fontwell sheet: a panel over the dimmed window. Escape dismisses it unless
    /// `dismissible` is false.
    func fwSheet<Sheet: View>(isPresented: Binding<Bool>, dismissible: Bool = true, onDismiss: (() -> Void)? = nil,
                              @ViewBuilder content: @escaping () -> Sheet) -> some View {
        modifier(FWSheetModifier(isPresented: isPresented, dismissible: dismissible, onDismiss: onDismiss, sheet: content))
    }

    /// A Fontwell sheet for an optional item.
    func fwSheet<Item: Identifiable, Sheet: View>(item: Binding<Item?>, dismissible: Bool = true, onDismiss: (() -> Void)? = nil,
                                                  @ViewBuilder content: @escaping (Item) -> Sheet) -> some View {
        let isPresented = Binding<Bool>(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
        return modifier(FWSheetModifier(isPresented: isPresented, dismissible: dismissible, onDismiss: onDismiss, sheet: {
            Group { if let value = item.wrappedValue { content(value) } }
        }))
    }

    /// A Fontwell confirmation dialog.
    /// A native alert (owner, 21 Nov 2026): macOS draws it. Cancel is the cancel button,
    /// destructive actions get the destructive role, and the safe action stays the default.
    func fwDialog(_ title: String, isPresented: Binding<Bool>, message: String? = nil, actions: [FWDialogAction]) -> some View {
        alert(title, isPresented: isPresented) {
            ForEach(actions) { action in
                Button(action.title, role: action.role.buttonRole) { action.action() }
            }
        } message: {
            if let message { Text(message) }
        }
    }
}

private struct FWSheetModifier<Sheet: View>: ViewModifier {
    @Binding var isPresented: Bool
    var dismissible: Bool
    var onDismiss: (() -> Void)?
    var sheet: () -> Sheet

    @Environment(\.fwOverlays) private var center
    @State private var id = UUID()

    // Native sheets (owner, 21 Nov 2026): macOS presents them, slides them in and draws their
    // glass. The sheet's own `fwDismiss` closes it, as before.
    func body(content: Content) -> some View {
        let binding = $isPresented
        content
            .sheet(isPresented: $isPresented, onDismiss: onDismiss) {
                sheet()
                    .environment(\.fwDismiss, FWDismissAction { binding.wrappedValue = false })
                    .interactiveDismissDisabled(!dismissible)
            }
    }
}

/// Closes the Fontwell sheet a view is shown in: `@Environment(\.fwDismiss) var dismiss`.
struct FWDismissAction {
    var action: @MainActor () -> Void = {}
    @MainActor func callAsFunction() { action() }
}

private struct FWDismissKey: EnvironmentKey {
    static let defaultValue = FWDismissAction()
}

extension EnvironmentValues {
    var fwDismiss: FWDismissAction {
        get { self[FWDismissKey.self] }
        set { self[FWDismissKey.self] = newValue }
    }
}

// MARK: - List rows

/// A row in a Fontwell list: full width, a hairline below, ink with paper text when selected.
struct FWRowModifier: ViewModifier {
    var isSelected: Bool
    var height: CGFloat?
    var showsRule: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .frame(minHeight: height, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(isSelected ? Palette.onInk : Palette.ink)
            .background(isSelected ? Palette.ink : (isHovered ? Palette.ink.opacity(0.05) : Color.clear))
            .overlay(alignment: .bottom) {
                if showsRule && !isSelected { Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1) }
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    func fwRow(isSelected: Bool = false, height: CGFloat? = 40, rule: Bool = true) -> some View {
        modifier(FWRowModifier(isSelected: isSelected, height: height, showsRule: rule))
    }
}

/// A list of Fontwell rows in a scroll view, with an empty message when there are none.
struct FWList<Data: RandomAccessCollection, ID: Hashable, Row: View>: View {
    var data: Data
    var id: KeyPath<Data.Element, ID>
    var empty: String?
    var row: (Data.Element) -> Row

    init(_ data: Data, id: KeyPath<Data.Element, ID>, empty: String? = nil, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data
        self.id = id
        self.empty = empty
        self.row = row
    }

    var body: some View {
        if data.isEmpty, let empty {
            Text(empty)
                .font(.fw(.body))
                .foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(data, id: id) { row($0) }
                }
            }
        }
    }
}

extension FWList where Data.Element: Identifiable, ID == Data.Element.ID {
    init(_ data: Data, empty: String? = nil, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.init(data, id: \.id, empty: empty, row: row)
    }
}

// MARK: - Progress

/// Progress: a thin ink bar when the amount is known, a turning ink arc when it isn't.
struct FWProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            configuration.label?
                .font(.fw(.small, .medium))
                .foregroundStyle(Palette.ink2)
            if let fraction = configuration.fractionCompleted {
                FWProgressBar(fraction: fraction)
            } else {
                FWSpinner()
            }
            configuration.currentValueLabel?
                .font(.fw(.caption))
                .foregroundStyle(Palette.ink3)
        }
    }
}

struct FWProgressBar: View {
    var fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.ink.opacity(0.12))
                Capsule().fill(Palette.ink).frame(width: max(3, geometry.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 3)
        .frame(minWidth: 60)
        .accessibilityElement()
        .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
    }
}

/// A small turning ink arc for work without a known length.
struct FWSpinner: View {
    var size: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 20 updates a second is smooth at this size; a per-frame timeline redrew the chrome
        // 60 to 120 times a second for as long as a job ran (performance, 21 Nov 2026).
        // With Reduce Motion the ring stands still and nothing ticks.
        Group {
            if reduceMotion {
                ring(angle: 0)
            } else {
                TimelineView(.periodic(from: .now, by: 1.0 / 20)) { context in
                    ring(angle: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("In progress")
    }

    private func ring(angle: Double) -> some View {
        ZStack {
            Circle().stroke(Palette.ink.opacity(0.14), lineWidth: 2)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(Palette.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(angle))
        }
    }
}

// MARK: - Tooltips

/// A tooltip's text: a string (a trailing "(⌘L)" shows as a key), a localized key or a Text.
enum FWHelpText {
    case string(String)
    case key(LocalizedStringKey)
    case text(Text)

    var accessibilityText: Text {
        switch self {
        case .string(let string): Text(verbatim: string)
        case .key(let key): Text(key)
        case .text(let text): text
        }
    }

    var isEmpty: Bool {
        if case .string(let string) = self { return string.isEmpty }
        return false
    }
}

/// A tooltip: a small ink capsule with paper text; a trailing "(⌘L)" shows as a key in Geist Mono.
struct FWTooltipBubble: View {
    var content: FWHelpText

    init(text: String) { content = .string(text) }
    init(_ content: FWHelpText) { self.content = content }

    var body: some View {
        HStack(spacing: 8) {
            switch content {
            case .string(let text):
                let (message, keys) = Self.split(text)
                Text(verbatim: message)
                if let keys {
                    Text(verbatim: keys)
                        .font(.fwCode(.caption))
                        .foregroundStyle(Palette.onInk.opacity(0.7))
                }
            case .key(let key): Text(key)
            case .text(let text): text
            }
        }
        .font(.fw(.small, .medium))
        .foregroundStyle(Palette.onInk)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.ink))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
    }

    /// "Go to a place (⌘L)" → ("Go to a place", "⌘L").
    static func split(_ text: String) -> (String, String?) {
        guard text.hasSuffix(")"), let open = text.lastIndex(of: "(") else { return (text, nil) }
        let inner = String(text[text.index(after: open)..<text.index(before: text.endIndex)])
        let modifiers = "⌘⌥⇧⌃←→↑↓⏎⎋"
        guard inner.contains(where: { modifiers.contains($0) }) || inner == "Space" || inner == "Esc" else { return (text, nil) }
        return (text[..<open].trimmingCharacters(in: .whitespaces), inner)
    }
}

private struct FWHelpModifier: ViewModifier {
    var text: FWHelpText
    @State private var anchor = FWAnchorBox()
    @State private var popup: FWPopup?
    @State private var hoverTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .background(FWAnchorReader(box: anchor))
            .onHover { inside in
                hoverTask?.cancel()
                if inside, !text.isEmpty {
                    hoverTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(650))
                        guard !Task.isCancelled, popup == nil, let view = anchor.view, view.window?.isKeyWindow == true else { return }
                        popup = FWPopup(anchor: view, takesKey: false, gap: 8, onClose: { popup = nil }) {
                            FWTooltipBubble(text)
                        }
                    }
                } else {
                    popup?.close()
                }
            }
            .onDisappear { hoverTask?.cancel(); popup?.close() }
            .accessibilityHint(text.accessibilityText)
    }
}

extension View {
    /// Fontwell's tooltip, in place of `.help`.
    // Native tooltips (owner, 21 Nov 2026): macOS draws them, in its own style and timing.
    func fwHelp(_ text: String) -> some View {
        help(text)
    }

    func fwHelp(_ key: LocalizedStringKey) -> some View {
        help(key)
    }

    func fwHelp(_ text: Text) -> some View {
        help(text)
    }
}

// MARK: - Date picker

/// A date as a pill; a click opens a calendar with quick choices.
/// A native date picker (owner, 21 Nov 2026): a field with a calendar pop-up.
struct FWDatePicker: View {
    @Binding var selection: Date
    var accessibilityLabel: String = ""
    var height: CGFloat = 28

    var body: some View {
        DatePicker(selection: $selection, displayedComponents: .date) {
            Text(accessibilityLabel)
        }
        .datePickerStyle(.field)
        .labelsHidden()
        .fixedSize()
    }
}

/// The calendar: quick choices, then a month of days; the chosen day is an ink circle.
struct FWCalendarPanel: View {
    @Binding var selection: Date
    var done: () -> Void = {}
    @State private var month: Date = .now

    private var calendar: Calendar { .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                quick("Today", days: 0)
                quick("7 days ago", days: 7)
                quick("30 days ago", days: 30)
            }
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.fw(.body, .semibold))
                Spacer()
                Button { shift(-1) } label: { IndexGlyph("chevron.left", size: 10) }
                    .buttonStyle(IndexIconButtonStyle(size: 24))
                    .accessibilityLabel("Previous month")
                Button { shift(1) } label: { IndexGlyph("chevron.right", size: 10) }
                    .buttonStyle(IndexIconButtonStyle(size: 24))
                    .accessibilityLabel("Next month")
            }
            let columns = Array(repeating: GridItem(.fixed(30), spacing: 2), count: 7)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.fw(.caption, .semibold)).foregroundStyle(Palette.ink3).frame(height: 20)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day {
                        let isOn = calendar.isDate(day, inSameDayAs: selection)
                        let isToday = calendar.isDateInToday(day)
                        Button {
                            selection = day
                            done()
                        } label: {
                            Text(day.formatted(.dateTime.day()))
                                .font(.fw(.small, isOn || isToday ? .semibold : .regular))
                                .frame(width: 30, height: 28)
                                .foregroundStyle(isOn ? Palette.onInk : Palette.ink)
                                .background(Circle().fill(isOn ? Palette.ink : .clear).frame(width: 28, height: 28))
                                .overlay(Circle().strokeBorder(isToday && !isOn ? Palette.ink.opacity(0.4) : .clear, lineWidth: 1).frame(width: 28, height: 28))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.formatted(date: .long, time: .omitted))
                        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                    } else {
                        Color.clear.frame(width: 30, height: 28)
                    }
                }
            }
        }
        .padding(14)
        .fixedSize()
        .fwCard(radius: 16)
        .onAppear { month = selection }
        .accessibilityIdentifier("fw-calendar")
    }

    private func quick(_ title: LocalizedStringKey, days: Int) -> some View {
        Button(title) {
            selection = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: .now)) ?? .now
            done()
        }
        .buttonStyle(StripPillStyle())
    }

    private func shift(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private var days: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let start = interval.start
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        return Array(repeating: nil, count: lead) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

// MARK: - Colour picker

/// A colour as a round swatch in a pill; a click opens Bands swatches and a hex field.
/// A native colour well (owner, 21 Nov 2026).
struct FWColorWell: View {
    @Binding var selection: Color
    var accessibilityLabel: String = ""

    var body: some View {
        ColorPicker(selection: $selection, supportsOpacity: false) {
            Text(accessibilityLabel)
        }
        .labelsHidden()
    }
}

/// Swatches from the Bands palette, then a hex field for any colour.
struct FWSwatchPanel: View {
    @Binding var selection: Color
    @State private var hex = ""
    @FocusState private var hexFocused: Bool

    static var swatches: [Color] {
        var seen = Set<String>()
        return ([Palette.ink, Palette.paper, Color.white, Color.black]
            + FontCategory.allCases.map { Palette.band(for: $0, alternate: false) })
            .filter { seen.insert($0.fwHex).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let columns = Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Array(Self.swatches.enumerated()), id: \.offset) { _, swatch in
                    let isOn = swatch.fwHex == selection.fwHex
                    Button {
                        selection = swatch
                        hex = swatch.fwHex
                    } label: {
                        Circle().fill(swatch)
                            .overlay(Circle().strokeBorder(Palette.ink.opacity(0.2), lineWidth: 1))
                            .padding(isOn ? 3 : 0)
                            .overlay(Circle().strokeBorder(isOn ? Palette.ink : .clear, lineWidth: 2))
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.fwHex)
                    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                }
            }
            HStack(spacing: 8) {
                Text(verbatim: "#").font(.fwCode(.body)).foregroundStyle(Palette.ink3)
                TextField("Hex", text: $hex)
                    .textFieldStyle(.plain)
                    .font(.fwCode(.body))
                    .focused($hexFocused)
                    .onSubmit(apply)
                    .fwField(isFocused: hexFocused, height: 28)
                    .frame(width: 120)
                    .accessibilityLabel("Hex colour")
            }
        }
        .padding(14)
        .fixedSize()
        .fwCard(radius: 16)
        .onAppear { hex = String(selection.fwHex.dropFirst()) }
        .accessibilityIdentifier("fw-colors")
    }

    private func apply() {
        if let color = Color(fwHex: hex) { selection = color }
    }
}

extension Color {
    /// "#1A1A1A" in sRGB.
    var fwHex: String {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .black
        return String(format: "#%02X%02X%02X", Int(round(color.redComponent * 255)), Int(round(color.greenComponent * 255)), Int(round(color.blueComponent * 255)))
    }

    init?(fwHex: String) {
        let digits = fwHex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        self.init(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Popovers

private struct FWPopoverModifier<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    var takesKey: Bool
    var panel: () -> Panel

    // Native popovers (owner, 21 Nov 2026): macOS draws the glass bubble and its arrow, and
    // closes it on a click outside or Esc.
    func body(content: Content) -> some View {
        content
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                panel()
            }
    }
}

extension View {
    /// A Fontwell popover: `panel` on a paper card below this view (above when there is no
    /// room). Escape, a click elsewhere or setting `isPresented` to false closes it.
    func fwPopover<Panel: View>(isPresented: Binding<Bool>, takesKey: Bool = true, @ViewBuilder panel: @escaping () -> Panel) -> some View {
        modifier(FWPopoverModifier(isPresented: isPresented, takesKey: takesKey, panel: panel))
    }
}

// MARK: - First focus

extension View {
    /// Puts the cursor in this field when its sheet or panel opens, as a system sheet would.
    /// Setting focus on appear is too early on macOS, so it tries a few times.
    func fwInitialFocus(_ focus: FocusState<Bool>.Binding) -> some View {
        task {
            for delay in [0, 50, 150, 400] {
                try? await Task.sleep(for: .milliseconds(delay))
                if Task.isCancelled || focus.wrappedValue { return }
                focus.wrappedValue = true
            }
        }
    }
}

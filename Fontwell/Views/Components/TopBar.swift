import AppKit
import SwiftUI

/// Window metrics shared by the main window's frame, sidebar and top bar.
enum Metrics {
    static let barControlHeight: CGFloat = 36
    /// The translucent margin around the container card (top, right and bottom).
    static let containerMargin: CGFloat = 12
    static let containerRadius: CGFloat = Ink.radius
    static let sidebarWidth: CGFloat = 228
    /// Sidebar content starts below the window's traffic lights.
    static let trafficLightsInset: CGFloat = 46
    static let sidebarRowHeight: CGFloat = 28
    /// The narrowest the card can get: every top-bar control still fits without clipping.
    static let cardMinimumWidth: CGFloat = 910
}

/// The bar across the top of the content card: Fontwell's own controls on the card, separated
/// from the content by an ink rule. No glass and no system toolbar.
struct TopBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
    }
}

/// A group of round bar buttons on one grey pill.
struct BarGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(3)
            .background(Capsule().fill(Palette.field))
    }
}

/// A round button inside a `BarGroup`: an icon on the pill, black when on.
struct BarButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        IndexIconButtonStyle(isOn: isOn, size: 34).makeBody(configuration: configuration)
    }
}

/// An icon-only bar button.
struct BarIconButton: View {
    var title: String
    var symbol: String
    var isOn = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            IndexGlyph(symbol)
                .accessibilityLabel(title)
        }
        .buttonStyle(BarButtonStyle(isOn: isOn))
        .fwHelp(title)
    }
}

/// The search pill: a magnifier, plain text, a clear button and the ⌘F hint, drawn as a
/// Fontwell field (`.fwField`). A plain text field (not `.searchable`, which needs the system
/// toolbar), so ⌘F focuses it through `focus`.
struct BarSearchField: View {
    @Binding var text: String
    var prompt: LocalizedStringKey
    var focus: FocusState<Bool>.Binding
    var onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            IndexGlyph("magnifyingglass", size: 16)
                .foregroundStyle(Palette.ink2)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.fw(.body))
                .focused(focus)
                .onSubmit(onSubmit)
                .accessibilityIdentifier("search-field")
            if !text.isEmpty {
                Button { text = "" } label: {
                    IndexGlyph("xmark", size: 11)
                        .foregroundStyle(Palette.ink2)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Palette.track))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            KeyHint("⌘F")
        }
        .padding(.leading, 2)
        .padding(.trailing, -6)
        .fwField(isFocused: focus.wrappedValue, height: Ink.barControlHeight)
        .frame(minWidth: 180, idealWidth: 380, maxWidth: 460)
    }
}

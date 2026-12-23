import SwiftUI

/// Active filters as removable tokens, plus the search scope and Reset All.
struct FilterTokenBar: View {
    @Bindable var state: WorkspaceState
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tokens, id: \.id) { token in
                        FilterToken(title: token.title, systemImage: token.symbol, remove: token.remove)
                    }
                }
                .padding(.vertical, 2)
            }
            if !state.filters.isEmpty {
                Button("Reset All") { Motion.withGated(Motion.panel) { state.resetFilters() } }
                    .buttonStyle(IndexButtonStyle(kind: .quiet))
                    .accessibilityIdentifier("reset-filters")
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Active filters")
        .accessibilityIdentifier("filter-tokens")
    }

    private struct Token {
        var id: String
        var title: String
        var symbol: String
        var remove: () -> Void
    }

    private var tokens: [Token] {
        var result: [Token] = []
        let filters = state.filters
        for value in filters.activation.sorted(by: { $0.rawValue < $1.rawValue }) {
            result.append(Token(id: "a-\(value.rawValue)", title: value.title, symbol: value.symbolName) { state.filters.activation.remove(value) })
        }
        for value in filters.categories.sorted(by: { $0.rawValue < $1.rawValue }) {
            result.append(Token(id: "c-\(value.rawValue)", title: value.displayName, symbol: "textformat.alt") { state.filters.categories.remove(value) })
        }
        if let range = filters.weightRange {
            result.append(Token(id: "weight", title: String(localized: "Weight \(Int(range.lowerBound))–\(Int(range.upperBound))"), symbol: "bold") { state.filters.weightRange = nil })
        }
        if let range = filters.widthRange {
            result.append(Token(id: "width", title: String(localized: "Width \(Int(range.lowerBound))–\(Int(range.upperBound))"), symbol: "arrow.left.and.right") { state.filters.widthRange = nil })
        }
        if filters.italic != .any {
            result.append(Token(id: "italic", title: filters.italic.title, symbol: "italic") { state.filters.italic = .any })
        }
        if let band = filters.xHeightBand {
            result.append(Token(id: "xheight", title: band.title, symbol: "textformat.size") { state.filters.xHeightBand = nil })
        }
        for value in filters.formats.sorted(by: { $0.rawValue < $1.rawValue }) {
            result.append(Token(id: "f-\(value.rawValue)", title: value.shortName, symbol: "doc") { state.filters.formats.remove(value) })
        }
        for value in filters.sources.sorted(by: { $0.rawValue < $1.rawValue }) {
            result.append(Token(id: "s-\(value.rawValue)", title: value.title, symbol: "externaldrive") { state.filters.sources.remove(value) })
        }
        for value in filters.scripts.sorted() {
            result.append(Token(id: "sc-\(value)", title: value, symbol: "character.bubble") { state.filters.scripts.remove(value) })
        }
        for id in filters.tagIDs {
            result.append(Token(id: "t-\(id)", title: model.organization.tagPath(id), symbol: "tag") { state.filters.tagIDs.remove(id) })
        }
        if filters.variableOnly { result.append(Token(id: "var", title: String(localized: "Variable"), symbol: "slider.horizontal.3") { state.filters.variableOnly = false }) }
        if filters.monospacedOnly { result.append(Token(id: "mono", title: String(localized: "Monospaced"), symbol: "chevron.left.forwardslash.chevron.right") { state.filters.monospacedOnly = false }) }
        if filters.hasLicenseOnly { result.append(Token(id: "lic", title: String(localized: "Has license"), symbol: "doc.text") { state.filters.hasLicenseOnly = false }) }
        for value in filters.duplicates.sorted(by: { $0.rawValue < $1.rawValue }) {
            result.append(Token(id: "d-\(value.rawValue)", title: value.title, symbol: value.symbolName) { state.filters.duplicates.remove(value) })
        }
        if let days = filters.addedWithinDays {
            result.append(Token(id: "added", title: String(localized: "Added in last \(days) days"), symbol: "calendar") { state.filters.addedWithinDays = nil })
        }
        return result
    }
}

struct FilterToken: View {
    var title: String
    var systemImage: String
    var remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            IndexGlyph(systemImage).glyphSize(11)
            Text(title).lineLimit(1)
            Button(action: remove) {
                IndexGlyph("xmark")
                    .glyphSize(11)
                    .fontWeight(.semibold)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove filter \(title)")
        }
        .font(.fwMono(.caption, .medium))
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.ink, lineWidth: Ink.outline))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Filter panel

struct FilterPanel: View {
    @Bindable var state: WorkspaceState
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Filters").font(.fw(.title3, .semibold))
                    Spacer()
                    Button("Reset All") { state.resetFilters() }
                        .buttonStyle(IndexButtonStyle(kind: .quiet))
                        .disabled(state.filters.isEmpty)
                    Button {
                        state.showFilterPanel = false
                    } label: {
                        HStack(spacing: 6) {
                            KeyHint("ESC")
                            Text("Close").font(.fwMono(.caption, .semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .fwHelp("Close (Esc)")
                    .accessibilityLabel("Close filters")
                }
                group("Status") {
                    chips(ActivationState.allCases.filter { $0 != .unsupported }, selection: $state.filters.activation, title: \.title)
                }
                group("Category") {
                    FlowLayout(spacing: 6) {
                        ForEach(FontCategory.allCases) { category in
                            ChipToggle(title: category.displayName, isOn: Binding(get: { state.filters.categories.contains(category) }, set: { isOn in
                                if isOn { state.filters.categories.insert(category) } else { state.filters.categories.remove(category) }
                            }), font: .category(category, size: 13))
                        }
                    }
                }
                group("Weight") {
                    RangeFilter(range: $state.filters.weightRange, bounds: 100...900, step: 100, labels: [100: "Thin", 400: "Regular", 700: "Bold", 900: "Black"])
                }
                group("Width") {
                    RangeFilter(range: $state.filters.widthRange, bounds: 1...9, step: 1, labels: [1: "Ultra-condensed", 5: "Normal", 9: "Ultra-expanded"])
                }
                group("Slant") {
                    IndexSegmented(selection: $state.filters.italic, options: ItalicFilter.allCases.map { ($0, LocalizedStringKey($0.title)) })
                }
                group("x-Height") {
                    IndexSegmented(selection: $state.filters.xHeightBand, options: [(nil, "Any"), (.low, "Low"), (.medium, "Medium"), (.high, "High")])
                }
                group("Properties") {
                    FlowLayout(spacing: 6) {
                        ChipToggle(title: String(localized: "Variable"), isOn: $state.filters.variableOnly)
                        ChipToggle(title: String(localized: "Monospaced"), isOn: $state.filters.monospacedOnly)
                        ChipToggle(title: String(localized: "Has license"), isOn: $state.filters.hasLicenseOnly)
                    }
                }
                group("Language & Script") {
                    chips(ScriptCoverage.allScripts, selection: $state.filters.scripts, title: \.self)
                }
                group("Format") {
                    chips(FontFormat.allCases.filter { $0 != .unknown && $0 != .bitmap }, selection: $state.filters.formats, title: \.shortName)
                }
                group("Source") {
                    chips(SourceKind.allCases, selection: $state.filters.sources, title: \.title)
                }
                if !model.organization.tags.isEmpty {
                    group("Tags") {
                        chips(model.organization.tags.map(\.id), selection: $state.filters.tagIDs) { model.organization.tagPath($0) }
                    }
                }
                group("Duplicates & Conflicts") {
                    chips(DuplicateState.allCases.filter { $0 != .unique }, selection: $state.filters.duplicates, title: \.title)
                }
                group("Date Added") {
                    IndexSegmented(selection: $state.filters.addedWithinDays, options: [(nil, "Any time"), (7, "7 days"), (30, "30 days"), (365, "Year")])
                }
            }
            .padding(16)
        }
        .frame(width: 380, height: 560)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("filter-panel")
    }

    private func group<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            IndexLabel(title)
            content()
        }
    }

    private func chips<Value: Hashable>(_ values: [Value], selection: Binding<Set<Value>>, title: KeyPath<Value, String>) -> some View {
        chips(values, selection: selection) { $0[keyPath: title] }
    }

    private func chips<Value: Hashable>(_ values: [Value], selection: Binding<Set<Value>>, title: @escaping (Value) -> String) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(values, id: \.self) { value in
                ChipToggle(title: title(value), isOn: Binding(get: { selection.wrappedValue.contains(value) }, set: { isOn in
                    if isOn { selection.wrappedValue.insert(value) } else { selection.wrappedValue.remove(value) }
                }))
            }
        }
    }
}

struct ChipToggle: View {
    var title: String
    @Binding var isOn: Bool
    /// A font for the label (category names are set in their own style).
    var font: Font? = nil

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Text(title)
        }
        .buttonStyle(ChipButtonStyle(isOn: isOn, labelFont: font))
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
    }
}

/// An optional closed range picked with two sliders.
struct RangeFilter: View {
    @Binding var range: ClosedRange<Double>?
    var bounds: ClosedRange<Double>
    var step: Double
    var labels: [Int: String]

    var body: some View {
        let current = range ?? bounds
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Limit", isOn: Binding(get: { range != nil }, set: { range = $0 ? bounds : nil }))
                .toggleStyle(IndexCheckboxStyle())
            if range != nil {
                HStack {
                    Text("Min").font(.fw(.caption)).frame(width: 30, alignment: .leading)
                    IndexSlider(value: Binding(get: { current.lowerBound }, set: { range = min($0, current.upperBound)...current.upperBound }), range: bounds, step: step)
                    Text(label(current.lowerBound)).font(.fw(.caption).monospacedDigit()).frame(width: 110, alignment: .trailing)
                }
                HStack {
                    Text("Max").font(.fw(.caption)).frame(width: 30, alignment: .leading)
                    IndexSlider(value: Binding(get: { current.upperBound }, set: { range = current.lowerBound...max($0, current.lowerBound) }), range: bounds, step: step)
                    Text(label(current.upperBound)).font(.fw(.caption).monospacedDigit()).frame(width: 110, alignment: .trailing)
                }
            }
        }
    }

    private func label(_ value: Double) -> String {
        let key = Int(value)
        return labels[key].map { "\(key) · \($0)" } ?? "\(key)"
    }
}

/// A simple wrapping layout for chips and tokens.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

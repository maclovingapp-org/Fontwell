import SwiftUI

/// Lists smart filters with create, edit, duplicate, reorder and delete.
struct SmartFiltersManager: View {
    @Bindable var state: WorkspaceState
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(subtitle: String(localized: "Saved searches that stay up to date as your fonts change")) {
                Button("New Smart Filter…", glyph: "plus") { state.editingSmartFilter = SmartFilter(name: String(localized: "New Smart Filter"), root: FilterGroup(match: .all, children: [.rule(FilterRule(field: .family))])) }
                    .buttonStyle(IndexButtonStyle(kind: .primary))
                    .accessibilityIdentifier("new-smart-filter")
            }
            if model.organization.smartFilters.isEmpty {
                EmptyStateView("No Smart Filters", systemImage: "line.3.horizontal.decrease.circle", message: "Create a filter like “Variable sans serifs added this month” and it stays up to date.")
            } else {
                // Fontwell rows with hairlines; drag a row (or use its menu) to reorder.
                ScrollView {
                    LazyVStack(spacing: 0) {
                        Rectangle().fill(Palette.ink.opacity(0.1)).frame(height: 1).accessibilityHidden(true)
                        ForEach(Array(model.organization.smartFilters.enumerated()), id: \.element.id) { index, filter in
                            row(filter, index: index)
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.bottom, Theme.pagePadding)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("smart-filters-list")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ filter: SmartFilter, index: Int) -> some View {
        let count = model.organization.smartFilters.count
        let organization = model.organization
        return HStack(spacing: 12) {
            IndexGlyph(filter.symbolName)
                .glyphSize(15)
                .foregroundStyle(Palette.ink)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Palette.field))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(filter.name).font(.fw(.body, .medium))
                Text(summary(filter.root)).font(.fw(.small)).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Edit Rules…") { state.editingSmartFilter = filter }
                .buttonStyle(IndexButtonStyle(height: 30))
            FWMenu(minWidth: 180) {
                FWMenuItem(String(localized: "Show Fonts")) { state.sidebarSelection = .smartFilter(filter.id) }
                FWMenuItem(String(localized: "Duplicate")) { _ = organization.duplicateSmartFilter(filter.id) }
                FWMenuDivider()
                FWMenuItem(String(localized: "Move Up"), enabled: index > 0) { organization.moveSmartFilters(from: [index], to: index - 1) }
                FWMenuItem(String(localized: "Move Down"), enabled: index < count - 1) { organization.moveSmartFilters(from: [index], to: index + 2) }
                FWMenuDivider()
                FWMenuItem(String(localized: "Delete"), destructive: true) { organization.deleteSmartFilter(filter.id) }
            } label: {
                IndexGlyph("ellipsis")
            }
            .buttonStyle(IndexIconButtonStyle(size: 30))
            .fixedSize()
            .accessibilityLabel("More actions for \(filter.name)")
        }
        .padding(.vertical, 10)
        .fwRow(height: 60)
        .onTapGesture(count: 2) { state.sidebarSelection = .smartFilter(filter.id) }
        .draggable(filter.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, let id = UUID(uuidString: item),
                  let source = organization.smartFilters.firstIndex(where: { $0.id == id }), source != index else { return false }
            organization.moveSmartFilters(from: [source], to: source < index ? index + 1 : index)
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show Fonts") { state.sidebarSelection = .smartFilter(filter.id) }
        .accessibilityAction(named: "Move Up") { if index > 0 { organization.moveSmartFilters(from: [index], to: index - 1) } }
        .accessibilityAction(named: "Move Down") { if index < count - 1 { organization.moveSmartFilters(from: [index], to: index + 2) } }
    }

    private func summary(_ group: FilterGroup) -> String {
        let count = group.ruleCount
        return count == 1 ? String(localized: "1 rule") : String(localized: "\(count) rules · match \(group.match.title.lowercased())")
    }
}

/// Sheet for creating/editing a smart filter with nested ALL/ANY groups.
struct SmartFilterEditor: View {
    @State var filter: SmartFilter
    var onSave: (SmartFilter) -> Void
    @Environment(\.fwDismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var previewCount: Int?
    @FocusState private var nameFocused: Bool

    private static let symbols: [(symbol: String, title: String)] = [
        ("line.3.horizontal.decrease.circle", String(localized: "Filter")),
        ("star", String(localized: "Star")),
        ("bolt", String(localized: "Bolt")),
        ("paintbrush", String(localized: "Brush")),
        ("textformat", String(localized: "Text")),
        ("calendar", String(localized: "Calendar")),
        ("slider.horizontal.3", String(localized: "Sliders")),
        ("globe", String(localized: "Globe")),
        ("tag", String(localized: "Tag")),
    ]

    var body: some View {
        FWSheetCard(width: 720) {
            VStack(alignment: .leading, spacing: 14) {
                SheetTitle(light: String(localized: "Smart"), bold: String(localized: "filter"))
                HStack(spacing: 10) {
                    TextField("Name", text: $filter.name)
                        .textFieldStyle(.plain)
                        .font(.fw(.title3, .semibold))
                        .focused($nameFocused)
                        .fwField(isFocused: nameFocused, height: 36)
                        // Return saves, as the default button would in a system sheet.
                        .onSubmit {
                            guard !filter.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                            onSave(filter)
                            dismiss()
                        }
                        .fwInitialFocus($nameFocused)
                        .accessibilityIdentifier("smart-filter-name")
                    FWMenu(minWidth: 170) {
                        for item in Self.symbols {
                            FWMenuItem(item.title, glyph: item.symbol, checked: filter.symbolName == item.symbol) { filter.symbolName = item.symbol }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            IndexGlyph(filter.symbolName)
                                .glyphSize(14)
                            IndexGlyph("chevron.down")
                                .glyphSize(9)
                        }
                    }
                    .buttonStyle(IndexButtonStyle(height: 36))
                    .fixedSize()
                    .fwHelp("Icon")
                    .accessibilityLabel("Icon")
                    .accessibilityValue(Self.symbols.first { $0.symbol == filter.symbolName }?.title ?? "")
                }
                ScrollView {
                    FilterGroupEditor(group: $filter.root, depth: 0, onRemove: nil)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 200, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.paper))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                HStack(spacing: 10) {
                    if let previewCount {
                        (Text(verbatim: "\(previewCount)").font(.fw(.title3, .semibold)).foregroundStyle(Palette.ink)
                            + Text(previewCount == 1 ? " font matches" : " fonts match").font(.fw(.body)).foregroundStyle(Palette.ink2))
                            .accessibilityIdentifier("smart-filter-count")
                    }
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .buttonStyle(IndexButtonStyle(kind: .secondary))
                        .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        onSave(filter)
                        dismiss()
                    }
                    .buttonStyle(IndexButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(filter.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("save-smart-filter")
                }
            }
            .padding(22)
        }
        .frame(maxHeight: 640)
        .task(id: filter.root) {
            try? await Task.sleep(for: .milliseconds(200))
            let context = model.queryContext()
            var snapshot = context.organization
            snapshot.smartFilters[filter.id] = filter
            let query = BrowserQuery(scope: .smartFilter(filter.id))
            let adjusted = QueryContext(catalog: context.catalog, organization: snapshot, activation: context.activation)
            previewCount = await Task.detached { (try? QueryEngine.run(query, in: adjusted))?.faceCount }.value
        }
    }
}

struct FilterGroupEditor: View {
    @Binding var group: FilterGroup
    var depth: Int
    var onRemove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Match")
                IndexSegmented(selection: $group.match, options: FilterMatch.allCases.map { ($0, LocalizedStringKey($0.title)) })
                    .accessibilityLabel("Match")
                Text("of the following:")
                Spacer()
                Button("Add Rule", glyph: "plus") { group.children.append(.rule(FilterRule(field: .family))) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IndexIconButtonStyle(size: 30))
                    .fwHelp("Add rule")
                if depth < 3 {
                    Button("Add Group", glyph: "plus.square.on.square") { group.children.append(.group(FilterGroup(match: .any, children: [.rule(FilterRule(field: .category))]))) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(IndexIconButtonStyle(size: 30))
                        .fwHelp("Add nested group")
                }
                if let onRemove {
                    Button("Remove Group", glyph: "minus", action: onRemove)
                        .labelStyle(.iconOnly)
                        .buttonStyle(IndexIconButtonStyle(size: 30))
                        .fwHelp("Remove group")
                }
            }
            ForEach(Array(group.children.enumerated()), id: \.element.id) { index, node in
                switch node {
                case .rule:
                    FilterRuleEditor(rule: ruleBinding(index)) {
                        group.children.remove(at: index)
                    }
                case .group:
                    FilterGroupEditor(group: groupBinding(index), depth: depth + 1) {
                        group.children.remove(at: index)
                    }
                    .padding(12)
                    .indexBox(radius: Ink.radius + 4, fill: Palette.softFill)
                }
            }
        }
    }

    private func ruleBinding(_ index: Int) -> Binding<FilterRule> {
        Binding(get: {
            if index < group.children.count, case .rule(let rule) = group.children[index] { return rule }
            return FilterRule(field: .family)
        }, set: { newValue in
            guard index < group.children.count else { return }
            group.children[index] = .rule(newValue)
        })
    }

    private func groupBinding(_ index: Int) -> Binding<FilterGroup> {
        Binding(get: {
            if index < group.children.count, case .group(let child) = group.children[index] { return child }
            return FilterGroup()
        }, set: { newValue in
            guard index < group.children.count else { return }
            group.children[index] = .group(newValue)
        })
    }
}

struct FilterRuleEditor: View {
    @Binding var rule: FilterRule
    var onRemove: () -> Void
    @Environment(AppModel.self) private var model
    @FocusState private var valueFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            RuleMenuPicker(title: "Field", selection: Binding(get: { rule.field }, set: { field in
                rule.field = field
                if !field.operators.contains(rule.op) { rule.op = field.operators[0] }
                rule.value = defaultValue(for: field)
            }), current: rule.field.title, options: FilterField.allCases.map { ($0, $0.title) })
            .frame(width: 150)
            RuleMenuPicker(title: "Operator", selection: $rule.op, current: rule.op.title, options: rule.field.operators.map { ($0, $0.title) })
            .frame(width: 170)
            if rule.op.needsValue {
                valueEditor
            } else {
                Spacer()
            }
            Button("Remove Rule", glyph: "minus", action: onRemove)
                .labelStyle(.iconOnly)
                .buttonStyle(IndexIconButtonStyle(size: 30))
                .fwHelp("Remove rule")
        }
    }

    @ViewBuilder
    private var valueEditor: some View {
        switch rule.field {
        case .activation:
            choice([("active", String(localized: "Any active state"))] + ActivationState.allCases.map { ($0.rawValue, $0.title) })
        case .source:
            choice(SourceKind.allCases.map { ($0.rawValue, $0.title) })
        case .format:
            choice(FontFormat.allCases.map { ($0.rawValue, $0.displayName) })
        case .category:
            choice(FontCategory.allCases.map { ($0.rawValue, $0.displayName) })
        case .script:
            choice(ScriptCoverage.allScripts.map { ($0, $0) })
        case .duplicateState:
            choice(DuplicateState.allCases.map { ($0.rawValue, $0.title) })
        case .tag:
            choice(model.organization.tags.map { ($0.id.uuidString, model.organization.tagPath($0.id)) })
        case .set:
            choice(model.libraries.allSets.values.sorted { $0.name < $1.name }.map { ($0.id.uuidString, $0.name) })
        case .library:
            choice(model.libraries.libraries.map { ($0.id.uuidString, $0.name) })
        case .dateAdded, .dateModified, .dateUsed:
            if rule.op == .inLastDays || rule.op == .notInLastDays {
                TextField("Days", text: $rule.value)
                    .textFieldStyle(.plain)
                    .focused($valueFocused)
                    .fwField(isFocused: valueFocused)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Days")
            } else {
                FWDatePicker(selection: Binding(get: { ISO8601DateFormatter.dateOnly.date(from: rule.value) ?? Date() }, set: { rule.value = ISO8601DateFormatter.dateOnly.string(from: $0) }), accessibilityLabel: String(localized: "Date"), height: Ink.controlHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            TextField(rule.field.valueKind == .number ? "Number" : "Value", text: $rule.value)
                .textFieldStyle(.plain)
                .focused($valueFocused)
                .fwField(isFocused: valueFocused)
                .frame(maxWidth: .infinity)
        }
    }

    private func choice(_ options: [(String, String)]) -> some View {
        // A value that isn't one of the options (a deleted tag, say) shows as "Choose…".
        RuleMenuPicker(title: "Value", selection: $rule.value, current: options.first(where: { $0.0 == rule.value })?.1 ?? String(localized: "Choose…"),
                       options: options.map { (value: $0.0, title: $0.1) })
        .frame(maxWidth: .infinity)
    }

    private func defaultValue(for field: FilterField) -> String {
        switch field {
        case .activation: "active"
        case .source: SourceKind.library.rawValue
        case .format: FontFormat.openTypeCFF.rawValue
        case .category: FontCategory.sansSerif.rawValue
        case .script: "Latin"
        case .duplicateState: DuplicateState.exactDuplicate.rawValue
        case .weight: "400"
        case .width: "5"
        case .dateAdded, .dateModified, .dateUsed: "30"
        default: ""
        }
    }
}

/// A rule's field, operator or value: a field-style pill that opens a Fontwell menu, the
/// current choice checked.
private struct RuleMenuPicker<Value: Hashable>: View {
    var title: LocalizedStringKey
    @Binding var selection: Value
    var current: String
    var options: [(value: Value, title: String)]

    var body: some View {
        let binding = $selection
        let selected = selection
        FWMenu(minWidth: 180) {
            for option in options {
                FWMenuItem(option.title, checked: option.value == selected) { binding.wrappedValue = option.value }
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: current).lineLimit(1)
                Spacer(minLength: 4)
                IndexGlyph("chevron.down")
                    .glyphSize(9)
            }
            // As tall as the value fields beside it.
            .frame(maxWidth: .infinity, minHeight: Ink.controlHeight)
        }
        .buttonStyle(FWFieldButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: current))
    }
}

import AppKit
import SwiftUI

/// A row in the list view: a family (with face children) or a single face.
struct BrowserRow: Identifiable, Hashable {
    var id: BrowserItemID
    var face: FontFace
    var family: FontFamily?
    var faceCount: Int
    var children: [BrowserRow]

    var familyName: String { face.familyName }
    var styleName: String { family != nil && faceCount > 1 ? String(localized: "\(faceCount) styles") : face.displayStyle }
    var formatName: String { face.format.shortName }
    var version: String { face.version ?? "" }
    var designer: String { face.designer ?? "" }
    var manufacturer: String { face.manufacturer ?? "" }
    var license: String { face.licenseSummary ?? "" }
    var location: String { face.sourceLabel }
    var dateAdded: Date { face.dateAdded }
    var dateModified: Date { face.dateModified }
    var isVariable: String { face.isVariable ? "Yes" : "" }
    var category: String { face.category.displayName }
}

/// A column of the list view.
enum FontListColumn: String, CaseIterable, Identifiable {
    case preview, family, style, status, format, category, tags, sets, version, location, designer, manufacturer
    case license, variable, uses, dateAdded, dateModified, dateUsed, popularity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preview: String(localized: "Preview")
        case .family: String(localized: "Family")
        case .style: String(localized: "Style")
        case .status: String(localized: "Status")
        case .format: String(localized: "Format")
        case .category: String(localized: "Category")
        case .tags: String(localized: "Tags")
        case .sets: String(localized: "Sets")
        case .version: String(localized: "Version")
        case .location: String(localized: "Location")
        case .designer: String(localized: "Designer")
        case .manufacturer: String(localized: "Manufacturer")
        case .license: String(localized: "License")
        case .variable: String(localized: "Variable")
        case .uses: String(localized: "Uses")
        case .dateAdded: String(localized: "Date Added")
        case .dateModified: String(localized: "Date Modified")
        case .dateUsed: String(localized: "Date Used")
        case .popularity: String(localized: "Popularity")
        }
    }

    /// Fixed widths; the preview takes what's left (at least `previewMinimum`).
    var width: CGFloat {
        switch self {
        case .preview: Self.previewMinimum
        case .family: 180
        case .style: 120
        case .status: 160
        case .format: 70
        case .category: 100
        case .tags, .sets: 130
        case .version: 80
        case .location, .designer, .manufacturer: 140
        case .license: 110
        case .variable: 80
        case .uses: 60
        case .dateAdded, .dateModified, .dateUsed: 110
        case .popularity: 90
        }
    }

    static let previewMinimum: CGFloat = 200

    /// The sort a click on the column's title applies.
    var sortKey: SortKey? {
        switch self {
        case .preview: nil
        case .family: .name
        case .style: .styles
        case .status: .activation
        case .format: .format
        case .category: .category
        case .tags: .tags
        case .sets: .sets
        case .version: .version
        case .location: .location
        case .designer: .designer
        case .manufacturer: .manufacturer
        case .license: .license
        case .variable: .variable
        case .uses: .uses
        case .dateAdded: .dateAdded
        case .dateModified: .dateModified
        case .dateUsed: .dateUsed
        case .popularity: .popularity
        }
    }

    /// The preview and the family name are always shown.
    var canHide: Bool { self != .preview && self != .family }

    static let defaultVisible: [FontListColumn] = [.preview, .family, .style, .status, .format, .tags, .location]
}

/// The list view, drawn by Fontwell (owner, 12 Nov 2026: nothing looks native): a header row
/// of column titles (click to sort, right-click to choose the columns), then one ruled row per
/// family or style; the selected rows are ink. Arrow keys move, Right and Left open and close a
/// family, Return and Space show the details.
struct FontListView: View {
    @Bindable var state: WorkspaceState
    var previewText: String
    var previewSize: Double
    @Binding var sort: SortDescriptor
    @Environment(\.specimenPaperFill) private var paperFill

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKey.expandedFamilyIDs) private var expandedStorage = ""
    @AppStorage("list.visibleColumns") private var visibleStorage = ""
    @FocusState private var isFocused: Bool

    private var expandedFamilies: Set<String> { Set(expandedStorage.split(separator: "\u{1F}").map(String.init)) }

    private func setExpanded(_ id: String, _ expanded: Bool) {
        var set = expandedFamilies
        if expanded { set.insert(id) } else { set.remove(id) }
        expandedStorage = set.sorted().joined(separator: "\u{1F}")
    }

    private var visibleColumns: [FontListColumn] {
        let stored = Set(visibleStorage.split(separator: ",").compactMap { FontListColumn(rawValue: String($0)) })
        let chosen = stored.isEmpty ? Set(FontListColumn.defaultVisible) : stored.union([.preview, .family])
        return FontListColumn.allCases.filter { chosen.contains($0) }
    }

    private func setVisible(_ column: FontListColumn, _ visible: Bool) {
        var set = Set(visibleColumns)
        if visible { set.insert(column) } else { set.remove(column) }
        visibleStorage = FontListColumn.allCases.filter { set.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    private var rows: [BrowserRow] {
        state.result.families.compactMap { family in
            let faces = model.catalog.faces(in: family)
            guard let representative = model.catalog.face(family.representativeID) ?? faces.first else { return nil }
            if faces.count == 1 {
                return BrowserRow(id: .face(representative.id), face: representative, family: nil, faceCount: 1, children: [])
            }
            let children = faces.map { BrowserRow(id: .face($0.id), face: $0, family: nil, faceCount: 1, children: []) }
            return BrowserRow(id: .family(family.id), face: representative, family: family, faceCount: faces.count, children: children)
        }
    }

    /// The rows on screen in order, with their indent: families, and the styles of open ones.
    private func displayed(_ rows: [BrowserRow]) -> [(row: BrowserRow, level: Int)] {
        let expanded = expandedFamilies
        var result: [(BrowserRow, Int)] = []
        for row in rows {
            result.append((row, 0))
            if let family = row.family, expanded.contains(family.id) {
                result += row.children.map { ($0, 1) }
            }
        }
        return result
    }

    private var rowHeight: CGFloat { max(36, Theme.previewLineHeight(min(previewSize, 22)) + 12) }

    var body: some View {
        let shown = displayed(rows)
        let ordered = shown.map(\.row.id)
        let columns = visibleColumns
        GeometryReader { geometry in
            let fixed = columns.filter { $0 != .preview }.reduce(0) { $0 + $1.width } + 26 + 28
            let contentWidth = max(geometry.size.width, fixed + FontListColumn.previewMinimum)
            let previewWidth = contentWidth - fixed
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            ForEach(shown, id: \.row.id) { entry in
                                rowView(entry.row, level: entry.level, columns: columns, previewWidth: previewWidth, ordered: ordered)
                                    .id(entry.row.id)
                            }
                        } header: {
                            header(columns: columns, previewWidth: previewWidth)
                        }
                    }
                    .frame(width: contentWidth, alignment: .leading)
                }
                .onChange(of: state.scrollToItem) { _, item in
                    guard let item, ordered.contains(item) else { return }
                    proxy.scrollTo(item)
                    state.scrollToItem = nil
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onChange(of: state.focusBrowserRequest) { _, _ in isFocused = true }
        .onMoveCommand { direction in
            let extend = NSEvent.modifierFlags.contains(.shift)
            switch direction {
            case .up, .down:
                state.moveSelection(direction, ordered: ordered, columns: 1, extend: extend) { representative(of: $0) }
            case .right, .left:
                // Right opens the selected family's styles, Left closes them.
                guard let item = state.openItem, case .family(let id) = item else { return }
                setExpanded(id, direction == .right)
            @unknown default:
                break
            }
        }
        .onKeyPress(.space) { openDetails() }
        .onKeyPress(.return) { openDetails() }
        .font(.fw(.body))
        .background(paperFill ?? .clear)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fonts")
        .accessibilityIdentifier("font-list")
    }

    private func openDetails() -> KeyPress.Result {
        if let face = state.inspectedFace(in: model.catalog) { openWindow(id: "detail", value: face.id) }
        return .handled
    }

    private func representative(of item: BrowserItemID) -> UUID? {
        switch item {
        case .face(let id): id
        case .family(let id): state.family(id)?.representativeID
        }
    }

    // MARK: Header

    private func header(columns: [FontListColumn], previewWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 26, height: 1)
            ForEach(columns) { column in
                headerCell(column)
                    .frame(width: column == .preview ? previewWidth : column.width, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(paperFill ?? Palette.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.ink.opacity(0.16)).frame(height: 1) }
        .contextMenu {
            // Right-click the titles to choose the columns (a native right-click menu).
            ForEach(FontListColumn.allCases.filter(\.canHide)) { column in
                Toggle(column.title, isOn: Binding(get: { visibleColumns.contains(column) }, set: { setVisible(column, $0) }))
            }
            Divider()
            Button("Default Columns") { visibleStorage = "" }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Columns")
    }

    @ViewBuilder
    private func headerCell(_ column: FontListColumn) -> some View {
        let isSorted = column.sortKey == sort.key
        if let key = column.sortKey {
            Button {
                if sort.key == key {
                    sort.ascending.toggle()
                } else {
                    sort = SortDescriptor(key: key, ascending: true, randomSeed: sort.randomSeed)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(column.title).lineLimit(1)
                    if isSorted {
                        IndexGlyph(sort.ascending ? "chevron.up" : "chevron.down", size: 8)
                    }
                }
                .font(.fw(.small, .semibold))
                .foregroundStyle(isSorted ? Palette.ink : Palette.ink3)
                .padding(.trailing, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fwHelp("Sort by \(column.title)")
            .accessibilityLabel(column.title)
            .accessibilityValue(isSorted ? (sort.ascending ? "Sorted ascending" : "Sorted descending") : "")
        } else {
            Text(column.title)
                .font(.fw(.small, .semibold))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: Rows

    private func rowView(_ row: BrowserRow, level: Int, columns: [FontListColumn], previewWidth: CGFloat, ordered: [BrowserItemID]) -> some View {
        let isSelected = state.selection.contains(row.id)
        let dragIDs = row.children.isEmpty ? [row.face.id] : row.children.map(\.face.id)
        return HStack(spacing: 0) {
            disclosure(row, isSelected: isSelected)
                .frame(width: 26, alignment: .leading)
            ForEach(columns) { column in
                cell(column, row: row, level: level, isSelected: isSelected)
                    .frame(width: column == .preview ? previewWidth : column.width, alignment: .leading)
            }
        }
        .fwRow(isSelected: isSelected, height: rowHeight)
        .onTapGesture(count: 2) {
            openWindow(id: "detail", value: row.face.id)
        }
        .simultaneousGesture(TapGesture().onEnded {
            isFocused = true
            state.select(row.id, ordered: ordered, modifiers: NSEvent.modifierFlags, representative: representative(of: row.id))
        })
        .draggable(FaceDragPayload(faceIDs: dragIDs, fileURL: row.face.fileURL))
        .contextMenu { FontContextMenu(faces: contextFaces(row), state: state) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(row.face.fullName), \(row.styleName), \(status(row).title)"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Show Details") { openWindow(id: "detail", value: row.face.id) }
    }

    @ViewBuilder
    private func disclosure(_ row: BrowserRow, isSelected: Bool) -> some View {
        if let family = row.family {
            let isExpanded = expandedFamilies.contains(family.id)
            Button { setExpanded(family.id, !isExpanded) } label: {
                IndexGlyph(isExpanded ? "chevron.down" : "chevron.right", size: 9)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Hide styles" : "Show \(row.faceCount) styles")
        } else {
            Color.clear.frame(width: 20, height: 1)
        }
    }

    @ViewBuilder
    private func cell(_ column: FontListColumn, row: BrowserRow, level: Int, isSelected: Bool) -> some View {
        let secondary = isSelected ? Palette.onInk.opacity(0.75) : Palette.ink2
        let mono = Font.fwMono(.caption, .regular)
        switch column {
        case .preview:
            SpecimenLine(height: Theme.previewLineHeight(min(previewSize, 22))) {
                FontPreviewText(face: row.face, text: previewText.isEmpty ? row.face.nativeSample?.sentence ?? row.face.fullName : row.face.sampleText(for: previewText), size: min(previewSize, 22))
            }
            .padding(.leading, CGFloat(level) * 16)
            .padding(.trailing, 12)
        case .family:
            Text(row.familyName).lineLimit(1).padding(.trailing, 8)
        case .style:
            Text(row.styleName).lineLimit(1).foregroundStyle(row.family != nil ? secondary : (isSelected ? Palette.onInk : Palette.ink))
        case .status:
            FontStatusPill(faces: row.children.isEmpty ? [row.face] : row.children.map(\.face), onInk: isSelected)
        case .format:
            Text(row.formatName).lineLimit(1)
        case .category:
            Text(row.category).lineLimit(1)
        case .tags:
            Text(tagNames(row)).lineLimit(1).foregroundStyle(secondary).padding(.trailing, 8)
        case .sets:
            Text(setNames(row)).lineLimit(1).foregroundStyle(secondary).padding(.trailing, 8)
        case .version:
            Text(row.version).lineLimit(1)
        case .location:
            Text(row.location).lineLimit(1).padding(.trailing, 8)
        case .designer:
            Text(row.designer).lineLimit(1).padding(.trailing, 8)
        case .manufacturer:
            Text(row.manufacturer).lineLimit(1).padding(.trailing, 8)
        case .license:
            Text(row.license).lineLimit(1).padding(.trailing, 8)
        case .variable:
            Text(row.isVariable).lineLimit(1)
        case .uses:
            Text("\(model.organization.usage[row.face.metadataKey]?.count ?? 0)").font(mono).foregroundStyle(secondary)
        case .dateAdded:
            Text(row.dateAdded, format: .dateTime.year().month().day()).font(mono).foregroundStyle(secondary)
        case .dateModified:
            Text(row.dateModified, format: .dateTime.year().month().day()).font(mono).foregroundStyle(secondary)
        case .dateUsed:
            if let used = model.organization.usage[row.face.metadataKey]?.lastUsed {
                Text(used, format: .dateTime.year().month().day()).font(mono).foregroundStyle(secondary)
            }
        case .popularity:
            if let rank = model.google.popularity[row.familyName] {
                Text("#\(rank)").font(mono).foregroundStyle(secondary)
            }
        }
    }

    /// Right-clicking a selected row acts on the whole selection; any other row on itself.
    private func contextFaces(_ row: BrowserRow) -> [FontFace] {
        if state.selection.contains(row.id) { return state.selectedFaces(in: model.catalog) }
        return row.children.isEmpty ? [row.face] : row.children.map(\.face)
    }

    private func status(_ row: BrowserRow) -> FontStatus {
        FontStatus((row.children.isEmpty ? [row.face] : row.children.map(\.face)).map { model.activation.state(for: $0) })
    }

    private func tagNames(_ row: BrowserRow) -> String {
        let faces = row.children.isEmpty ? [row.face] : row.children.map(\.face)
        var names = Set<String>()
        for face in faces { for tag in model.organization.tags(for: face.metadataKey) { names.insert(tag.name) } }
        return names.sorted().joined(separator: ", ")
    }

    private func setNames(_ row: BrowserRow) -> String {
        let names = Set((row.children.isEmpty ? [row.face] : row.children.map(\.face)).map(\.postScriptName))
        return model.libraries.allSets.values.filter { $0.members.contains { names.contains($0.postScriptName) } }.map(\.name).sorted().joined(separator: ", ")
    }
}

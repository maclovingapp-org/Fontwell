import AppKit
import SwiftUI

/// The ruled specimen grid: tiles sit edge to edge in one outlined block with a one-point rule
/// between them, like a type foundry's catalogue. Rows are laid out by hand (not `LazyVGrid`) so
/// every tile in a row has the same height and the rules line up, even when a family is expanded.
struct FontGridView: View {
    @Bindable var state: WorkspaceState
    var expandFamilies: Bool
    var previewText: String
    var previewSize: Double

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKey.expandedFamilyIDs) private var expandedStorage = ""
    @State private var gridWidth: CGFloat = 800
    /// The row at the top while scrolling. A plain box (not observed), so scrolling doesn't
    /// re-run the grid's body.
    @State private var topRow = TopRowBox()
    /// The order, rows and colours, rebuilt only when the result, columns or expansion change.
    @State private var layout = GridLayoutCache()
    /// A collapsed card's height minus its specimen line, measured once from the sample card.
    /// Only the specimen line depends on the preview size, so each size's row height is this
    /// plus `Theme.previewLineHeight`, with no new measurement.
    @State private var prototypeBase: CGFloat = 0

    /// One-line specimens give every collapsed card the same height; a long multi-line text (or
    /// a monogram) varies by font, so those rows are still measured.
    private var usesUniformRows: Bool { !previewText.isEmpty && previewText.count <= 80 }
    private var uniformRowHeight: CGFloat? {
        usesUniformRows && prototypeBase > 0 ? prototypeBase + Theme.previewLineHeight(previewSize) : nil
    }
    @FocusState private var isFocused: Bool

    private var expandedFamilies: Set<String> {
        Set(expandedStorage.split(separator: "\u{1F}").map(String.init))
    }

    private func toggleExpanded(_ id: String) {
        var set = expandedFamilies
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        expandedStorage = set.sorted().joined(separator: "\u{1F}")
    }

    /// Tile width never exceeds the space available, so a narrow window can't force the grid
    /// wider than its column (which would feed back into the window's sizing).
    private var minimumWidth: CGFloat { min(Theme.cardMinimumWidth(previewSize: previewSize), max(160, gridWidth)) }

    private var columnCount: Int {
        max(1, Int((gridWidth + Theme.gridSpacing) / (minimumWidth + Theme.gridSpacing)))
    }

    var body: some View {
        let columns = columnCount
        // Keyed on the result and, for colours by family name in Show Every Style, the catalog.
        let grid = layout.layout(revision: state.resultRevision &+ (expandFamilies ? model.catalog.snapshot.version &* 31 : 0), columns: columns, expand: expandFamilies) {
            let ordered = state.orderedItems(expandFamilies: expandFamilies, catalog: model.catalog)
            let colours = Self.colourIndexes(ordered, columns: columns) { item in
                switch item {
                case .family(let id): state.family(id)?.name ?? id
                case .face(let id): model.catalog.face(id)?.familyName ?? id.uuidString
                }
            }
            return GridLayout(ordered: ordered, rows: Self.rows(ordered, columns: columns), colours: colours)
        }
        let ordered = grid.ordered
        let rows = grid.rows
        let colours = grid.colours
        let expanded = expandedFamilies
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Theme.gridSpacing) {
                    // Rows are identified by their exact cards, so a row whose cards change (new
                    // column count, new results) is rebuilt rather than reused with stale contents.
                    ForEach(rows, id: \.signature) { row in
                        let isUniform = uniformRowHeight != nil && !row.items.contains { item in
                            if case .family(let id) = item { return expanded.contains(id) }
                            return false
                        }
                        if isUniform, let height = uniformRowHeight {
                            // Collapsed cards all have the same height, measured once from a
                            // sample card, so the row is laid out without measuring each card.
                            UniformRowLayout(columns: row.columns, spacing: Theme.gridSpacing, height: height) {
                                ForEach(row.items, id: \.self) { item in
                                    cell(item, ordered: ordered, expanded: expanded, fill: Palette.cardPastels[colours[item] ?? 0])
                                }
                            }
                            .id(row.signature)
                        } else {
                            HStack(spacing: Theme.gridSpacing) {
                                ForEach(row.items, id: \.self) { item in
                                    cell(item, ordered: ordered, expanded: expanded, fill: Palette.cardPastels[colours[item] ?? 0])
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                }
                                ForEach(row.items.count..<row.columns, id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                            // A row with an expanded family: every card takes the tallest one's height.
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: uniformRowHeight ?? 0, alignment: .top)
                            .id(row.signature)
                        }
                    }
                }
                // The sample card that sets the collapsed row height (never shown).
                .background(alignment: .topLeading) {
                    if usesUniformRows {
                        TilePrototype(previewText: previewText, previewSize: previewSize)
                            .frame(width: max(160, (gridWidth - Theme.gridSpacing * CGFloat(columns - 1)) / CGFloat(columns)))
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .accessibilityHidden(true)
                            .onGeometryChange(for: CGFloat.self) { ($0.size.height - Theme.previewLineHeight(previewSize)).rounded() } action: { base in
                                if base != prototypeBase { prototypeBase = base }
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.top, 2)
                .padding(.bottom, Theme.pagePadding)
            }
            .scrollPosition(id: Binding(get: { topRow.id }, set: { topRow.id = $0 }), anchor: .top)
            // Don't let the grid's content minimum propagate to the window (that causes a
            // constraint feedback loop in narrow windows); measure the scroll view instead.
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            .onChange(of: state.scrollToFamily) { _, id in
                guard let id else { return }
                if let target = rowID(containingFamily: id, ordered: ordered, columns: columns) {
                    Motion.withGated(Motion.scroll, fallback: nil) { proxy.scrollTo(Self.signature(ofRowStarting: target, in: rows), anchor: nil) }
                }
                state.scrollToFamily = nil
            }
            // Read the fonts for this list ahead of scrolling, in list order.
            .task(id: state.resultRevision) {
                var seen = Set<URL>()
                let urls = state.result.families.compactMap { model.catalog.face($0.representativeID)?.fileURL }.filter { seen.insert($0).inserted }
                await FontRenderCache.shared.prewarm(urls)
            }
            .onChange(of: state.scrollToItem) { _, item in
                // Keyboard selection: bring the row holding the item into view (families and,
                // in Show Every Style, single styles).
                guard let item, let index = ordered.firstIndex(of: item) else { return }
                proxy.scrollTo(Self.signature(ofRowStarting: ordered[index - index % columns], in: rows), anchor: nil)
                state.scrollToItem = nil
            }
            .onChange(of: state.focusBrowserRequest) { _, _ in
                isFocused = true
                if let first = rows.first { proxy.scrollTo(first.signature, anchor: .top) }
            }
            .onChange(of: columns) { _, newColumns in
                // Keep the same row of fonts at the top when the column count changes.
                guard let top = topRow.id?.first, let index = ordered.firstIndex(of: top) else { return }
                let start = index - index % newColumns
                if start < ordered.count { proxy.scrollTo(Self.signature(ofRowStarting: ordered[start], in: rows), anchor: .top) }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onMoveCommand { direction in
            let extend = NSEvent.modifierFlags.contains(.shift)
            state.moveSelection(direction, ordered: ordered, columns: columns, extend: extend) { item in
                switch item {
                case .face(let id): id
                case .family(let id): state.family(id)?.representativeID
                }
            }
        }
        .onKeyPress(.space) {
            if let face = state.inspectedFace(in: model.catalog) { openWindow(id: "detail", value: face.id) }
            return .handled
        }
        .onKeyPress(.return) {
            if let face = state.inspectedFace(in: model.catalog) { openWindow(id: "detail", value: face.id) }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Font grid")
        .accessibilityIdentifier("font-grid")
    }

    @ViewBuilder
    private func cell(_ item: BrowserItemID, ordered: [BrowserItemID], expanded: Set<String>, fill: Color) -> some View {
        switch item {
        case .family(let id):
            if let family = state.family(id) {
                FamilyCardView(
                    family: family,
                    fill: fill,
                    isSelected: state.selection.contains(item),
                    isExpanded: expanded.contains(family.id),
                    previewText: previewText,
                    previewSize: previewSize,
                    state: state,
                    onToggleExpanded: { toggleExpanded(family.id) },
                    onSelectFace: { faceID in click(.face(faceID), ordered: ordered + family.faceIDs.map(BrowserItemID.face), representative: faceID) }
                )
                .onTapGesture { click(item, ordered: ordered, representative: family.representativeID) }
                .accessibilityAction { click(item, ordered: ordered, representative: family.representativeID) }
                .simultaneousGesture(TapGesture(count: 2).onEnded { openWindow(id: "detail", value: family.representativeID) })
            }
        case .face(let faceID):
            if let face = model.catalog.face(faceID) {
                FaceCardView(face: face, fill: fill, isSelected: state.selection.contains(item), previewText: previewText, previewSize: previewSize, state: state)
                    .onTapGesture { click(item, ordered: ordered, representative: faceID) }
                    .accessibilityAction { click(item, ordered: ordered, representative: faceID) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { openWindow(id: "detail", value: faceID) })
            }
        }
    }

    private func click(_ item: BrowserItemID, ordered: [BrowserItemID], representative: UUID?) {
        isFocused = true
        state.select(item, ordered: ordered, modifiers: NSEvent.modifierFlags, representative: representative)
    }

    /// The row holding a family (its first style when every style is shown).
    private func rowID(containingFamily id: String, ordered: [BrowserItemID], columns: Int) -> BrowserItemID? {
        let index = ordered.firstIndex(of: .family(id)) ?? state.family(id).flatMap { family in
            family.faceIDs.first.flatMap { ordered.firstIndex(of: .face($0)) }
        }
        guard let index else { return nil }
        return ordered[index - index % columns]
    }

    /// Places a row's cards side by side at one fixed height, without asking them their size.
    struct UniformRowLayout: Layout {
        var columns: Int
        var spacing: CGFloat
        var height: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            CGSize(width: proposal.width ?? 0, height: height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let count = max(1, columns)
            let width = max(0, (bounds.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            for (index, subview) in subviews.enumerated() {
                let x = bounds.minX + CGFloat(index) * (width + spacing)
                subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            }
        }
    }

    struct GridLayout {
        var ordered: [BrowserItemID]
        var rows: [GridRow]
        var colours: [BrowserItemID: Int]
    }

    /// Remembers the last layout; not observed, so filling it never triggers a redraw.
    final class GridLayoutCache {
        private var key: (revision: Int, columns: Int, expand: Bool)?
        private var value: GridLayout?

        func layout(revision: Int, columns: Int, expand: Bool, build: () -> GridLayout) -> GridLayout {
            if let key, let value, key.revision == revision, key.columns == columns, key.expand == expand { return value }
            let fresh = build()
            key = (revision, columns, expand)
            value = fresh
            return fresh
        }
    }

    final class TopRowBox {
        /// The signature of the row at the top.
        var id: [BrowserItemID]?
    }

    /// Rows are identified by their exact contents (`GridRow.signature`); this finds the one
    /// starting with an item, for scrolling.
    static func signature(ofRowStarting item: BrowserItemID, in rows: [GridRow]) -> [BrowserItemID] {
        rows.first { $0.id == item }?.signature ?? [item]
    }

    struct GridRow: Identifiable {
        /// The row's first item, which also names the row for scrolling.
        var id: BrowserItemID
        var items: [BrowserItemID]
        var isLast: Bool
        /// The column count the row was made for; its layout uses this, never a value from
        /// outside the row, so a row drawn earlier can't keep an old count.
        var columns: Int
        /// The row's exact cards and column count, for its identity in the grid.
        var signature: [BrowserItemID] { items + [.family("#\(columns)")] }
    }

    /// Each card's colour: its family's own pastel, moved to the next one in the palette when it
    /// would match the card on its left or the card above it.
    static func colourIndexes(_ items: [BrowserItemID], columns: Int, name: (BrowserItemID) -> String) -> [BrowserItemID: Int] {
        let indexes = colourIndexes(names: items.map(name), columns: columns)
        return Dictionary(zip(items, indexes), uniquingKeysWith: { first, _ in first })
    }

    /// A pastel for each card in reading order: by name, but never the same as the card to its
    /// left or the one above it.
    static func colourIndexes(names: [String], columns: Int) -> [Int] {
        let count = Palette.cardPastels.count
        let columns = max(1, columns)
        var placed: [Int] = []
        placed.reserveCapacity(names.count)
        for (position, name) in names.enumerated() {
            let left = position % columns == 0 ? nil : placed[position - 1]
            let above = position >= columns ? placed[position - columns] : nil
            var index = Palette.cardPastelIndex(for: name)
            var tries = 0
            while (index == left || index == above), tries < count {
                index = (index + 1) % count
                tries += 1
            }
            placed.append(index)
        }
        return placed
    }

    static func rows(_ items: [BrowserItemID], columns: Int) -> [GridRow] {
        guard !items.isEmpty else { return [] }
        let columns = max(1, columns)
        return stride(from: 0, to: items.count, by: columns).map { start in
            let end = min(start + columns, items.count)
            return GridRow(id: items[start], items: Array(items[start..<end]), isLast: end == items.count, columns: columns)
        }
    }
}

// MARK: - Sample card

/// A collapsed card with the parts that set its height (header, one-line specimen, a tag in the
/// footer), used only to measure that height for the grid's rows.
struct TilePrototype: View {
    var previewText: String
    var previewSize: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: "Ag", isFavorite: false, onToggleFavorite: {}) { Text(verbatim: "1 style") }
            TileSpecimen(face: nil, familyName: "Ag", previewText: previewText, previewSize: previewSize)
            TileFooter(category: .serif, faces: [])
        }
    }
}

// MARK: - Family tile

/// One family in the ruled grid: a header band (name, style count and source, details button),
/// the specimen (a monogram, or the preview text when there is one), and a footer band (tags and
/// activation state).
struct FamilyCardView: View {
    var family: FontFamily
    var fill: Color
    var isSelected: Bool
    var isExpanded: Bool
    var previewText: String
    var previewSize: Double
    var state: WorkspaceState
    var onToggleExpanded: () -> Void
    var onSelectFace: (UUID) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let faces = model.catalog.faces(in: family)
        let representative = model.catalog.face(family.representativeID) ?? faces.first
        let status = FontStatus(faces.map { model.activation.state(for: $0) })
        let isFavorite = faces.contains { model.organization.isFavorite($0.metadataKey) }

        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: family.name, isFavorite: isFavorite,
                       onToggleFavorite: { model.organization.toggleFavorite(faces.map(\.metadataKey)) }) {
                HStack(spacing: 0) {
                    if faces.count > 1 {
                        Button(action: onToggleExpanded) {
                            HStack(spacing: 3) {
                                Text("\(faces.count) styles")
                                IndexGlyph("chevron.down")
                                    .glyphSize(8)
                                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fwHelp(isExpanded ? "Hide styles" : "Show every style")
                        .accessibilityLabel(isExpanded ? "Hide styles" : "Show \(faces.count) styles")
                        .accessibilityIdentifier("toggle-styles")
                    } else {
                        Text("1 style")
                    }
                    if let source = representative?.sourceLabel, !source.isEmpty {
                        Text(verbatim: " · \(source)").lineLimit(1)
                    }
                }
            }
            TileSpecimen(face: representative, familyName: family.name, previewText: previewText, previewSize: previewSize)
            if isExpanded {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(faces) { face in
                        FaceRow(face: face, isSelected: state.selection.contains(.face(face.id)))
                            .contentShape(Rectangle())
                            .onTapGesture { onSelectFace(face.id) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
            Spacer(minLength: 0)
            TileFooter(category: representative?.category, faces: faces)
        }
        .modifier(HoverTileSurface(isSelected: isSelected, fill: fill))
        .animation(Motion.gated(Motion.reveal, reduceMotion: reduceMotion), value: isExpanded)
        .draggable(dragPayload(faces)) {
            Label(family.name, glyph: "textformat").padding(6).fontwellGlass()
        }
        .contextMenu { FontContextMenu(faces: contextFaces(faces), state: state) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(family.name), \(faces.count) styles, \(status.title)\(isFavorite ? ", starred" : "")"))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: "Activate") { FontActionRunner(model: model, state: state).activate(faces) }
        .accessibilityAction(named: "Deactivate") { FontActionRunner(model: model, state: state).deactivate(faces) }
        .accessibilityAction(named: isFavorite ? "Remove Star" : "Star") { model.organization.toggleFavorite(faces.map(\.metadataKey)) }
        .accessibilityAction(named: "Show Details") { if let id = representative?.id { openWindow(id: "detail", value: id) } }
        .accessibilityIdentifier("family-card-\(family.name)")
    }

    /// Context actions apply to the whole selection when the tile is part of it.
    private func contextFaces(_ faces: [FontFace]) -> [FontFace] {
        isSelected ? state.selectedFaces(in: model.catalog) : faces
    }

    private func dragPayload(_ faces: [FontFace]) -> FaceDragPayload {
        let dragged = contextFaces(faces)
        return FaceDragPayload(faceIDs: dragged.map(\.id), fileURL: faces.first?.fileURL ?? URL(fileURLWithPath: "/"))
    }

}

/// A card's header: the name in 15 pt semibold, a grey line of facts, then two round buttons:
/// star (a white wash) and details (black).
struct TileHeader<Meta: View>: View {
    var title: String
    var isFavorite: Bool
    var onToggleFavorite: () -> Void
    @Environment(\.cardHovered) private var cardHovered
    @ViewBuilder var meta: Meta

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.fw(.title3, .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                meta
                    .font(.fw(.small))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            Button(action: onToggleFavorite) {
                IndexGlyph(isFavorite ? "star.fill" : "star", size: 14)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Palette.onPastel))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(cardHovered || isFavorite ? 1 : 0.0001)
            .fwHelp(isFavorite ? "Remove star (⌘D)" : "Star (⌘D)")
            .accessibilityLabel(isFavorite ? "Remove star" : "Star")
        }
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .padding(.top, 16)
    }
}

/// The specimen area of a tile: the monogram when no preview text is set, otherwise the text.
struct TileSpecimen: View {
    var face: FontFace?
    var familyName: String
    var previewText: String
    var previewSize: Double

    var body: some View {
        let text = previewText.isEmpty ? "" : face?.sampleText(for: previewText) ?? previewText
        Group {
            if previewText.isEmpty {
                MonogramView(face: face, familyName: familyName, size: Monogram.size(for: previewSize))
            } else if previewText.count > 80 {
                FontPreviewText(face: face, text: text, size: previewSize, lineLimit: 4)
                    .frame(maxWidth: .infinity, minHeight: Theme.previewLineHeight(previewSize), alignment: .topLeading)
                    .clipped()
            } else {
                SpecimenLine(height: Theme.previewLineHeight(previewSize)) {
                    FontPreviewText(face: face, text: text, size: previewSize)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// A card's footer: pill tags on the leading side, the status pill trailing (a click on it
/// turns the family or the style on or off).
struct TileFooter: View {
    var category: FontCategory?
    var faces: [FontFace]

    var body: some View {
        HStack(spacing: 8) {
            TileTags(category: category, faces: faces)
                .frame(maxWidth: .infinity, alignment: .leading)
            FontStatusPill(faces: faces)
        }
        .padding(.leading, 16)
        .padding(.trailing, 16)
        .padding(.bottom, 14)
    }
}

/// A style row inside an expanded family card, rendered in its own face.
struct FaceRow: View {
    var face: FontFace
    var isSelected: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            FontPreviewText(face: face, text: face.displayStyle, size: 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            if face.location != .system {
                Text(face.sourceLabel)
                    .font(.fw(.caption))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            FontStatusPill(faces: [face])
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Palette.selection : .clear))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(face.displayStyle), \(FontStatus([model.activation.state(for: face)]).title)"))
    }
}

// MARK: - Face tile (every style shown)

struct FaceCardView: View {
    var face: FontFace
    var fill: Color
    var isSelected: Bool
    var previewText: String
    var previewSize: Double
    var state: WorkspaceState

    @Environment(AppModel.self) private var model

    var body: some View {
        let isFavorite = model.organization.isFavorite(face.metadataKey)
        let activation = model.activation.state(for: face)
        VStack(alignment: .leading, spacing: 0) {
            TileHeader(title: face.familyName, isFavorite: isFavorite,
                       onToggleFavorite: { model.organization.toggleFavorite([face.metadataKey]) }) {
                Text(verbatim: face.location == .system ? face.displayStyle : "\(face.displayStyle) · \(face.sourceLabel)")
            }
            TileSpecimen(face: face, familyName: face.familyName, previewText: previewText, previewSize: previewSize)
            Spacer(minLength: 0)
            TileFooter(category: face.category, faces: [face])
        }
        .modifier(HoverTileSurface(isSelected: isSelected, fill: fill))
        .draggable(FaceDragPayload(faceIDs: isSelected ? state.selectedFaces(in: model.catalog).map(\.id) : [face.id], fileURL: face.fileURL)) {
            Label(face.fullName, glyph: "textformat").padding(6).fontwellGlass()
        }
        .contextMenu { FontContextMenu(faces: isSelected ? state.selectedFaces(in: model.catalog) : [face], state: state) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(face.fullName), \(FontStatus([activation]).title)"))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

struct FavoriteButton: View {
    var isFavorite: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            IndexGlyph(isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? Palette.accent : Palette.ink2)
        }
        .buttonStyle(.plain)
        .fwHelp(isFavorite ? "Remove star" : "Star")
        .accessibilityLabel(isFavorite ? "Remove star" : "Star")
    }
}

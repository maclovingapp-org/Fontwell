import AppKit
import CoreText
import SwiftUI

/// The library as a stack of full-width bands (owner decision, 12 Nov 2026): each family is a
/// band in its own colour (one of ten, from its name; owner decision, 14 Nov 2026: colour no
/// longer means category), with its name set large in the font itself and the preview
/// sample on the line below. Closed bands show the sample's top edge; the selected band opens
/// to show it in full, with the family's facts and actions.
///
/// Every band has one of two fixed heights (closed or open) worked out from the text size, so
/// the list never measures its rows, however many fonts there are.
struct FontBandsView: View {
    @Bindable var state: WorkspaceState
    var expandFamilies: Bool
    var previewText: String
    /// The band text size (Bands keep their own size, larger than the cards' preview size).
    var size: Double

    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Room at the top for the window's strip: the first band runs up under it, as in the
    /// design, and later bands scroll beneath it.
    var topInset: CGFloat = 0
    @FocusState private var isFocused: Bool
    @State private var width: CGFloat = 1000

    private var metrics: BandMetrics { BandMetrics(size: size) }

    var body: some View {
        let bands = state.bandLayout(catalog: model.catalog, expandFamilies: expandFamilies)
        let openItem = state.openItem
        let highlight = state.isSearchOpen ? state.searchText.trimmingCharacters(in: .whitespaces) : ""
        let metrics = metrics
        let sample = previewText.isEmpty ? PreviewPreset.sentence.text : previewText
        let showsFacts = BandColumns.showsFacts(width)
        let showsGlyph = BandColumns.showsGlyph(width)

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: GlassChromeMetrics.bandSpacing) {
                    ForEach(bands.ordered, id: \.self) { item in
                        let isOpen = item == openItem
                        // The first band's colour runs up under the strip.
                        let extra = item == bands.ordered.first ? topInset : 0
                        FontBandRow(
                            item: item,
                            position: (bands.positions[item] ?? 0) + 1,
                            category: bands.categories[item] ?? nil,
                            tone: bands.tones[item] ?? Palette.BandTone(index: 0),
                            isOpen: isOpen,
                            isSelected: state.selection.contains(item),
                            sample: sample,
                            height: isOpen ? metrics.openHeight : metrics.closedHeight,
                            extraTop: extra,
                            highlight: highlight,
                            metrics: metrics,
                            showsFacts: showsFacts,
                            showsGlyph: showsGlyph,
                            state: state,
                            expandFamilies: expandFamilies,
                            onClick: { click(item) },
                            onOpen: { openDetails(item) }
                        )
                        .id(item)
                    }
                }
                // Rounded bands, edge to edge (owner, 22 Nov 2026), with room under the last one.
                .padding(.bottom, GlassChromeMetrics.bandGap + GlassChromeMetrics.bandOverlap)
                // One band opens as another closes; the rest of the stack moves with them.
                .animation(Motion.gated(Motion.band, reduceMotion: reduceMotion, fallback: nil), value: openItem)
            }
            // Bands scroll up under the strip, but a band brought into view stops below it.
            .safeAreaPadding(.top, topInset)
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: state.scrollToItem) { _, item in
                guard let item else { return }
                withAnimation(Motion.gated(Motion.scroll, reduceMotion: reduceMotion, fallback: nil)) { proxy.scrollTo(item, anchor: nil) }
                state.scrollToItem = nil
            }
            .onChange(of: state.scrollToFamily) { _, id in
                guard let id else { return }
                let target: BrowserItemID? = bands.positions[.family(id)] != nil ? .family(id) : state.family(id)?.faceIDs.first.map(BrowserItemID.face)
                if let target { proxy.scrollTo(target, anchor: .top) }
                state.scrollToFamily = nil
            }
            .onChange(of: state.focusBrowserRequest) { _, _ in
                isFocused = true
                if let first = bands.ordered.first { proxy.scrollTo(first, anchor: .top) }
            }
            // Read the fonts for this list ahead of scrolling, in list order.
            .task(id: state.resultRevision) {
                var seen = Set<URL>()
                let urls = state.result.families.compactMap { model.catalog.face($0.representativeID)?.fileURL }.filter { seen.insert($0).inserted }
                await FontRenderCache.shared.prewarm(urls)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .task {
            // The window opens on the Overview, which has no bands, so the startup focus request
            // can't land here: take keyboard focus when the bands appear, so arrows, Space,
            // Return and Escape work at once. The search band keeps its field focused.
            try? await Task.sleep(for: .milliseconds(150))
            if !state.isSearchOpen { isFocused = true }
        }
        .onMoveCommand { direction in
            state.isPlaying = false
            // One column: up and left go back, down and right go forward.
            let vertical: MoveCommandDirection = switch direction {
            case .left: .up
            case .right: .down
            default: direction
            }
            state.moveSelection(vertical, ordered: bands.ordered, columns: 1, extend: NSEvent.modifierFlags.contains(.shift)) { item in
                representative(of: item)
            }
        }
        .onKeyPress(.space) {
            // Space plays and pauses; Return opens the details.
            state.isPlaying.toggle()
            return .handled
        }
        .onKeyPress(.return) {
            if let face = state.inspectedFace(in: model.catalog) { openWindow(id: "detail", value: face.id) }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fonts")
        .accessibilityIdentifier("font-bands")
    }

    private func representative(of item: BrowserItemID) -> UUID? {
        switch item {
        case .face(let id): id
        case .family(let id): state.family(id)?.representativeID
        }
    }

    /// Reads the current order when the click happens, so a band that didn't need redrawing
    /// never acts on an old list.
    private func click(_ item: BrowserItemID) {
        isFocused = true
        state.isPlaying = false
        let ordered = state.bandLayout(catalog: model.catalog, expandFamilies: expandFamilies).ordered
        state.select(item, ordered: ordered, modifiers: NSEvent.modifierFlags, representative: representative(of: item))
    }

    private func openDetails(_ item: BrowserItemID) {
        if let id = representative(of: item) { openWindow(id: "detail", value: id) }
    }
}

// MARK: - Metrics

/// Band heights for a text size. Closed: the name line plus the top of the sample line.
/// Open: both lines in full. Never smaller than the facts column needs.
struct BandMetrics: Equatable {
    var size: Double

    var lineHeight: CGFloat { Theme.previewLineHeight(size) }
    var topPadding: CGFloat { 8 }
    /// Before the stack: the part of a band you see.
    private var visibleClosed: CGFloat { max(84, (topPadding + lineHeight + CGFloat(size) * 0.3 + 8).rounded()) }
    /// Bands stack (owner, 21 Nov 2026): the band below covers the bottom 32 pt, so a closed band
    /// is 20 pt taller and an open band makes room for all of the overlap.
    var closedHeight: CGFloat { visibleClosed + GlassChromeMetrics.bandStackExtra }
    var openHeight: CGFloat { max(visibleClosed + 96, (topPadding + lineHeight * 2 + 14).rounded()) + GlassChromeMetrics.bandOverlap }
}

// MARK: - Layout cache

struct BandLayout {
    var ordered: [BrowserItemID] = []
    var positions: [BrowserItemID: Int] = [:]
    var categories: [BrowserItemID: FontCategory?] = [:]
    /// Each band's colour: its family's own, never the same as the band above (`Palette.bandTones`).
    var tones: [BrowserItemID: Palette.BandTone] = [:]
    /// Where each letter starts (A to Z, and # for anything else), when the list is in
    /// alphabetical order; empty otherwise. For the scrubber along the bottom.
    var letterStarts: [(letter: String, index: Int)] = []

    @MainActor
    static func build(state: WorkspaceState, catalog: CatalogStore, expand: Bool) -> BandLayout {
        var layout = BandLayout()
        layout.ordered = state.orderedItems(expandFamilies: expand, catalog: catalog)
        layout.positions.reserveCapacity(layout.ordered.count)
        layout.categories.reserveCapacity(layout.ordered.count)
        var names: [String] = []
        names.reserveCapacity(layout.ordered.count)
        var runs: [(letter: String, start: Int, length: Int)] = []
        for (index, item) in layout.ordered.enumerated() {
            layout.positions[item] = index
            let category: FontCategory? = switch item {
            case .family(let id): state.family(id).flatMap { catalog.face($0.representativeID)?.category }
            case .face(let id): catalog.face(id)?.category
            }
            layout.categories[item] = category
            let name: String = switch item {
            case .family(let id): state.family(id)?.name ?? ""
            case .face(let id): catalog.face(id)?.familyName ?? ""
            }
            let first = name.first(where: \.isLetter).map { String($0).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased() } ?? "#"
            let letter = ("A"..."Z").contains(first) && first.count == 1 ? first : "#"
            if runs.last?.letter != letter { runs.append((letter, index, 0)) }
            runs[runs.count - 1].length += 1
            names.append(name)
        }
        layout.tones = Dictionary(zip(layout.ordered, Palette.bandTones(names: names)), uniquingKeysWith: { first, _ in first })
        // Letters only make sense in alphabetical order: then each letter is one long run (a
        // few strays, like "-OC Bartók" sorting first, are ignored). Otherwise no letters.
        let distinct = Set(runs.map(\.letter)).count
        if runs.count <= distinct * 2 {
            var longest: [String: (start: Int, length: Int)] = [:]
            for run in runs where run.length > (longest[run.letter]?.length ?? 0) { longest[run.letter] = (run.start, run.length) }
            layout.letterStarts = longest.map { (letter: $0.key, index: $0.value.start) }.sorted { $0.index < $1.index }
        }
        return layout
    }
}

/// Remembers the last layout; not observed, so filling it never triggers a redraw.
final class BandLayoutCache {
    private var key: (revision: Int, expand: Bool)?
    private var value = BandLayout()

    @MainActor
    func layout(revision: Int, expand: Bool, build: () -> BandLayout) -> BandLayout {
        if let key, key.revision == revision, key.expand == expand { return value }
        value = build()
        key = (revision, expand)
        return value
    }
}

// MARK: - One band

/// One band in the list. This cheap wrapper reads the stores (the activation state, stars, the
/// catalog) and hands plain values to `FontBand`, which redraws only when its own values change.
/// Performance (21 Nov 2026): before this, every visible band redrew its specimen text when any
/// font was starred, activated or selected, because each band read the whole activation
/// snapshot, the favourites and the selection itself.
struct FontBandRow: View {
    var item: BrowserItemID
    var position: Int
    var category: FontCategory?
    var tone: Palette.BandTone
    var isOpen: Bool
    var isSelected: Bool
    var sample: String
    var height: CGFloat
    var extraTop: CGFloat = 0
    var highlight: String = ""
    var metrics: BandMetrics
    var showsFacts: Bool
    var showsGlyph: Bool
    var state: WorkspaceState
    var expandFamilies: Bool
    var onClick: () -> Void
    var onOpen: () -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        FontBand(
            item: item, content: BandContent(item: item, state: state, model: model),
            catalogVersion: model.catalog.snapshot.version,
            position: position, category: category, tone: tone, isOpen: isOpen, isSelected: isSelected,
            sample: sample, height: height, extraTop: extraTop, highlight: highlight, metrics: metrics,
            showsFacts: showsFacts, showsGlyph: showsGlyph, expandFamilies: expandFamilies,
            state: state, onClick: onClick, onOpen: onOpen
        )
        .equatable()
    }
}

struct FontBand: View, Equatable {
    var item: BrowserItemID
    /// What the band shows, read by `FontBandRow`.
    var content: BandContent
    /// The catalog's version, so a font whose file changed redraws.
    var catalogVersion: Int
    var position: Int
    var category: FontCategory?
    /// The band's colour (from the family's name, not its category).
    var tone: Palette.BandTone
    var isOpen: Bool
    var isSelected: Bool
    var sample: String
    /// The band's height (closed or open); its content is cut to it, for drawing, clicks and
    /// VoiceOver alike.
    var height: CGFloat
    /// How far the band's colour reaches up above it (the first band, under the window's strip).
    var extraTop: CGFloat = 0
    /// Search text to mark in the name.
    var highlight: String = ""
    var metrics: BandMetrics
    var showsFacts: Bool
    var showsGlyph: Bool
    /// Not drawn; compared so the click action never keeps an old list order.
    var expandFamilies: Bool
    var state: WorkspaceState
    var onClick: () -> Void
    var onOpen: () -> Void

    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    /// Everything the band draws; the store, the actions and the closures are left out.
    nonisolated static func == (a: FontBand, b: FontBand) -> Bool {
        MainActor.assumeIsolated {
            guard a.item == b.item, a.content == b.content, a.catalogVersion == b.catalogVersion else { return false }
            guard a.position == b.position, a.category == b.category, a.tone == b.tone else { return false }
            guard a.isOpen == b.isOpen, a.isSelected == b.isSelected, a.sample == b.sample else { return false }
            guard a.height == b.height, a.extraTop == b.extraTop, a.highlight == b.highlight else { return false }
            guard a.metrics == b.metrics, a.showsFacts == b.showsFacts, a.showsGlyph == b.showsGlyph else { return false }
            return a.expandFamilies == b.expandFamilies && a.state === b.state
        }
    }

    var body: some View {
        #if DEBUG
        let _ = BandRenderCounter.bump()
        #endif
        let fill = Palette.band(tone)
        HStack(alignment: .top, spacing: 0) {
            specimen(content, fill: fill)
            if showsFacts {
                Rectangle()
                    .fill(Palette.ink.opacity(0.22))
                    .frame(width: 1)
                    .padding(.top, 10)
                    .accessibilityHidden(true)
                BandFacts(content: content, category: category, isOpen: isOpen, showsGlyph: showsGlyph, state: state)
                    .frame(width: BandColumns.factsWidth(showsGlyph: showsGlyph), alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height, alignment: .top)
        .clipped()
        .foregroundStyle(Palette.ink)
        .environment(\.cardFill, fill)
        .clipShape(GlassChromeMetrics.bandShape)
        .background(StackedBandBackground(fill: fill, extraTop: extraTop, isLifted: isOpen))
        .overlay {
            // Hover darkens the band slightly; a selected band that isn't the open one gets an
            // ink rule on its leading edge (shape, not colour alone).
            if isHovered && !isOpen { GlassChromeMetrics.bandShape.fill(Palette.ink.opacity(0.05)).allowsHitTesting(false) }
        }
        .overlay(alignment: .leading) {
            if isSelected && !isOpen {
                Capsule().fill(Palette.ink).frame(width: 5).padding(.vertical, 14).padding(.leading, 5).allowsHitTesting(false)
            }
        }
        // Hover shading fades in and out, like the chrome's hover.
        .animation(Motion.hover, value: isHovered)
        .contentShape(GlassChromeMetrics.bandShape)
        .onHover { isHovered = $0 }
        .onTapGesture { onClick() }
        .simultaneousGesture(TapGesture(count: 2).onEnded { onOpen() })
        .draggable(FaceDragPayload(faceIDs: dragFaces(content).map(\.id), fileURL: content.faces.first?.fileURL ?? URL(fileURLWithPath: "/"))) {
            Label(content.title, glyph: "textformat").padding(6).fontwellGlass()
        }
        // The selection is read when the menu is built, in its own view, not by the band.
        .contextMenu { BandContextMenu(faces: content.faces, isSelected: isSelected, state: state) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(content.accessibilityLabel(category: category)))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { onClick() }
        .accessibilityAction(named: "Activate") { FontActionRunner(model: model, state: state).activate(content.faces) }
        .accessibilityAction(named: "Deactivate") { FontActionRunner(model: model, state: state).deactivate(content.faces) }
        .accessibilityAction(named: content.isFavorite ? "Remove Star" : "Star") { model.organization.toggleFavorite(content.faces.map(\.metadataKey)) }
        .accessibilityAction(named: "Show Details") { onOpen() }
        .accessibilityIdentifier("band-\(content.title)")
    }

    /// Actions and drags cover the whole selection when this band is part of it.
    private func dragFaces(_ content: BandContent) -> [FontFace] {
        isSelected ? state.selectedFaces(in: model.catalog) : content.faces
    }

    private func specimen(_ content: BandContent, fill: Color) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 12) {
                Text(position.formatted())
                    .font(.fw(.small, .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Palette.ink.opacity(0.1)))
                    .accessibilityHidden(true)
                if isOpen {
                    Button(action: onOpen) {
                        IndexGlyph("arrow.up.right", size: 15)
                            .foregroundStyle(Palette.onInk)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Palette.ink))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .fwHelp("Show details (Return)")
                    .accessibilityLabel("Show details")
                    .transition(.opacity)
                }
            }
            .padding(.top, 10)
            BandSpecimen(title: content.title, sample: sample, native: content.native, lineHeight: metrics.lineHeight, highlight: highlight) { text, isTitle in
                FontPreviewText(face: content.representative, text: text, size: metrics.size, highlight: isTitle ? highlight : "")
            }
            .bandParallax()
            .padding(.top, metrics.topPadding)
        }
        .padding(.leading, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
/// How many times a band has drawn its body, for the re-render tests.
@MainActor
enum BandRenderCounter {
    static var count = 0
    static func bump() { count &+= 1 }
}
#endif

/// The band's context menu: the whole selection when the band is part of it.
private struct BandContextMenu: View {
    var faces: [FontFace]
    var isSelected: Bool
    var state: WorkspaceState
    @Environment(AppModel.self) private var model

    var body: some View {
        FontContextMenu(faces: isSelected ? state.selectedFaces(in: model.catalog) : faces, state: state)
    }
}

/// What a band shows, gathered by `FontBandRow`.
@MainActor
struct BandContent: Equatable {
    var title: String
    var faces: [FontFace]
    var representative: FontFace?
    var status: FontStatus
    var isFavorite: Bool
    /// The sample in the font's own script, when that isn't Latin.
    var native: NativeSample?

    init(item: BrowserItemID, state: WorkspaceState, model: AppModel) {
        switch item {
        case .family(let id):
            let family = state.family(id)
            let faces = family.map { model.catalog.faces(in: $0) } ?? []
            title = family?.name ?? id
            self.faces = faces
            representative = family.flatMap { model.catalog.face($0.representativeID) } ?? faces.first
        case .face(let id):
            let face = model.catalog.face(id)
            title = face.map { "\($0.familyName) \($0.displayStyle)" } ?? ""
            faces = face.map { [$0] } ?? []
            representative = face
        }
        status = FontStatus(faces.map { model.activation.state(for: $0) })
        isFavorite = faces.contains { model.organization.isFavorite($0.metadataKey) }
        native = representative?.nativeSample
    }

    /// Faces compare by identity (the catalog version covers changes to a face).
    nonisolated static func == (a: BandContent, b: BandContent) -> Bool {
        MainActor.assumeIsolated {
            a.title == b.title && a.status == b.status && a.isFavorite == b.isFavorite
                && a.representative?.id == b.representative?.id
                && a.faces.count == b.faces.count && a.faces.elementsEqual(b.faces) { $0.id == $1.id }
        }
    }

    var stylesText: String { faces.count == 1 ? String(localized: "1 style") : String(localized: "\(faces.count) styles") }

    func accessibilityLabel(category: FontCategory?) -> String {
        var parts = [title, stylesText, status.title]
        if let category { parts.insert(category.displayName, at: 1) }
        if isFavorite { parts.append(String(localized: "starred")) }
        return parts.joined(separator: ", ")
    }
}

/// The facts column on the right of every band. The search band uses the same numbers, so its
/// divider and text line up with the bands below it.
enum BandColumns {
    static func showsFacts(_ width: CGFloat) -> Bool { width >= 760 }
    static func showsGlyph(_ width: CGFloat) -> Bool { width >= 1080 }
    static func factsWidth(showsGlyph: Bool) -> CGFloat { showsGlyph ? 420 : 300 }
    /// From the divider to the facts' text.
    static let factsInset: CGFloat = 16
}

/// The band's right-hand column: category, styles, state and source, the actions when open,
/// and the family's first letter as an outline.
private struct BandFacts: View {
    var content: BandContent
    var category: FontCategory?
    var isOpen: Bool
    var showsGlyph: Bool
    var state: WorkspaceState

    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(category.map { "\($0.displayName) · \(content.stylesText)" } ?? content.stylesText)
                    .font(.fw(.small, .semibold))
                    .lineLimit(1)
                // The state as a pill: a solid ink pill when on, an outline when off. A click
                // turns the family (or the style) on or off.
                FontStatusPill(faces: content.faces)
                if let source = content.representative?.sourceLabel, !source.isEmpty {
                    Text(source)
                        .font(.fw(.small))
                        .lineLimit(1)
                        .padding(.top, 2)
                }
                Spacer(minLength: 8)
                if isOpen {
                    BandActions(content: content, state: state)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The name's first letter (skipping marks like the dash in "-OC Bartók"), or a letter
            // of the font's own script.
            if showsGlyph, let face = content.representative, let letter = content.native?.letter ?? content.title.first(where: \.isLetter) {
                GlyphOutline(face: face, character: letter, size: 104, filled: category == .script)
                    .frame(width: 104, height: 104)
                    // The letter sits deeper still.
                    .bandParallax(0.045, limit: 12)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, BandColumns.factsInset)
        .padding(.trailing, 20)
        .padding(.top, 12)
        // The band below covers the bottom 32 pt: the open band's buttons stay above it.
        .padding(.bottom, 16 + GlassChromeMetrics.bandOverlap)
    }

}

/// An open band's buttons. Its own view, so only the open band follows every activation change.
private struct BandActions: View {
    var content: BandContent
    var state: WorkspaceState

    @Environment(AppModel.self) private var model

    var body: some View {
        let runner = FontActionRunner(model: model, state: state)
        let canActivate = content.faces.contains { face in
            let current = model.activation.state(for: face)
            return !current.isActive && current != .unsupported && current != .unavailable
        }
        let canDeactivate = content.faces.contains { model.activation.state(for: $0) == .activeByFontwell || model.activation.state(for: $0) == .activeTemporarily }
        return HStack(spacing: 6) {
            if canActivate {
                Button("Activate") { runner.activate(content.faces) }
                    .buttonStyle(IndexButtonStyle(kind: .primary, height: 30))
                Button("Until Quit") { runner.activate(content.faces, temporary: true) }
                    .buttonStyle(BandOutlineButtonStyle())
                    .fwHelp("Activate until you quit Fontwell")
            } else if canDeactivate {
                Button("Deactivate") { runner.deactivate(content.faces) }
                    .buttonStyle(IndexButtonStyle(kind: .primary, height: 30))
            }
            Button {
                model.organization.toggleFavorite(content.faces.map(\.metadataKey))
            } label: {
                IndexGlyph(content.isFavorite ? "star.fill" : "star", size: 13)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(BandOutlineButtonStyle(circle: true))
            .fwHelp(content.isFavorite ? "Remove star (⌘D)" : "Star (⌘D)")
            .accessibilityLabel(content.isFavorite ? "Remove star" : "Star")
        }
        .fixedSize()
    }
}

/// A pill (or circle) outlined in ink, for secondary actions on a band's colour.
struct BandOutlineButtonStyle: ButtonStyle {
    var circle = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.fw(.small, .semibold))
            .padding(.horizontal, circle ? 0 : 12)
            .frame(height: 30)
            .foregroundStyle(Palette.ink)
            .background {
                if circle {
                    Circle().strokeBorder(Palette.ink.opacity(0.8), lineWidth: 1.5)
                } else {
                    Capsule().strokeBorder(Palette.ink.opacity(0.8), lineWidth: 1.5)
                }
            }
            .background {
                if configuration.isPressed { Capsule().fill(Palette.ink.opacity(0.12)) }
            }
            .contentShape(Capsule())
    }
}

// MARK: - Outlined glyph

/// One character of a font drawn as its outline (or filled, for scripts whose thin strokes
/// would vanish as an outline), from the font's own glyph path.
struct GlyphOutline: View {
    var face: FontFace
    var character: Character
    var size: CGFloat
    var filled = false

    var body: some View {
        if let path = GlyphPathCache.shared.path(face: face, character: character, size: size) {
            let shape = Path(path)
            Group {
                if filled {
                    shape.fill(Palette.ink)
                } else {
                    shape.stroke(Palette.ink, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                }
            }
            .frame(width: size, height: size, alignment: .bottomTrailing)
        }
    }
}

/// Glyph outlines fitted into a square, made once per face, character and size.
final class GlyphPathCache: @unchecked Sendable {
    static let shared = GlyphPathCache()
    private let cache = NSCache<NSString, CGPath>()

    func path(face: FontFace, character: Character, size: CGFloat) -> CGPath? {
        guard let ctFont = FontRenderCache.shared.font(for: face, size: size) else { return nil }
        return path(font: ctFont, key: face.id.uuidString, character: character, size: size)
    }

    /// The same for a font that isn't in the catalog (a Google preview file), keyed by `key`.
    func path(font ctFont: CTFont, key base: String, character: Character, size: CGFloat) -> CGPath? {
        let key = "\(base)|\(character)|\(size)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let units = Array(String(character).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard CTFontGetGlyphsForCharacters(ctFont, units, &glyphs, units.count), let glyph = glyphs.first, glyph != 0,
              let raw = CTFontCreatePathForGlyph(ctFont, glyph, nil) else { return nil }
        let bounds = raw.boundingBoxOfPath
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        // Fit inside the square, flip to SwiftUI's downward y, and sit it on the bottom-trailing corner.
        let scale = min(1, (size - 4) / max(bounds.width, bounds.height))
        var transform = CGAffineTransform(translationX: size - 2, y: size - 2)
            .scaledBy(x: scale, y: -scale)
            .translatedBy(x: -bounds.maxX, y: -bounds.minY)
        guard let fitted = raw.copy(using: &transform) else { return nil }
        cache.setObject(fitted, forKey: key)
        return fitted
    }
}

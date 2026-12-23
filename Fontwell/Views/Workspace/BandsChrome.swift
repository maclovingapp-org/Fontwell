import AppKit
import SwiftUI

// The window's frame in the Bands design (owner decision, 12 Nov 2026): a thin strip along the
// top (over the first band, beside the window buttons), a bottom bar with the A to Z scrubber,
// the position counter, play, previous/next and search, the search band (⌘F) and Go to (⌘L).

enum BandsChromeMetrics {
    /// The strip along the top of the container: 14 pt, a 36 pt row of glass controls, 14 pt.
    static let stripHeight: CGFloat = GlassChromeMetrics.barInset * 2 + GlassChromeMetrics.control

    /// Whether the strip floats over this page with no bar of its own: the font lists and the
    /// Overview (owner, 14 Nov 2026), whose first band runs up under the pills to the window's
    /// top edge and whose other bands scroll beneath them. Google Fonts too, now that its
    /// controls are in the strip (owner, 25 Nov 2026). Icon Fonts, Smart Filters and App Sets
    /// start with their own content, so the strip keeps a paper bar there.
    static func stripFloats(over scope: SidebarItem) -> Bool {
        scope.isFontBrowser || scope == .overview || scope == .google
    }

    /// Whether the strip is drawn on a paper bar: over Go to and the pages it doesn't float
    /// over. The search band takes the bar's place while it is open.
    static func stripHasBar(scope: SidebarItem, showsGoTo: Bool, isSearchOpen: Bool) -> Bool {
        !isSearchOpen && (showsGoTo || !stripFloats(over: scope))
    }
}

// MARK: - Pills

/// The small pill in the strip: ink at 9% on whatever is underneath (it reads on every band
/// colour), ink with paper text when on.
struct StripPillStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        StripPill(configuration: configuration, isOn: isOn)
    }
}

private struct StripPill: View {
    var configuration: ButtonStyleConfiguration
    var isOn: Bool
    @Environment(\.isInStripGroup) private var inGroup
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.selectionNamespace) private var selectionNamespace
    @Namespace private var ownSelection
    @State private var isHovered = false

    // Liquid Glass (owner, 21 Nov 2026): on its own a pill is a 36 pt glass capsule (accent-
    // tinted when on); inside a group it is a 30 pt segment that shows only its selection.
    var body: some View {
        let label = configuration.label
            .font(.fw(.body, .medium))
            .lineLimit(1)
            .padding(.horizontal, inGroup ? 11 : 14)
            .foregroundStyle(isOn ? Color.white : Palette.ink)
            .opacity(isEnabled ? 1 : 0.4)
        if inGroup {
            label
                .frame(height: GlassChromeMetrics.control - 2 * GlassChromeMetrics.segmentInset)
                .background {
                    // The selected segment slides between segments in a group that allows it
                    // (`.slidingSelection(in:value:)`); hover fades, press shows on mouse-down.
                    if isOn {
                        Capsule().fill(Color.accentColor)
                            .selectionGeometry(selectionNamespace, fallback: ownSelection)
                    } else {
                        Capsule().fill(Palette.ink.opacity(configuration.isPressed ? 0.14 : (isHovered ? 0.08 : 0)))
                            .animation(configuration.isPressed ? nil : Motion.hover, value: isHovered)
                    }
                }
                .contentShape(Capsule())
                .onHover { isHovered = $0 }
        } else {
            label
                .frame(height: GlassChromeMetrics.control)
                .frame(minWidth: GlassChromeMetrics.control)
                .contentShape(Capsule())
                .chromeGlass(in: Capsule(), tint: isOn ? .accentColor : nil)
        }
    }
}

extension View {
    /// A menu button drawn as a strip pill. Use it on an `FWMenu` (the menu modifiers only
    /// matter to a few older call sites outside the window chrome and do nothing on FWMenu).
    func stripMenuStyle(isOn: Bool = false) -> some View {
        self
            .menuStyle(.button)
            .buttonStyle(StripPillStyle(isOn: isOn))
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

// MARK: - Top strip

struct BandsTopStrip: View {
    @Bindable var state: WorkspaceState
    var scope: SidebarItem
    var isFontBrowser: Bool
    var showsPreviewControls: Bool
    @Binding var previewText: String
    @Binding var size: Double
    @Binding var sort: SortDescriptor
    @Binding var expandFamilies: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsActivity: Bool { model.jobs.isBusy || !model.jobs.issues.isEmpty }
    /// Google Fonts puts its own choices in the strip, like the font pages (owner, 25 Nov 2026).
    private var showsGoogleControls: Bool { scope == .google && !model.google.families.isEmpty && !state.showCollections }

    var body: some View {
        GlassEffectContainer(spacing: GlassChromeMetrics.groupSpacing) {
        HStack(spacing: GlassChromeMetrics.groupSpacing) {
            if isFontBrowser { StripCategoryChips(state: state) }
            if showsGoogleControls { GoogleStripChips(state: state) }
            titleButton
                .frame(maxWidth: .infinity)
                .layoutPriority(-1)
            ContextHeader(scope: scope, state: state, showsTitle: false)
            if showsPreviewControls || isFontBrowser {
                HStack(spacing: 2) {
                    if showsPreviewControls {
                        StripSampleMenu(previewText: $previewText)
                        StripSizePill(size: $size)
                    }
                    if isFontBrowser { viewControls }
                    if showsGoogleControls { GoogleStripControls(state: state) }
                }
                .stripGroup()
                .fixedSize()
            }
            HStack(spacing: 2) {
                AddMenu(state: state, inStrip: true)
                ActivityButton(state: state, inStrip: true)
            }
            .stripGroup()
            .fixedSize()
        }
        }
        // When Activity joins the "+" capsule (an import starts, an issue appears) the glass
        // grows to take it, and shrinks back when it leaves; the system re-derives the glass
        // every frame. Reduce Motion: the capsule changes size at once.
        .animation(Motion.gated(Motion.panel, reduceMotion: reduceMotion, fallback: nil), value: showsActivity)
        // The window buttons float on the left of the strip (edge to edge, 22 Nov 2026).
        .padding(.leading, GlassChromeMetrics.windowButtonsInset)
        .padding(.trailing, GlassChromeMetrics.barInset)
        .padding(.top, GlassChromeMetrics.barInset)
        .frame(height: BandsChromeMetrics.stripHeight, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Toolbar")
        .accessibilityIdentifier("top-strip")
    }

    @ViewBuilder private var viewControls: some View {
                StripSortMenu(sort: $sort, expandFamilies: $expandFamilies)
                Button {
                    state.showActivity = false
                    state.showFilterPanel.toggle()
                } label: {
                    Text(state.filters.activeCount > 0 ? "Filters \(state.filters.activeCount)" : "Filters")
                }
                .buttonStyle(StripPillStyle(isOn: state.showFilterPanel || state.filters.activeCount > 0))
                .fwHelp("Filter by category, weight, width, language and more (⌥⌘F)")
                .accessibilityIdentifier("filters-button")
    }

    private var titleButton: some View {
        Button {
            state.showCollections.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(title).font(.fw(.body, .semibold))
                if !facts.isEmpty {
                    Text(facts).font(.fw(.body, .medium)).foregroundStyle(Palette.ink.opacity(0.66))
                }
                IndexGlyph("chevron.down", size: 9)
                    .rotationEffect(.degrees(state.showCollections ? 180 : 0))
            }
            .lineLimit(1)
        }
        .buttonStyle(StripPillStyle())
        .fwHelp("Go to a place or collection (⌘L)")
        .accessibilityLabel("Go to: \(title)")
        .accessibilityIdentifier("go-to-button")
    }

    private var title: String { Self.title(for: scope, model: model) }

    static func title(for scope: SidebarItem, model: AppModel) -> String {
        switch scope {
        case .library(let id): model.libraries.library(id)?.name ?? ""
        case .set(let id): model.libraries.set(id)?.name ?? ""
        case .folder(let id, let subpath): subpath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? model.folders.folder(id)?.name ?? ""
        case .tag(let id): model.organization.tagPath(id)
        case .smartFilter(let id): model.organization.smartFilters.first { $0.id == id }?.name ?? ""
        case .appSet(let id): model.organization.appSets.first { $0.id == id }?.name ?? ""
        default: scope.defaultTitle
        }
    }

    private var facts: String {
        switch scope {
        case .overview: return Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .google:
            if model.google.isRefreshing { return String(localized: "Syncing…") }
            let count = model.google.families.count
            guard count > 0 else { return "" }
            return String(localized: "\(count.formatted()) families · \(model.google.downloaded.count) downloaded")
        case .icons, .smartFilters, .appSets: return ""
        default:
            let families = state.result.families.count
            guard families > 0 else { return "" }
            let faces = state.result.faceCount
            return [families == 1 ? String(localized: "1 family") : String(localized: "\(families.formatted()) families"),
                    faces == 1 ? String(localized: "1 style") : String(localized: "\(faces.formatted()) styles")].joined(separator: " · ")
        }
    }
}

/// All · Sans · Serif · Display · Script · Mono, each name set in an example of its category. A click shows only
/// that category (again shows all); Option-click combines.
struct StripCategoryChips: View {
    @Bindable var state: WorkspaceState
    static let categories: [FontCategory] = [.sansSerif, .serif, .display, .script, .monospace]
    private var selected: Set<FontCategory> { state.filters.categories }
    @Namespace private var selection

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                Button("All") { state.filters.categories = [] }
                    .buttonStyle(StripPillStyle(isOn: selected.isEmpty))
                    .accessibilityAddTraits(selected.isEmpty ? .isSelected : [])
                    .accessibilityIdentifier("category-all")
                ForEach(Self.categories) { category in
                    Button { tap(category) } label: {
                        // Each name is set in an example of its category, so the chips show
                        // what Sans, Serif, Display, Script and Mono look like. No colour dot:
                        // band colours don't mean a category (owner, 14 Nov 2026).
                        Text(category == .monospace ? String(localized: "Mono") : category == .sansSerif ? String(localized: "Sans") : category.displayName)
                            .font(.category(category, size: 13))
                    }
                    .buttonStyle(StripPillStyle(isOn: selected.contains(category)))
                    .accessibilityLabel(category.displayName)
                    .accessibilityAddTraits(selected.contains(category) ? .isSelected : [])
                    .fwHelp("Show only \(category.displayName) fonts. Option-click to combine categories.")
                    .accessibilityIdentifier("category-\(category.rawValue)")
                }
            }
            // One category at a time: its selection slides from chip to chip. Option-click
            // combinations show each selection in place.
            .slidingSelection(in: selection, value: selected, isEnabled: selected.count <= 1)
            .stripGroup()
            .fixedSize()
            // Too narrow for the chips: one pill with a menu of the categories.
            FWMenu {
                FWMenuItem(String(localized: "All"), checked: selected.isEmpty) { state.filters.categories = [] }
                FWMenuDivider()
                for category in Self.categories {
                    FWMenuItem(category.displayName, checked: selected.contains(category)) { tap(category, combine: true) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(selected.isEmpty ? String(localized: "All") : selected.count == 1 ? (selected.first?.displayName ?? "") : String(localized: "\(selected.count) Categories"))
                    IndexGlyph("chevron.down", size: 8)
                }
            }
            .buttonStyle(StripPillStyle(isOn: !selected.isEmpty))
            .fixedSize()
            .accessibilityLabel("Categories")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Categories")
        .accessibilityIdentifier("category-chips")
    }

    private func tap(_ category: FontCategory, combine: Bool = false) {
        var updated = selected
        if combine || NSEvent.modifierFlags.contains(.option) {
            if updated.contains(category) { updated.remove(category) } else { updated.insert(category) }
        } else {
            updated = updated == [category] ? [] : [category]
        }
        state.filters.categories = updated
    }
}

/// The preview sample: Sentence, Alphabet, Capitals, saved samples, or your own text (⌘E).
struct StripSampleMenu: View {
    @Binding var previewText: String
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.previewCustomText) private var customText = ""
    @State private var editing = false

    private var currentName: String {
        if previewText.isEmpty { return PreviewPreset.sentence.name }
        if let preset = model.presets.allPresets.first(where: { $0.text == previewText }) { return preset.name }
        return String(localized: "Your text")
    }

    var body: some View {
        FWMenu(minWidth: 220) {
            for preset in model.presets.allPresets.filter({ !$0.text.isEmpty }) {
                FWMenuItem(preset.name, checked: previewText == preset.text) { previewText = preset.text }
            }
            FWMenuDivider()
            FWMenuItem(String(localized: "Your Text…"), shortcut: "⌘E") { startEditing() }
        } label: {
            HStack(spacing: 5) {
                Text(currentName)
                IndexGlyph("chevron.down", size: 8)
            }
        }
        .buttonStyle(StripPillStyle(isOn: editing))
        .fixedSize()
        .fwHelp("Preview sample (⌘E to type your own)")
        .accessibilityLabel("Preview sample: \(currentName)")
        .accessibilityIdentifier("preview-sample")
        // The panel is its own window: it gets the app model and settings, and the preview text
        // as a binding.
        .fwPopover(isPresented: $editing) {
            StripSampleTextPanel(previewText: $previewText) { editing = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fontwellEditPreview)) { _ in startEditing() }
    }

    private func startEditing() {
        if !customText.isEmpty { previewText = customText }
        editing = true
    }
}

/// Your own preview text, in the sample menu's popover.
private struct StripSampleTextPanel: View {
    @Binding var previewText: String
    var done: () -> Void
    @AppStorage(SettingsKey.previewCustomText) private var customText = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your text").font(.fw(.body, .semibold))
            TextField("Your text", text: $customText, prompt: Text("Type anything").foregroundStyle(Palette.ink3), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .focused($fieldFocused)
                .padding(.vertical, 6)
                .fwField(isFocused: fieldFocused)
                .onChange(of: customText) { _, value in
                    previewText = value.isEmpty ? PreviewPreset.defaultText : value
                }
                .onSubmit { done() }
                .accessibilityIdentifier("preview-text")
            Text("Empty text shows the Sentence.").font(.fw(.small)).foregroundStyle(Palette.ink2)
        }
        .foregroundStyle(Palette.ink)
        .padding(16)
        .frame(width: 300)
        .task {
            // As with the search band: focus once the panel's field is in its window.
            for delay in [0, 50, 150, 400] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                fieldFocused = true
                try? await Task.sleep(for: .milliseconds(30))
                if fieldFocused { return }
            }
        }
    }
}

/// The text size: "72 pt" opens a slider, − / + and common sizes.
struct StripSizePill: View {
    @Binding var size: Double
    @State private var showsSize = false

    var body: some View {
        Button { showsSize.toggle() } label: {
            HStack(spacing: 5) {
                Text(verbatim: "\(Int(size)) pt").monospacedDigit()
                IndexGlyph("chevron.down", size: 8)
            }
        }
        .buttonStyle(StripPillStyle(isOn: showsSize))
        .fwHelp("Text size (⌘+ / ⌘−, ⌘0 resets)")
        .accessibilityLabel("Text size")
        .accessibilityValue("\(Int(size)) points")
        .accessibilityIdentifier("preview-size")
        .fwPopover(isPresented: $showsSize) {
            StripSizePanel(size: $size)
        }
    }
}

/// The size popover: the value, − / + around a slider, and common sizes. It keeps its own copy
/// of the size (it lives in its own window, so it wouldn't see the binding change) and writes
/// every change through.
private struct StripSizePanel: View {
    @Binding var size: Double
    @State private var value: Double = 72

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Text size").font(.fw(.body, .semibold))
                Spacer()
                Text(verbatim: "\(Int(value)) pt").font(.fw(.title3, .semibold)).monospacedDigit()
            }
            HStack(spacing: 8) {
                Button { value = max(10, value - 4) } label: { IndexGlyph("minus") }
                    .buttonStyle(IndexIconButtonStyle(size: 26))
                    .accessibilityLabel("Smaller")
                IndexSlider(value: $value, range: 10...160, width: 170)
                    .accessibilityLabel("Text size")
                    .accessibilityValue("\(Int(value)) points")
                Button { value = min(160, value + 4) } label: { IndexGlyph("plus") }
                    .buttonStyle(IndexIconButtonStyle(size: 26))
                    .accessibilityLabel("Larger")
            }
            HStack(spacing: 6) {
                ForEach([36.0, 48, 72, 96, 120], id: \.self) { preset in
                    Button("\(Int(preset))") { value = preset }
                        .buttonStyle(StripPillStyle(isOn: Int(value) == Int(preset)))
                }
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(16)
        .frame(width: 290)
        .onAppear { value = size }
        .onChange(of: value) { _, newValue in size = newValue }
    }
}

/// Sort: "A to Z", "Z to A" or the sort's name.
struct StripSortMenu: View {
    @Binding var sort: SortDescriptor
    @Binding var expandFamilies: Bool

    private var title: String {
        if sort.key == .name { return sort.ascending ? String(localized: "A to Z") : String(localized: "Z to A") }
        return sort.key.title
    }

    var body: some View {
        FWMenu(minWidth: 240) {
            FWMenuHeader(String(localized: "Sort By"))
            for key in SortKey.allCases {
                FWMenuItem(key.title, checked: sort.key == key) { sort.key = key }
            }
            FWMenuDivider()
            FWMenuToggle(String(localized: "Ascending"), isOn: $sort.ascending)
            if sort.key == .random {
                FWMenuItem(String(localized: "Shuffle Again")) { sort.randomSeed = UInt64.random(in: 1...UInt64.max) }
            }
            FWMenuDivider()
            FWMenuToggle(String(localized: "Show Every Style"), isOn: $expandFamilies, shortcut: "⌘G")
        } label: {
            HStack(spacing: 5) {
                Text(title)
                IndexGlyph("chevron.down", size: 8)
            }
        }
        .buttonStyle(StripPillStyle())
        .fixedSize()
        .fwHelp("Sort and grouping")
        .accessibilityLabel("Sort: \(title)")
        .accessibilityIdentifier("sort-menu")
    }
}

// MARK: - Bottom bar

/// The bar along the bottom of the main window (owner request, 12 Nov 2026): the places as one
/// row of large labels (the current one an ink pill), Collections (Go to), and the black search
/// circle. On a font list in bands the A to Z scrubber sits above them, with the open band's
/// position and play at its end.
struct BandsBottomBar: View {
    @Bindable var state: WorkspaceState
    /// The bands being shown, for the scrubber; `nil` hides it (Overview, Google Fonts, Icons…).
    var layout: BandLayout?
    /// Whether this page has the search band; elsewhere the circle searches All Fonts.
    var supportsSearch: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.hiddenBuiltInSources) private var hiddenSourcesRaw = ""
    /// While the pointer drags the scrubber, its marker follows the pointer 1:1, unanimated.
    @State private var isScrubbing = false

    private var count: Int { layout?.ordered.count ?? 0 }
    private var position: Int? { layout.flatMap { layout in state.openItem.flatMap { layout.positions[$0] } } }

    /// How much of the container the bar covers, for the content's bottom inset.
    static func height(showsScrubber: Bool) -> CGFloat {
        GlassChromeMetrics.barInset + GlassChromeMetrics.bottomControl
            + (showsScrubber ? scrubberHeight + GlassChromeMetrics.groupSpacing : 0) + 8
    }

    static let scrubberHeight: CGFloat = 44

    var body: some View {
        // Liquid Glass (owner, 21 Nov 2026): the bar floats over the bands, 14 pt from the
        // container's edges; the scrubber is a glass capsule above the places.
        GlassEffectContainer(spacing: GlassChromeMetrics.groupSpacing) {
            VStack(spacing: GlassChromeMetrics.groupSpacing) {
                if layout != nil {
                    HStack(spacing: 14) {
                        scrubber
                            .frame(height: 36)
                        positionAndPlay
                    }
                    .padding(.leading, 20)
                    .padding(.trailing, 4)
                    .frame(height: Self.scrubberHeight)
                    .glassEffect(GlassChromeMetrics.barGlass, in: Capsule())
                    // The scrubber resolves out of the backdrop rather than fading.
                    .glassEffectTransition(.materialize)
                }
                HStack(spacing: GlassChromeMetrics.groupSpacing) {
                    ViewThatFits(in: .horizontal) {
                        row(size: 15)
                        row(size: 13)
                        row(size: 12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    searchButton
                }
            }
        }
        .padding(.horizontal, GlassChromeMetrics.barInset)
        .padding(.bottom, GlassChromeMetrics.barInset)
        .padding(.top, 8)
        // Play and the arrow keys move the marker and roll the counter; a drag moves them with
        // the pointer. Reduce Motion: they jump.
        .animation(isScrubbing ? nil : Motion.gated(Motion.scrub, reduceMotion: reduceMotion, fallback: nil), value: position)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Places")
        .accessibilityIdentifier("bottom-bar")
    }

    // MARK: Places

    private func row(size: CGFloat) -> some View {
        HStack(spacing: GlassChromeMetrics.groupSpacing) {
            places(size: size)
                .stripGroup(height: GlassChromeMetrics.bottomControl)
                .fixedSize()
            Spacer(minLength: 8)
            collectionsButton(size: size)
        }
    }

    private func places(size: CGFloat) -> some View {
        BottomBarPlaces(state: state, size: size, places: GoToView.visiblePlaces(hidden: hiddenSourcesRaw))
    }

    /// Collections opens Go to; when a collection is open it shows its name, as the current place.
    private func collectionsButton(size: CGFloat) -> some View {
        let current = state.sidebarSelection ?? .allFonts
        let inCollection = !GoToView.places.contains(current)
        return Button {
            state.showCollections.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(inCollection ? BandsTopStrip.title(for: current, model: model) : String(localized: "Collections"))
                    .lineLimit(1)
                IndexGlyph("chevron.up", size: 9)
                    .rotationEffect(.degrees(state.showCollections ? 180 : 0))
            }
            .frame(maxWidth: 220)
        }
        .buttonStyle(PlacePillStyle(isCurrent: inCollection, size: size))
        .fixedSize()
        .fwHelp("Libraries, folders, tags, smart filters and App Sets (⌘L)")
        .accessibilityLabel(inCollection ? "Collection: \(BandsTopStrip.title(for: current, model: model))" : "Collections")
        .accessibilityIdentifier("collections-pill")
    }

    private var searchButton: some View {
        let isOpen = state.isSearchOpen && supportsSearch
        return Button {
            state.isPlaying = false
            if !supportsSearch {
                NotificationCenter.default.post(name: .fontwellFocusSearch, object: nil)
            } else {
                state.isSearchOpen.toggle()
                if !state.isSearchOpen { state.searchText = "" }
            }
        } label: {
            // The circle stays; its symbol swaps with the system's replace effect (which
            // Reduce Motion tones down itself).
            IndexGlyph(isOpen ? "xmark" : "magnifyingglass", size: 18)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(Palette.ink)
                .frame(width: GlassChromeMetrics.bottomControl, height: GlassChromeMetrics.bottomControl)
                .contentShape(Circle())
                .chromeGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .fwHelp(isOpen ? "Close search (Esc)" : "Search fonts (⌘F)")
        .accessibilityLabel(isOpen ? "Close search" : "Search fonts")
        .accessibilityIdentifier("search-button")
    }

    // MARK: Position

    /// "0012 / 1,674" and a small play button, at the scrubber's end.
    private var positionAndPlay: some View {
        HStack(spacing: 10) {
            (Text(verbatim: counterText).foregroundStyle(position == nil ? Palette.ink2 : Palette.ink)
                + Text(verbatim: " / " + count.formatted()).foregroundStyle(Palette.ink2))
                .font(.fw(.body, .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(.numericText())
                .accessibilityLabel(position.map { "\($0 + 1) of \(count)" } ?? "\(count) fonts")
            Button { state.isPlaying.toggle() } label: {
                PlayShape(isPlaying: state.isPlaying)
                    .fill(Palette.ink)
                    .frame(width: 10, height: 12)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Palette.ink.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .fwHelp(state.isPlaying ? "Pause (Space)" : "Play through the fonts, one every 2 seconds (Space)")
            .accessibilityLabel(state.isPlaying ? "Pause" : "Play through the fonts")
            .accessibilityIdentifier("play-button")
        }
        .fixedSize()
    }

    private var counterText: String {
        guard let position else { return "–" }
        return (position + 1).formatted()
    }

    private func step(_ delta: Int) {
        guard let layout, count > 0 else { return }
        state.isPlaying = false
        let next = max(0, min(count - 1, (position ?? (delta > 0 ? -1 : count)) + delta))
        state.jump(to: layout.ordered[next])
    }

    private var scrubber: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fraction: CGFloat = count > 1 ? CGFloat(position ?? 0) / CGFloat(count - 1) : 0
            ZStack(alignment: .topLeading) {
                // Every other letter's stretch in a light block, so the letters' sizes read.
                ForEach(Array(letterStarts.enumerated()), id: \.offset) { index, entry in
                    if index % 2 == 0 {
                        let start = CGFloat(entry.index) / CGFloat(max(count, 1))
                        let end = CGFloat(index + 1 < letterStarts.count ? letterStarts[index + 1].index : count) / CGFloat(max(count, 1))
                        Rectangle().fill(Palette.ink.opacity(0.07))
                            .frame(width: max(1, (end - start) * width), height: 14)
                            .offset(x: start * width, y: 4)
                    }
                }
                Canvas { context, size in
                    var minor = Path()
                    var x: CGFloat = 0
                    while x <= size.width {
                        minor.addRect(CGRect(x: x, y: 4, width: 1, height: 14))
                        x += 9
                    }
                    context.fill(minor, with: .color(Palette.ink.opacity(0.28)))
                    var major = Path()
                    for entry in letterStarts {
                        let lx = CGFloat(entry.index) / CGFloat(max(count, 1)) * size.width
                        major.addRect(CGRect(x: lx, y: 1, width: 1, height: 19))
                    }
                    context.fill(major, with: .color(Palette.ink.opacity(0.6)))
                }
                .frame(height: 20)
                ForEach(Array(labelledLetters(width: width).enumerated()), id: \.offset) { _, entry in
                    Text(entry.letter)
                        .font(.fw(.caption, .semibold))
                        .foregroundStyle(currentLetter == entry.letter ? Palette.ink : Palette.ink2)
                        .fixedSize()
                        .offset(x: CGFloat(entry.index) / CGFloat(max(count, 1)) * width - 3, y: 21)
                }
                if position != nil {
                    Capsule().fill(Color.accentColor)
                        .frame(width: 3, height: 36)
                        .offset(x: fraction * width - 1)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard count > 0, width > 0 else { return }
                if !isScrubbing { isScrubbing = true }
                state.isPlaying = false
                let index = Int((max(0, min(1, value.location.x / width)) * CGFloat(count - 1)).rounded())
                if index != position { state.jump(to: layout!.ordered[index]) }
            }.onEnded { _ in isScrubbing = false })
        }
        .accessibilityElement()
        .accessibilityLabel("Scrubber")
        .accessibilityValue(position.map { "\($0 + 1) of \(count)" } ?? "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    /// Letters far enough apart to read (at least 14 pt); the others keep only their tick.
    private func labelledLetters(width: CGFloat) -> [(letter: String, index: Int)] {
        var result: [(letter: String, index: Int)] = []
        var lastX = -CGFloat.infinity
        for entry in letterStarts {
            let x = CGFloat(entry.index) / CGFloat(max(count, 1)) * width
            if x - lastX >= 14 {
                result.append(entry)
                lastX = x
            }
        }
        return result
    }

    private var letterStarts: [(letter: String, index: Int)] { layout?.letterStarts.map { ($0.letter, $0.index) } ?? [] }

    private var currentLetter: String? {
        guard let position else { return nil }
        return letterStarts.last(where: { $0.index <= position })?.letter
    }
}

/// The places in the bottom bar's capsule. Its own view so each of the bar's widths (the
/// `ViewThatFits` rows) has its own namespace for the current place's sliding selection.
private struct BottomBarPlaces: View {
    @Bindable var state: WorkspaceState
    var size: CGFloat
    var places: [SidebarItem]
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(places.enumerated()), id: \.element) { index, place in
                Button {
                    state.isPlaying = false
                    state.sidebarSelection = place
                } label: {
                    Text(place.defaultTitle)
                }
                .buttonStyle(PlacePillStyle(isCurrent: state.sidebarSelection == place, size: size))
                .fwHelp(index < 9 ? "\(place.defaultTitle) (⌘\(index + 1))" : place.defaultTitle)
                .accessibilityLabel(place.defaultTitle)
                .accessibilityAddTraits(state.sidebarSelection == place ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("place-\(GoToView.identifier(place))")
            }
        }
        .fixedSize()
        .slidingSelection(in: selection, value: state.sidebarSelection)
    }
}

/// A place in the bottom bar: a segment of the places capsule, the current one an accent
/// capsule; on its own (Collections) a 48 pt glass capsule.
struct PlacePillStyle: ButtonStyle {
    var isCurrent: Bool
    var size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        PlacePill(configuration: configuration, isCurrent: isCurrent, size: size)
    }
}

private struct PlacePill: View {
    var configuration: ButtonStyleConfiguration
    var isCurrent: Bool
    var size: CGFloat
    @Environment(\.isInStripGroup) private var inGroup
    @Environment(\.selectionNamespace) private var selectionNamespace
    @Namespace private var ownSelection
    @State private var isHovered = false

    var body: some View {
        let label = configuration.label
            .font(.fw(size: size, .semibold))
            .lineLimit(1)
            .padding(.horizontal, size >= 15 ? 16 : 12)
            .foregroundStyle(isCurrent ? Color.white : (inGroup && !isHovered ? Palette.ink2 : Palette.ink))
        if inGroup {
            label
                .frame(height: GlassChromeMetrics.bottomControl - 2 * GlassChromeMetrics.segmentInset)
                .background {
                    if isCurrent {
                        Capsule().fill(Color.accentColor)
                            .selectionGeometry(selectionNamespace, fallback: ownSelection)
                    } else {
                        Capsule().fill(Palette.ink.opacity(configuration.isPressed ? 0.14 : (isHovered ? 0.07 : 0)))
                    }
                }
                .contentShape(Capsule())
                .onHover { isHovered = $0 }
                // Hover fades; press shows at once on mouse-down.
                .animation(configuration.isPressed ? nil : Motion.hover, value: isHovered)
        } else {
            label
                .frame(height: GlassChromeMetrics.bottomControl)
                .contentShape(Capsule())
                .chromeGlass(in: Capsule(), tint: isCurrent ? .accentColor : nil)
        }
    }
}

/// The play triangle, or two pause bars.
struct PlayShape: Shape {
    var isPlaying: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if isPlaying {
            let bar = rect.width * 0.3
            path.addRect(CGRect(x: rect.minX + rect.width * 0.05, y: rect.minY, width: bar, height: rect.height))
            path.addRect(CGRect(x: rect.maxX - rect.width * 0.05 - bar, y: rect.minY, width: bar, height: rect.height))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

/// Two triangles and a bar: skip forward or back.
struct SkipShape: Shape {
    var forward: Bool

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        let bar = w * 0.06
        let tri = (w - bar) / 2
        // Drawn facing forward, then mirrored for back.
        path.move(to: CGPoint(x: 0, y: 0)); path.addLine(to: CGPoint(x: tri, y: h / 2)); path.addLine(to: CGPoint(x: 0, y: h)); path.closeSubpath()
        path.move(to: CGPoint(x: tri, y: 0)); path.addLine(to: CGPoint(x: tri * 2, y: h / 2)); path.addLine(to: CGPoint(x: tri, y: h)); path.closeSubpath()
        path.addRect(CGRect(x: w - bar, y: 0, width: bar, height: h))
        if !forward {
            path = path.applying(CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0))
        }
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

// MARK: - Search band

/// ⌘F: the top band becomes the search field, set very large. Matches are marked in the bands
/// below; Esc closes it and clears the search.
struct SearchBand: View {
    @Bindable var state: WorkspaceState
    @FocusState private var focused: Bool
    @State private var width: CGFloat = 1200

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 20) {
                Circle()
                    .stroke(Palette.ink, lineWidth: 5)
                    .frame(width: 34, height: 34)
                    .overlay(alignment: .bottomTrailing) {
                        Capsule().fill(Palette.ink).frame(width: 5, height: 20).rotationEffect(.degrees(-45)).offset(x: 9, y: 9)
                    }
                    .padding(.trailing, 8)
                    .accessibilityHidden(true)
                TextField("Search fonts", text: $state.searchText, prompt: Text("Search").foregroundStyle(Palette.ink.opacity(0.3)))
                    .textFieldStyle(.plain)
                    .font(.fw(size: 104, .semibold))
                    .kerning(-5)
                    .focused($focused)
                    .onSubmit { state.selectFirstResult() }
                    .accessibilityIdentifier("search-field")
            }
            .padding(.leading, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxHeight: .infinity)
            Rectangle().fill(Palette.ink.opacity(0.14)).frame(width: 1).padding(.vertical, 12)
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.matches).font(.fw(.small, .semibold))
                Text(summary.fields).font(.fw(.small)).foregroundStyle(Palette.ink2)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    if state.sidebarSelection != .allFonts, summary.searchesLibrary {
                        Button(state.searchAllSources ? "All Fonts" : "This Place") { state.searchAllSources.toggle() }
                            .buttonStyle(StripPillStyle(isOn: true))
                            .fwHelp("Search only here, or across all your fonts")
                    }
                    Button("Save as Smart Filter") {
                        state.editingSmartFilter = SmartFilter(name: state.searchText, root: FilterGroup(match: .all, children: [.rule(FilterRule(field: .family, value: state.searchText))]))
                    }
                    .buttonStyle(StripPillStyle())
                    .disabled(state.searchText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.leading, BandColumns.factsInset)
            .padding(.vertical, 14)
            // The same column as the bands' facts, so the dividers and text line up.
            .frame(width: BandColumns.factsWidth(showsGlyph: BandColumns.showsGlyph(width)), alignment: .leading)
        }
        .frame(height: 164)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .foregroundStyle(Palette.ink)
        // On glass (owner, 21 Nov 2026), shaped like a band, below the strip.
        .glassEffect(.regular, in: GlassChromeMetrics.bandShape)
        .padding(.top, BandsChromeMetrics.stripHeight)
        .defaultFocus($focused, true)
        .task { await focusField() }
        .onReceive(NotificationCenter.default.publisher(for: .fontwellFocusSearch)) { _ in
            Task { await focusField() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search")
    }

    /// Focuses the field once it is in the window. Setting focus in `onAppear` is too early on
    /// macOS (the field isn't in the window yet), so try again briefly until it takes.
    private func focusField() async {
        for delay in [0, 50, 150, 400] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            focused = true
            if focused { try? await Task.sleep(for: .milliseconds(30)) }
            if focused { return }
        }
    }

    private var summary: SearchSummary { SearchSummary(state: state) }
}

/// What the search band says about the page it is on: how many matches the page lists, and what
/// the search looks at.
@MainActor
struct SearchSummary {
    var matches: String
    var fields: String
    /// False on pages with a list of their own, where "This Place" would do nothing.
    var searchesLibrary: Bool

    init(state: WorkspaceState) {
        let count: Int?
        let isIcons = state.sidebarSelection == .icons
        switch state.sidebarSelection {
        case .google:
            (count, fields, searchesLibrary) = (state.googleMatchCount, String(localized: "Names, designers and scripts"), false)
        case .icons:
            (count, fields, searchesLibrary) = (state.iconMatchCount, String(localized: "Icon names in this collection"), false)
        default:
            (count, fields, searchesLibrary) = (state.result.families.count, String(localized: "Names, designers and tags"), true)
        }
        if state.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            matches = String(localized: "Type to search")
        } else if let count {
            matches = switch (isIcons, count == 1) {
            case (false, true): String(localized: "1 family matches")
            case (false, false): String(localized: "\(count.formatted()) families match")
            case (true, true): String(localized: "1 icon matches")
            case (true, false): String(localized: "\(count.formatted()) icons match")
            }
        } else {
            matches = String(localized: "Loading…")
        }
    }
}

// MARK: - Go to

/// ⌘L or the title: every place as a band (the current one in ink), with the collections
/// (libraries, folders, tags, smart filters, App Sets) beside them.
struct GoToView: View {
    @Bindable var state: WorkspaceState
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.hiddenBuiltInSources) private var hiddenSourcesRaw = ""

    static let places: [SidebarItem] = [.overview, .allFonts, .active, .starred, .recents, .systemFonts, .google, .adobe, .icons]

    private var visiblePlaces: [SidebarItem] { Self.visiblePlaces(hidden: hiddenSourcesRaw) }

    /// The places, without the built-in sources hidden in Settings › Go To.
    static func visiblePlaces(hidden hiddenRaw: String) -> [SidebarItem] {
        let hidden = Set(hiddenRaw.split(separator: ",").map(String.init))
        return places.filter { item in
            guard let source = BuiltInSource.allCases.first(where: { $0.item == item }) else { return true }
            return !hidden.contains(source.rawValue)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(visiblePlaces.enumerated()), id: \.element) { index, place in
                        placeBand(place, index: index)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Collections").font(.fw(.title, .semibold)).kerning(-0.6)
                    Spacer()
                    AddMenu(state: state, inStrip: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                Text("Drag bands onto a collection to add them.")
                    .font(.fw(.small))
                    .foregroundStyle(Palette.ink2)
                    .padding(.horizontal, 20)
                SidebarView(state: state, collectionsOnly: true)
            }
            .frame(width: 340)
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .leading) { Rectangle().fill(Palette.ink.opacity(0.12)).frame(width: 1) }
        }
        // Go to floats on glass over the bands (owner, 21 Nov 2026).
        .glassEffect(.regular, in: GlassChromeMetrics.bandShape)
        .padding(.bottom, GlassChromeMetrics.bandGap)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Go to")
        .accessibilityIdentifier("sidebar")
    }

    private func placeBand(_ place: SidebarItem, index: Int) -> some View {
        let isCurrent = state.sidebarSelection == place
        return Button {
            state.sidebarSelection = place
            state.showCollections = false
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(place.defaultTitle)
                    .font(.fw(size: isCurrent ? 64 : 46, .bold))
                    .kerning(isCurrent ? -3 : -2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if isCurrent, state.result.families.count > 0, place != .overview, place != .google, place != .icons {
                    Text.tight(state.result.families.count.formatted(), kerning: -0.8).font(.fw(size: 26))
                }
                Spacer(minLength: 12)
                Text(isCurrent ? String(localized: "You are here") : description(place))
                    .font(.fw(.small, .semibold))
                    .foregroundStyle(isCurrent ? Color.white.opacity(0.85) : Palette.ink2)
                    .lineLimit(1)
                    .frame(width: 240, alignment: .leading)
                Text(verbatim: index < 9 ? "⌘\(index + 1)" : "")
                    .font(.fw(.small, .semibold))
                    .foregroundStyle(isCurrent ? Color.white.opacity(0.85) : Palette.ink2)
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(.horizontal, 24)
            .frame(height: isCurrent ? 100 : 68)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(isCurrent ? Color.white : Palette.ink)
            .background { if isCurrent { GlassChromeMetrics.bandShape.fill(Color.accentColor).padding(4) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(place.defaultTitle)
        .accessibilityAddTraits(isCurrent ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("sidebar-\(Self.identifier(place))")
        .dropDestination(for: FaceDragPayload.self) { items, _ in
            // Drop fonts on Starred to star them.
            guard place == .starred else { return false }
            let faces = model.catalog.faces(withIDs: items.flatMap(\.faceIDs))
            model.organization.setFavorite(faces.map(\.metadataKey), true)
            return !faces.isEmpty
        }
    }

    private func description(_ place: SidebarItem) -> String {
        switch place {
        case .overview: String(localized: "Your library at a glance")
        case .allFonts: String(localized: "Every font Fontwell knows")
        case .active: String(localized: "On now, including until-quit")
        case .starred: String(localized: "Drop a band here to star it")
        case .recents: String(localized: "Added or used lately")
        case .systemFonts: String(localized: "Fonts that come with macOS")
        case .google: String(localized: "Browse and download")
        case .adobe: String(localized: "Fonts synced by Creative Cloud")
        case .icons: String(localized: "Symbols and pictograms")
        default: ""
        }
    }

    static func identifier(_ item: SidebarItem) -> String {
        switch item {
        case .overview: "overview"
        case .allFonts: "allFonts"
        case .systemFonts: "systemFonts"
        case .active: "active"
        case .starred: "starred"
        case .recents: "recents"
        case .google: "google"
        case .adobe: "adobe"
        case .icons: "icons"
        default: "other"
        }
    }
}

// MARK: - Google Fonts in the strip

/// Google's categories in the strip's first glass group, like the font pages' category chips:
/// each name set in an example of its category, one at a time.
struct GoogleStripChips: View {
    var state: WorkspaceState
    @Namespace private var selection
    static let entries: [(name: String, category: FontCategory, short: String)] = [
        ("Sans Serif", .sansSerif, String(localized: "Sans")), ("Serif", .serif, String(localized: "Serif")),
        ("Display", .display, String(localized: "Display")), ("Handwriting", .script, String(localized: "Script")),
        ("Monospace", .monospace, String(localized: "Mono"))]

    var body: some View {
        let selected = state.googleCategory
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                Button("All") { state.googleCategory = "All" }
                    .buttonStyle(StripPillStyle(isOn: selected == "All"))
                    .accessibilityAddTraits(selected == "All" ? .isSelected : [])
                ForEach(Self.entries, id: \.name) { entry in
                    Button { state.googleCategory = selected == entry.name ? "All" : entry.name } label: {
                        Text(entry.short).font(.category(entry.category, size: 13))
                    }
                    .buttonStyle(StripPillStyle(isOn: selected == entry.name))
                    .accessibilityLabel(entry.name)
                    .accessibilityAddTraits(selected == entry.name ? .isSelected : [])
                    .fwHelp("Show only \(entry.name) families")
                }
            }
            .slidingSelection(in: selection, value: selected)
            .stripGroup()
            .fixedSize()
            // Too narrow for the chips: one pill with a menu.
            FWMenu {
                FWMenuItem(String(localized: "All"), checked: selected == "All") { state.googleCategory = "All" }
                FWMenuDivider()
                for entry in Self.entries {
                    FWMenuItem(entry.name, checked: selected == entry.name) { state.googleCategory = entry.name }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(selected == "All" ? String(localized: "All") : selected)
                    IndexGlyph("chevron.down", size: 8)
                }
            }
            .buttonStyle(StripPillStyle(isOn: selected != "All"))
            .fixedSize()
            .accessibilityLabel("Categories")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Categories")
    }
}

/// Google Fonts' sort, Downloaded and Sync, in the strip's control group after the sample and size.
struct GoogleStripControls: View {
    var state: WorkspaceState
    @Environment(AppModel.self) private var model

    var body: some View {
        FWMenu(minWidth: 180) {
            for order in GoogleFontsBrowser.SortOrder.allCases {
                FWMenuItem(order.title, checked: order == state.googleSort) { state.googleSort = order }
            }
        } label: {
            HStack(spacing: 5) { Text(state.googleSort.title); IndexGlyph("chevron.down", size: 8) }
        }
        .buttonStyle(StripPillStyle())
        .fixedSize()
        .accessibilityLabel("Sort By")
        .accessibilityValue(state.googleSort.title)
        Button("Downloaded") { state.googleDownloadedOnly.toggle() }
            .buttonStyle(StripPillStyle(isOn: state.googleDownloadedOnly))
            .fwHelp("Show only families you downloaded")
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(state.googleDownloadedOnly ? Text("On") : Text("Off"))
        if model.google.isRefreshing {
            Button("Cancel") { model.google.cancelRefresh() }
                .buttonStyle(StripPillStyle())
                .fwHelp("Stop syncing the Google Fonts catalog")
        } else {
            Button("Sync") { model.google.refresh() }
                .buttonStyle(StripPillStyle())
                .fwHelp(syncHelp)
        }
    }

    private var syncHelp: String {
        guard let fetched = model.google.fetchedAt else { return String(localized: "Download the latest Google Fonts catalog") }
        return String(localized: "Download the latest Google Fonts catalog (synced \(fetched.formatted(.relative(presentation: .named))))")
    }
}

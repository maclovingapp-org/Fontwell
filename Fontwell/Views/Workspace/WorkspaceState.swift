import AppKit
import SwiftUI

/// Identifies an item in the browser: a family (collapsed) or an individual face.
enum BrowserItemID: Hashable, Codable, Sendable {
    case family(String)
    case face(UUID)
}

enum BrowserViewMode: String, CaseIterable, Identifiable {
    /// Full-width bands, each family in its own colour (the default since 12 Nov 2026).
    case bands
    /// Pastel cards in a grid.
    case grid
    /// The old table; no longer offered, a saved value shows Bands.
    case list
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bands: String(localized: "Bands")
        case .grid: String(localized: "Cards")
        case .list: String(localized: "List")
        }
    }
    var symbolName: String {
        switch self {
        case .bands: "line.3.horizontal"
        case .grid: "square.grid.2x2"
        case .list: "list.bullet"
        }
    }

    /// The modes the View menu offers.
    static let offered: [BrowserViewMode] = [.bands, .grid]

    /// A saved value read back: the old list shows as Bands.
    init(saved raw: String) {
        let mode = BrowserViewMode(rawValue: raw) ?? .bands
        self = mode == .list ? .bands : mode
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case styles, preview, sizes, glyphs, features, info
    var id: String { rawValue }
    var title: String {
        switch self {
        case .styles: String(localized: "Styles")
        case .preview: String(localized: "Specimen")
        case .sizes: String(localized: "Sizes")
        case .glyphs: String(localized: "Glyphs")
        case .features: String(localized: "Features")
        case .info: String(localized: "Info")
        }
    }
}

/// A pending destructive action that needs explicit confirmation.
struct RemovalRequest: Identifiable {
    enum Kind {
        case fromSet(UUID)
        case fromTag(UUID)
        case fromAppSet(UUID)
        case fromLibrary(UUID)
        case referencedFolderFonts
        case notRemovable(String)
    }
    var id = UUID()
    var kind: Kind
    var faces: [FontFace]
}

/// Per-window state: navigation, selection, search, filters, query results and sheets.
@MainActor
@Observable
final class WorkspaceState {
    var sidebarSelection: SidebarItem? = .overview {
        didSet {
            if oldValue != sidebarSelection { selection = []; anchor = nil }
        }
    }
    var selection: Set<BrowserItemID> = []
    var anchor: BrowserItemID?
    var focusedFaceID: UUID?
    var searchText = ""
    var searchAllSources = false
    var filters = QuickFilters()
    var showFilterPanel = false
    var showActivity = false
    /// Google Fonts: the category, sort and Downloaded filter, shown in the window's strip.
    var googleCategory = "All"
    var googleSort = GoogleFontsBrowser.SortOrder.popularity
    var googleDownloadedOnly = false
    /// What Google Fonts and Icon Fonts list for the current search. They filter their own lists,
    /// so `result` (your library) says nothing about them. Nil while a list is still loading.
    var googleMatchCount: Int?
    var iconMatchCount: Int?
    /// Go to is open: the places and collections as bands (⌘L or the title in the strip).
    var showCollections = false
    /// The search band is open at the top of the library (⌘F or the black circle).
    var isSearchOpen = false
    /// Play: the next band opens every two seconds, like a slideshow (Space or the play button).
    var isPlaying = false
    /// The order, positions and tones of the bands, rebuilt only when the result changes.
    @ObservationIgnored private var bandCache = BandLayoutCache()
    private(set) var result: QueryResult = .empty {
        didSet {
            familyIndex = Dictionary(result.families.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            resultRevision &+= 1
        }
    }
    /// Bumps whenever `result` changes, so views can cache work derived from it.
    private(set) var resultRevision = 0
    /// Family id → position in `result.families`, for O(1) lookups while drawing the grid.
    @ObservationIgnored private var familyIndex: [String: Int] = [:]
    private(set) var isQuerying = false
    private(set) var lastQueryKey: Int?

    // Sheets & transient UI
    var editingSmartFilter: SmartFilter?
    var editingAppSet: AppSet?
    var removal: RemovalRequest?
    var renaming: SidebarItem?
    var newLibraryPrompt = false
    var newSetParent: (library: UUID, parent: UUID?)?
    var newTagParent: UUID?? = nil
    var presentingPresetEditor = false
    var presentingConflicts: UUID?
    var presentingTrash: UUID?
    var scrollToFamily: String?
    /// The item keyboard selection moved to, so the grid can bring its row into view.
    var scrollToItem: BrowserItemID?
    /// Incremented to move keyboard focus from the search field to the browser.
    var focusBrowserRequest = 0

    /// Items in visual order (families, or faces when families are expanded).
    func orderedItems(expandFamilies: Bool, catalog: CatalogStore) -> [BrowserItemID] {
        if expandFamilies {
            return result.families.flatMap { $0.faceIDs.map(BrowserItemID.face) }
        }
        return result.families.map { .family($0.id) }
    }

    /// The bands for the current result (cached; shared by the band list and the bottom bar).
    func bandLayout(catalog: CatalogStore, expandFamilies: Bool) -> BandLayout {
        bandCache.layout(revision: resultRevision &+ (expandFamilies ? catalog.snapshot.version &* 31 : 0), expand: expandFamilies) {
            BandLayout.build(state: self, catalog: catalog, expand: expandFamilies)
        }
    }

    /// The open band: the last one clicked or moved to, or the only selected one.
    var openItem: BrowserItemID? {
        anchor.flatMap { selection.contains($0) ? $0 : nil } ?? (selection.count == 1 ? selection.first : nil)
    }

    /// Selects one item as if it were clicked, and brings it into view (the scrubber, play,
    /// previous and next).
    func jump(to item: BrowserItemID) {
        selection = [item]
        anchor = item
        switch item {
        case .face(let id): focusedFaceID = id
        case .family(let id): focusedFaceID = family(id)?.representativeID
        }
        scrollToItem = item
    }

    // MARK: Query

    func query(sort: SortDescriptor) -> BrowserQuery {
        BrowserQuery(scope: sidebarSelection ?? .allFonts, search: SearchQuery(searchText), searchAllSources: searchAllSources, filters: filters, sort: sort)
    }

    func runQuery(_ query: BrowserQuery, context: QueryContext, key: Int) async {
        isQuerying = true
        let signpost = Log.signposter.beginInterval("query")
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try QueryEngine.run(query, in: context)
            }.value
            try Task.checkCancellation()
            // Replacing an identical result would still redraw every card.
            if result != self.result { self.result = result }
            self.lastQueryKey = key
            pruneSelection()
        } catch {
            // Cancelled by newer input.
        }
        Log.signposter.endInterval("query", signpost)
        isQuerying = false
    }

    private func pruneSelection() {
        guard !selection.isEmpty else { return }
        let families = Set(result.families.map(\.id))
        let faces = Set(result.families.flatMap(\.faceIDs))
        selection = selection.filter { item in
            switch item {
            case .family(let id): families.contains(id)
            case .face(let id): faces.contains(id)
            }
        }
    }

    // MARK: Selection

    func family(_ id: String) -> FontFamily? {
        guard let index = familyIndex[id], index < result.families.count else { return nil }
        return result.families[index]
    }

    /// All faces covered by the selection (a selected family contributes all its faces in view).
    func selectedFaces(in catalog: CatalogStore) -> [FontFace] {
        var ids: [UUID] = []
        var seen = Set<UUID>()
        for family in result.families {
            if selection.contains(.family(family.id)) {
                for id in family.faceIDs where seen.insert(id).inserted { ids.append(id) }
            } else {
                for id in family.faceIDs where selection.contains(.face(id)) && seen.insert(id).inserted { ids.append(id) }
            }
        }
        return catalog.faces(withIDs: ids)
    }

    /// The face the inspector shows: the focused face, else the first selected item.
    func inspectedFace(in catalog: CatalogStore) -> FontFace? {
        if let focusedFaceID, let face = catalog.face(focusedFaceID) {
            if selection.contains(.face(focusedFaceID)) || selection.contains(.family(face.familyKey)) { return face }
        }
        for family in result.families {
            if selection.contains(.family(family.id)) { return catalog.face(family.representativeID) }
            if let id = family.faceIDs.first(where: { selection.contains(.face($0)) }) { return catalog.face(id) }
        }
        return nil
    }

    func select(_ item: BrowserItemID, ordered: [BrowserItemID], modifiers: NSEvent.ModifierFlags, representative: UUID?) {
        if modifiers.contains(.command) {
            if selection.contains(item) { selection.remove(item) } else { selection.insert(item) }
            anchor = item
        } else if modifiers.contains(.shift), let anchor, let from = ordered.firstIndex(of: anchor), let to = ordered.firstIndex(of: item) {
            let range = min(from, to)...max(from, to)
            selection = Set(ordered[range])
        } else {
            selection = [item]
            anchor = item
        }
        if case .face(let id) = item { focusedFaceID = id } else { focusedFaceID = representative }
    }

    /// Return in the search field: select the first result and move focus to the browser, so
    /// arrow keys, Space and ⌘R work immediately.
    func selectFirstResult() {
        guard let family = result.families.first else { return }
        selection = [.family(family.id)]
        anchor = .family(family.id)
        focusedFaceID = family.representativeID
        focusBrowserRequest += 1
    }

    func selectAll(_ ordered: [BrowserItemID]) {
        selection = Set(ordered)
    }

    /// Keyboard navigation in the grid/list.
    func moveSelection(_ direction: MoveCommandDirection, ordered: [BrowserItemID], columns: Int, extend: Bool, representative: (BrowserItemID) -> UUID?) {
        guard !ordered.isEmpty else { return }
        let current = anchor.flatMap { ordered.firstIndex(of: $0) } ?? -1
        var next = current
        switch direction {
        case .left: next = current - 1
        case .right: next = current + 1
        case .up: next = current - max(columns, 1)
        case .down: next = current < 0 ? 0 : current + max(columns, 1)
        @unknown default: break
        }
        next = max(0, min(ordered.count - 1, next))
        let item = ordered[next]
        if extend {
            selection.insert(item)
        } else {
            selection = [item]
        }
        anchor = item
        focusedFaceID = representative(item)
        scrollToItem = item
    }

    // MARK: Filters

    func resetFilters() {
        filters = QuickFilters()
    }

    /// Escape clears search text first, then closes the filter panel.
    func handleEscape() -> Bool {
        if renaming != nil {
            renaming = nil
            return true
        }
        if isPlaying {
            isPlaying = false
            return true
        }
        if isSearchOpen {
            isSearchOpen = false
            searchText = ""
            return true
        }
        if !searchText.isEmpty {
            searchText = ""
            return true
        }
        if showFilterPanel || showActivity || showCollections {
            showFilterPanel = false
            showActivity = false
            showCollections = false
            return true
        }
        if !selection.isEmpty {
            selection = []
            return true
        }
        return false
    }

    // MARK: Removal

    /// Builds a context-aware removal request for the current sidebar location.
    func removalRequest(for faces: [FontFace]) -> RemovalRequest? {
        guard !faces.isEmpty else { return nil }
        switch sidebarSelection {
        case .set(let id): return RemovalRequest(kind: .fromSet(id), faces: faces)
        case .tag(let id): return RemovalRequest(kind: .fromTag(id), faces: faces)
        case .appSet(let id): return RemovalRequest(kind: .fromAppSet(id), faces: faces)
        case .library(let id): return RemovalRequest(kind: .fromLibrary(id), faces: faces.filter { $0.location == .library(id) })
        default:
            let libraries = Set(faces.compactMap { face -> UUID? in if case .library(let id) = face.location { id } else { nil } })
            if libraries.count == 1, let id = libraries.first, faces.allSatisfy({ $0.location == .library(id) }) {
                return RemovalRequest(kind: .fromLibrary(id), faces: faces)
            }
            if faces.allSatisfy({ if case .folder = $0.location { true } else { false } }) {
                return RemovalRequest(kind: .referencedFolderFonts, faces: faces)
            }
            return RemovalRequest(kind: .notRemovable(String(localized: "These fonts aren't in a library, set or tag here. System and installed fonts are never deleted by Fontwell.")), faces: faces)
        }
    }
}

// MARK: - Focused values for menu commands

extension FocusedValues {
    @Entry var workspace: WorkspaceState?
}

import Foundation
import Observation

/// User organization: tags, favorites, usage, category corrections, smart filters, App Sets and
/// remembered missing-font mappings. Tags and favorites are keyed by `FaceKey` so they survive
/// re-indexing and follow byte-identical copies of a font.
@MainActor
@Observable
final class OrganizationStore {
    private(set) var tags: [Tag] = [] { didSet { revision &+= 1 } }
    private(set) var tagAssignments: [FaceKey: Set<UUID>] = [:] { didSet { revision &+= 1 } }
    private(set) var favorites: [FaceKey: Date] = [:] { didSet { revision &+= 1 } }
    private(set) var usage: [FaceKey: CatalogDatabase.Usage] = [:] { didSet { revision &+= 1 } }
    private(set) var categoryOverrides: [FaceKey: FontCategory] = [:] { didSet { revision &+= 1 } }
    private(set) var smartFilters: [SmartFilter] = [] { didSet { revision &+= 1 } }
    private(set) var appSets: [AppSet] = [] { didSet { revision &+= 1 } }
    private(set) var rememberedMappings: [RememberedMapping] = []
    /// Increments on every change that can affect query results.
    private(set) var revision = 0

    @ObservationIgnored let database: CatalogDatabase
    /// Called when tags change for faces that live in a portable library, so the library's
    /// records can be updated for other Macs.
    @ObservationIgnored var onLibraryTagChange: (@MainActor (FaceKey, [String]) -> Void)?
    @ObservationIgnored let undoManager = UndoManager()

    init(database: CatalogDatabase) {
        self.database = database
    }

    func load() async {
        tags = (try? await database.loadTags()) ?? []
        tagAssignments = (try? await database.loadTagAssignments()) ?? [:]
        favorites = (try? await database.loadFavorites()) ?? [:]
        usage = (try? await database.loadUsage()) ?? [:]
        categoryOverrides = (try? await database.loadCategoryOverrides()) ?? [:]
        smartFilters = (await database.value([SmartFilter].self, forKey: "smartFilters") ?? []).sorted { $0.sortIndex < $1.sortIndex }
        appSets = (await database.value([AppSet].self, forKey: "appSets") ?? []).sorted { $0.sortIndex < $1.sortIndex }
        rememberedMappings = await database.value([RememberedMapping].self, forKey: "rememberedMappings") ?? []
        if smartFilters.isEmpty, await database.value(Bool.self, forKey: "seededSmartFilters") != true {
            seedStarterSmartFilters()
        }
    }

    /// A couple of genuinely useful starting filters built from real rules (editable/deletable).
    private func seedStarterSmartFilters() {
        let variable = SmartFilter(name: String(localized: "Variable Fonts"), root: FilterGroup(match: .all, children: [.rule(FilterRule(field: .variable, op: .isTrue))]), sortIndex: 0, symbolName: "slider.horizontal.3")
        let recent = SmartFilter(name: String(localized: "Added This Month"), root: FilterGroup(match: .all, children: [.rule(FilterRule(field: .dateAdded, op: .inLastDays, value: "30")), .rule(FilterRule(field: .source, op: .isNot, value: SourceKind.system.rawValue))]), sortIndex: 1, symbolName: "calendar")
        smartFilters = [variable, recent]
        Task {
            try? await database.setValue(smartFilters, forKey: "smartFilters")
            try? await database.setValue(true, forKey: "seededSmartFilters")
        }
    }

    func snapshot(sets: [UUID: FontSet], libraryNames: [UUID: String], folders: [ReferencedFolder], googlePopularity: [String: Int]) -> OrganizationSnapshot {
        OrganizationSnapshot(
            tags: Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) }),
            tagAssignments: tagAssignments,
            favorites: favorites,
            usage: usage,
            categoryOverrides: categoryOverrides,
            sets: sets,
            libraryNames: libraryNames,
            smartFilters: Dictionary(uniqueKeysWithValues: smartFilters.map { ($0.id, $0) }),
            appSets: Dictionary(uniqueKeysWithValues: appSets.map { ($0.id, $0) }),
            folders: Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) }),
            googlePopularity: googlePopularity
        )
    }

    // MARK: Tags

    func tag(_ id: UUID) -> Tag? { tags.first { $0.id == id } }

    func children(ofTag id: UUID?) -> [Tag] {
        tags.filter { $0.parentID == id }.sorted { ($0.sortIndex, $0.name) < ($1.sortIndex, $1.name) }
    }

    func tagPath(_ id: UUID) -> String {
        var names: [String] = []
        var cursor: UUID? = id
        var depth = 0
        while let current = cursor, let tag = tag(current), depth < 32 {
            names.insert(tag.name, at: 0)
            cursor = tag.parentID
            depth += 1
        }
        return names.joined(separator: "/")
    }

    /// Finds or creates a tag from a path like `Brand/Primary`.
    @discardableResult
    func ensureTag(path: String) -> Tag? {
        var parent: UUID?
        var result: Tag?
        for component in path.split(separator: "/").map({ $0.trimmingCharacters(in: .whitespaces) }) where !component.isEmpty {
            if let existing = tags.first(where: { $0.parentID == parent && $0.name.caseInsensitiveCompare(component) == .orderedSame }) {
                result = existing
            } else {
                let tag = Tag(name: component, parentID: parent, sortIndex: children(ofTag: parent).count)
                tags.append(tag)
                Task { try? await database.saveTag(tag) }
                result = tag
            }
            parent = result?.id
        }
        return result
    }

    @discardableResult
    func createTag(name: String, parent: UUID? = nil) -> Tag {
        let tag = Tag(name: name, parentID: parent, sortIndex: children(ofTag: parent).count)
        tags.append(tag)
        Task { try? await database.saveTag(tag) }
        return tag
    }

    func renameTag(_ id: UUID, to name: String) {
        guard let index = tags.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let affected = keys(taggedWith: id)
        tags[index].name = name
        let tag = tags[index]
        Task { try? await database.saveTag(tag) }
        affected.forEach(syncLibraryTags)
    }

    func moveTag(_ id: UUID, toParent parent: UUID?) {
        guard let index = tags.firstIndex(where: { $0.id == id }), id != parent, !isDescendant(parent, of: id) else { return }
        tags[index].parentID = parent
        tags[index].sortIndex = children(ofTag: parent).count
        let tag = tags[index]
        Task { try? await database.saveTag(tag) }
        keys(taggedWith: id).forEach(syncLibraryTags)
    }

    func reorderTags(_ ids: [UUID]) {
        for (order, id) in ids.enumerated() {
            guard let index = tags.firstIndex(where: { $0.id == id }) else { continue }
            tags[index].sortIndex = order
            let tag = tags[index]
            Task { try? await database.saveTag(tag) }
        }
    }

    private func isDescendant(_ candidate: UUID?, of ancestor: UUID) -> Bool {
        var cursor = candidate
        var depth = 0
        while let current = cursor, depth < 64 {
            if current == ancestor { return true }
            cursor = tag(current)?.parentID
            depth += 1
        }
        return false
    }

    /// Deletes a tag and its nested tags. Fonts are never affected beyond losing the tag.
    func deleteTag(_ id: UUID) {
        var toDelete: Set<UUID> = [id]
        var frontier = [id]
        while let next = frontier.popLast() {
            for child in tags where child.parentID == next && toDelete.insert(child.id).inserted { frontier.append(child.id) }
        }
        var affected = Set<FaceKey>()
        for (key, assigned) in tagAssignments where !assigned.isDisjoint(with: toDelete) {
            tagAssignments[key] = assigned.subtracting(toDelete)
            affected.insert(key)
        }
        tags.removeAll { toDelete.contains($0.id) }
        Task { for tag in toDelete { try? await database.deleteTag(tag) } }
        affected.forEach(syncLibraryTags)
    }

    func keys(taggedWith id: UUID) -> [FaceKey] {
        tagAssignments.filter { $0.value.contains(id) }.map(\.key)
    }

    func tags(for key: FaceKey) -> [Tag] {
        (tagAssignments[key] ?? []).compactMap(tag).sorted { tagPath($0.id) < tagPath($1.id) }
    }

    func setTag(_ tagID: UUID, on keys: [FaceKey], assigned: Bool) {
        let previous = keys.map { ($0, tagAssignments[$0] ?? []) }
        for key in keys {
            var set = tagAssignments[key] ?? []
            if assigned { set.insert(tagID) } else { set.remove(tagID) }
            tagAssignments[key] = set
            let snapshot = set
            Task { try? await database.setTagAssignments(snapshot, for: key) }
            syncLibraryTags(key)
        }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                for (key, set) in previous {
                    store.tagAssignments[key] = set
                    Task { try? await store.database.setTagAssignments(set, for: key) }
                    store.syncLibraryTags(key)
                }
            }
        }
    }

    /// Replaces tags for a face from a library record (library is authoritative for its fonts).
    /// A read-only library can't store the user's own tags, so those are kept next to its tags.
    func applyLibraryTags(_ paths: [String], to key: FaceKey, keepingLocal: Bool = false) {
        var ids = Set(paths.compactMap { ensureTag(path: $0)?.id })
        if keepingLocal { ids.formUnion(tagAssignments[key] ?? []) }
        guard tagAssignments[key] ?? [] != ids else { return }
        tagAssignments[key] = ids
        Task { try? await database.setTagAssignments(ids, for: key) }
    }

    func tagPaths(for key: FaceKey) -> [String] {
        (tagAssignments[key] ?? []).map(tagPath).sorted()
    }

    private func syncLibraryTags(_ key: FaceKey) {
        onLibraryTagChange?(key, tagPaths(for: key))
    }

    // MARK: Favorites

    func isFavorite(_ key: FaceKey) -> Bool { favorites[key] != nil }

    func setFavorite(_ keys: [FaceKey], _ value: Bool) {
        for key in keys {
            if value { favorites[key] = Date() } else { favorites[key] = nil }
            Task { try? await database.setFavorite(key, value) }
        }
    }

    func toggleFavorite(_ keys: [FaceKey]) {
        let makeFavorite = !keys.allSatisfy(isFavorite)
        setFavorite(keys, makeFavorite)
    }

    // MARK: Usage

    func recordUse(_ keys: [FaceKey]) {
        let now = Date()
        for key in keys {
            var entry = usage[key] ?? CatalogDatabase.Usage(count: 0, lastUsed: now)
            entry.count += 1
            entry.lastUsed = now
            usage[key] = entry
        }
        Task { try? await database.recordUse(keys, at: now) }
    }

    // MARK: Categories

    func setCategory(_ category: FontCategory?, for keys: [FaceKey]) {
        for key in keys {
            categoryOverrides[key] = category
            Task { try? await database.setCategoryOverride(category, for: key) }
        }
    }

    // MARK: Smart filters

    func saveSmartFilter(_ filter: SmartFilter) {
        if let index = smartFilters.firstIndex(where: { $0.id == filter.id }) {
            smartFilters[index] = filter
        } else {
            var added = filter
            added.sortIndex = smartFilters.count
            smartFilters.append(added)
        }
        persistSmartFilters()
    }

    func duplicateSmartFilter(_ id: UUID) -> SmartFilter? {
        guard let original = smartFilters.first(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = String(localized: "\(original.name) Copy")
        copy.root = Self.reidentified(original.root)
        saveSmartFilter(copy)
        return copy
    }

    private static func reidentified(_ group: FilterGroup) -> FilterGroup {
        var copy = group
        copy.id = UUID()
        copy.children = group.children.map { node in
            switch node {
            case .rule(var rule): rule.id = UUID(); return .rule(rule)
            case .group(let child): return .group(reidentified(child))
            }
        }
        return copy
    }

    func deleteSmartFilter(_ id: UUID) {
        smartFilters.removeAll { $0.id == id }
        persistSmartFilters()
    }

    func moveSmartFilters(from source: IndexSet, to destination: Int) {
        smartFilters.move(fromOffsets: source, toOffset: destination)
        persistSmartFilters()
    }

    private func persistSmartFilters() {
        for index in smartFilters.indices { smartFilters[index].sortIndex = index }
        let filters = smartFilters
        Task { try? await database.setValue(filters, forKey: "smartFilters") }
    }

    // MARK: App Sets

    func saveAppSet(_ appSet: AppSet) {
        if let index = appSets.firstIndex(where: { $0.id == appSet.id }) {
            appSets[index] = appSet
        } else {
            var added = appSet
            added.sortIndex = appSets.count
            appSets.append(added)
        }
        persistAppSets()
    }

    func deleteAppSet(_ id: UUID) {
        appSets.removeAll { $0.id == id }
        persistAppSets()
    }

    func addMembers(_ references: [FaceReference], toAppSet id: UUID) {
        guard let index = appSets.firstIndex(where: { $0.id == id }) else { return }
        var existing = Set(appSets[index].members)
        for reference in references where existing.insert(reference).inserted { appSets[index].members.append(reference) }
        persistAppSets()
    }

    func removeMembers(_ references: Set<FaceReference>, fromAppSet id: UUID) {
        guard let index = appSets.firstIndex(where: { $0.id == id }) else { return }
        let names = Set(references.map(\.postScriptName))
        appSets[index].members.removeAll { names.contains($0.postScriptName) }
        persistAppSets()
    }

    func recordAppSetResult(_ id: UUID, result: String) {
        guard let index = appSets.firstIndex(where: { $0.id == id }) else { return }
        appSets[index].lastResult = result
        appSets[index].lastActivated = Date()
        persistAppSets()
    }

    private func persistAppSets() {
        let sets = appSets
        Task { try? await database.setValue(sets, forKey: "appSets") }
    }

    // MARK: Remembered mappings

    func remember(_ mapping: RememberedMapping) {
        rememberedMappings.removeAll { $0.app == mapping.app && $0.document == mapping.document && $0.requestedName == mapping.requestedName }
        rememberedMappings.append(mapping)
        let mappings = rememberedMappings
        Task { try? await database.setValue(mappings, forKey: "rememberedMappings") }
    }

    func forgetMappings() {
        rememberedMappings = []
        Task { try? await database.setValue([RememberedMapping](), forKey: "rememberedMappings") }
    }
}

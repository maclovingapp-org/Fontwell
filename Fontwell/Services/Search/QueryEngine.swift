import Foundation

/// Everything that determines what the browser shows.
struct BrowserQuery: Hashable, Sendable {
    var scope: SidebarItem = .allFonts
    var search = SearchQuery(terms: [])
    var searchAllSources = false
    var filters = QuickFilters()
    var sort = SortDescriptor()
}

/// The inputs a query is evaluated against.
struct QueryContext: Sendable {
    var catalog: CatalogSnapshot
    var organization: OrganizationSnapshot
    var activation: ActivationSnapshot
    var now = Date()
}

struct QueryResult: Sendable, Equatable {
    var families: [FontFamily]
    var faceCount: Int
    var catalogVersion: Int

    static let empty = QueryResult(families: [], faceCount: 0, catalogVersion: 0)
}

/// Pure evaluation of scope + search + filters + sort. Runs off the main actor and checks for
/// cancellation so fast typing never queues stale work.
enum QueryEngine {
    static func run(_ query: BrowserQuery, in context: QueryContext) throws -> QueryResult {
        let catalog = context.catalog
        let org = context.organization
        var candidates: [Int]

        if query.searchAllSources && !query.search.isEmpty {
            candidates = Array(catalog.faces.indices)
        } else {
            candidates = try scopeIndexes(query.scope, context: context)
        }

        var matched: [Int] = []
        matched.reserveCapacity(candidates.count)
        let tagNamesCache = TagNameCache(org: org)
        for (position, index) in candidates.enumerated() {
            if position % 2_048 == 0 { try Task.checkCancellation() }
            let face = catalog.faces[index]
            if !query.search.isEmpty, !matches(query.search, index: index, face: face, context: context, tagNames: tagNamesCache) { continue }
            if !query.filters.isEmpty, !passes(query.filters, index: index, face: face, context: context, tagNames: tagNamesCache) { continue }
            matched.append(index)
        }
        try Task.checkCancellation()
        let families = group(matched, context: context, sort: query.sort)
        return QueryResult(families: families, faceCount: matched.count, catalogVersion: catalog.version)
    }

    // MARK: Scope

    static func scopeIndexes(_ scope: SidebarItem, context: QueryContext) throws -> [Int] {
        let catalog = context.catalog
        let org = context.organization
        let all = catalog.faces.indices
        switch scope {
        case .overview, .allFonts, .smartFilters, .appSets:
            return all.filter {
                if case .iconCollection = catalog.faces[$0].location { return false }
                return true
            }
        case .systemFonts:
            return all.filter { catalog.faces[$0].location.isInstalledBySystem }
        case .active:
            return all.filter {
                let face = catalog.faces[$0]
                return face.location != .system && context.activation.state(for: face).isActive
            }
        case .starred:
            return all.filter { org.favorites[catalog.faces[$0].metadataKey] != nil }
        case .recents:
            let cutoff = context.now.addingTimeInterval(-60 * 86_400)
            let addedCutoff = context.now.addingTimeInterval(-7 * 86_400)
            return all.filter {
                let face = catalog.faces[$0]
                if let used = org.usage[face.metadataKey]?.lastUsed, used > cutoff { return true }
                return !face.location.isInstalledBySystem && face.dateAdded > addedCutoff
            }
        case .google:
            return all.filter { catalog.faces[$0].location == .google }
        case .adobe:
            return all.filter { catalog.faces[$0].location == .adobe }
        case .icons:
            return all.filter { catalog.faces[$0].isIconFont }
        case .smartFilter(let id):
            guard let filter = org.smartFilters[id] else { return [] }
            var result: [Int] = []
            let tagNames = TagNameCache(org: org)
            for index in all {
                if index % 4_096 == 0 { try Task.checkCancellation() }
                if evaluate(.group(filter.root), index: index, context: context, tagNames: tagNames) { result.append(index) }
            }
            return result
        case .library(let id):
            let location = FontLocation.library(id)
            var result = Set(all.filter { catalog.faces[$0].location == location })
            // Linked (non-copied) members of the library's sets also belong to the library view.
            for set in org.sets.values where set.libraryID == id {
                result.formUnion(catalog.resolve(set.members))
            }
            return result.sorted()
        case .set(let id):
            let members = org.descendants(ofSet: id).flatMap(\.members)
            return catalog.resolve(members)
        case .folder(let id, let subpath):
            let location = FontLocation.folder(id)
            guard let folder = org.folders[id] else { return all.filter { catalog.faces[$0].location == location } }
            let root = folder.url
            let prefix = subpath.map { root.appendingPathComponent($0).path + "/" } ?? root.path + "/"
            return all.filter {
                let face = catalog.faces[$0]
                return face.location == location && face.fileURL.path.hasPrefix(prefix)
            }
        case .tag(let id):
            let ids = org.descendants(ofTag: id)
            return all.filter { !(org.tagAssignments[catalog.faces[$0].metadataKey] ?? []).isDisjoint(with: ids) }
        case .appSet(let id):
            guard let appSet = org.appSets[id] else { return [] }
            return catalog.resolve(appSet.members)
        }
    }

    // MARK: Search

    final class TagNameCache {
        let org: OrganizationSnapshot
        private var cache: [FaceKey: String] = [:]
        private var setNames: [String: String] = [:]
        private var setIndexBuilt = false
        private var setNamesByPS: [String: [String]] = [:]
        private var setMembers: [UUID: Set<Int>] = [:]
        private var tagDescendants: [UUID: Set<UUID>] = [:]
        init(org: OrganizationSnapshot) { self.org = org }

        func setMemberIndexes(_ id: UUID, catalog: CatalogSnapshot) -> Set<Int> {
            if let cached = setMembers[id] { return cached }
            let resolved = Set(catalog.resolve(org.descendants(ofSet: id).flatMap(\.members)))
            setMembers[id] = resolved
            return resolved
        }

        func descendants(ofTag id: UUID) -> Set<UUID> {
            if let cached = tagDescendants[id] { return cached }
            let result = org.descendants(ofTag: id)
            tagDescendants[id] = result
            return result
        }

        func tagText(for key: FaceKey) -> String {
            if let cached = cache[key] { return cached }
            let text = (org.tagAssignments[key] ?? []).map { SearchQuery.normalize(org.tagPath($0)) }.joined(separator: " ")
            cache[key] = text
            return text
        }

        func setText(for face: FontFace) -> String {
            if !setIndexBuilt {
                for set in org.sets.values {
                    for member in set.members { setNamesByPS[member.postScriptName, default: []].append(SearchQuery.normalize(set.name)) }
                }
                setIndexBuilt = true
            }
            return (setNamesByPS[face.postScriptName] ?? []).joined(separator: " ")
        }
    }

    static func matches(_ search: SearchQuery, index: Int, face: FontFace, context: QueryContext, tagNames: TagNameCache) -> Bool {
        for term in search.terms {
            let hit: Bool
            switch term.field {
            case .any:
                hit = context.catalog.haystacks[index].contains(term.value)
                    || tagNames.tagText(for: face.metadataKey).contains(term.value)
                    || tagNames.setText(for: face).contains(term.value)
            case .family: hit = SearchQuery.normalize(face.familyName).contains(term.value)
            case .style: hit = SearchQuery.normalize(face.styleName).contains(term.value)
            case .postScript: hit = SearchQuery.normalize(face.postScriptName).contains(term.value)
            case .designer: hit = SearchQuery.normalize(face.designer ?? "").contains(term.value)
            case .manufacturer: hit = SearchQuery.normalize(face.manufacturer ?? "").contains(term.value)
            case .tag: hit = tagNames.tagText(for: face.metadataKey).contains(term.value)
            case .set: hit = tagNames.setText(for: face).contains(term.value)
            case .format: hit = SearchQuery.normalize(face.format.displayName + " " + face.format.shortName).contains(term.value)
            case .script: hit = face.scripts.contains { SearchQuery.normalize($0).contains(term.value) }
            case .language: hit = face.languages.contains { SearchQuery.normalize($0).hasPrefix(term.value) }
            case .category:
                let category = context.organization.category(for: face)
                let name = SearchQuery.normalize(category.displayName)
                hit = name == term.value || SearchQuery.normalize(category.rawValue) == term.value || name.hasPrefix(term.value)
            case .license: hit = SearchQuery.normalize(face.licenseSummary ?? "").contains(term.value)
            }
            if hit == term.negated { return false }
        }
        return true
    }

    // MARK: Quick filters

    static func passes(_ filters: QuickFilters, index: Int, face: FontFace, context: QueryContext, tagNames: TagNameCache) -> Bool {
        let org = context.organization
        if !filters.activation.isEmpty, !filters.activation.contains(context.activation.state(for: face)) { return false }
        if !filters.categories.isEmpty, !filters.categories.contains(org.category(for: face)) { return false }
        if !filters.formats.isEmpty, !filters.formats.contains(face.format) { return false }
        if !filters.sources.isEmpty, !filters.sources.contains(SourceKind(face.location)) { return false }
        if !filters.scripts.isEmpty, filters.scripts.isDisjoint(with: face.scripts) { return false }
        if !filters.tagIDs.isEmpty {
            let assigned = org.tagAssignments[face.metadataKey] ?? []
            if filters.tagIDs.allSatisfy({ assigned.isDisjoint(with: tagNames.descendants(ofTag: $0)) }) { return false }
        }
        if let range = filters.weightRange, !range.contains(Double(face.weightClass)) { return false }
        if let range = filters.widthRange, !range.contains(Double(face.widthClass)) { return false }
        if let band = filters.xHeightBand {
            guard let ratio = face.xHeightRatio, band.contains(ratio) else { return false }
        }
        switch filters.italic {
        case .any: break
        case .upright: if face.isItalic { return false }
        case .italic: if !face.isItalic { return false }
        }
        if filters.variableOnly, !face.isVariable { return false }
        if filters.monospacedOnly, !face.isMonospaced { return false }
        if filters.hasLicenseOnly, !face.hasLicenseText { return false }
        if !filters.duplicates.isEmpty, !filters.duplicates.contains(context.catalog.duplicateStates[index]) { return false }
        if let days = filters.addedWithinDays, face.dateAdded < context.now.addingTimeInterval(-Double(days) * 86_400) { return false }
        return true
    }

    // MARK: Smart filter evaluation

    static func evaluate(_ node: FilterNode, index: Int, context: QueryContext, tagNames: TagNameCache) -> Bool {
        switch node {
        case .group(let group):
            if group.children.isEmpty { return true }
            switch group.match {
            case .all: return group.children.allSatisfy { evaluate($0, index: index, context: context, tagNames: tagNames) }
            case .any: return group.children.contains { evaluate($0, index: index, context: context, tagNames: tagNames) }
            }
        case .rule(let rule):
            return evaluate(rule, index: index, context: context, tagNames: tagNames)
        }
    }

    static func evaluate(_ rule: FilterRule, index: Int, context: QueryContext, tagNames: TagNameCache) -> Bool {
        let face = context.catalog.faces[index]
        let org = context.organization
        let key = face.metadataKey

        func text(_ value: String) -> Bool { compareText(SearchQuery.normalize(value), rule.op, SearchQuery.normalize(rule.value)) }
        func number(_ value: Double?) -> Bool {
            guard let value, let target = Double(rule.value.replacingOccurrences(of: ",", with: ".")) else { return false }
            switch rule.op {
            case .equals: return abs(value - target) < 0.0001
            case .greaterThan: return value > target
            case .lessThan: return value < target
            default: return false
            }
        }
        func boolean(_ value: Bool) -> Bool { rule.op == .isTrue ? value : (rule.op == .isFalse ? !value : false) }
        func date(_ value: Date?) -> Bool {
            switch rule.op {
            case .inLastDays, .notInLastDays:
                guard let days = Double(rule.value) else { return false }
                let inRange = value.map { $0 >= context.now.addingTimeInterval(-days * 86_400) } ?? false
                return rule.op == .inLastDays ? inRange : !inRange
            case .before, .after:
                guard let value, let target = ISO8601DateFormatter.dateOnly.date(from: rule.value) ?? ISO8601DateFormatter().date(from: rule.value) else { return false }
                return rule.op == .before ? value < target : value > target
            default: return false
            }
        }
        func choice(_ matchesValue: Bool) -> Bool { rule.op == .isNot ? !matchesValue : matchesValue }

        switch rule.field {
        case .anyName: return text([face.familyName, face.styleName, face.postScriptName, face.fullName].joined(separator: " "))
        case .family: return text(face.familyName)
        case .style: return text(face.styleName)
        case .postScriptName: return text(face.postScriptName)
        case .designer: return text(face.designer ?? "")
        case .manufacturer: return text(face.manufacturer ?? "")
        case .license: return text(face.licenseSummary ?? "")
        case .axis: return text(face.axes.map { "\($0.tag) \($0.name)" }.joined(separator: " "))
        case .language: return text(face.languages.joined(separator: " "))
        case .activation: return choice(context.activation.state(for: face).rawValue == rule.value || (rule.value == "active" && context.activation.state(for: face).isActive))
        case .source: return choice(SourceKind(face.location).rawValue == rule.value)
        case .format: return choice(face.format.rawValue == rule.value)
        case .category: return choice(org.category(for: face).rawValue == rule.value)
        case .script: return choice(face.scripts.contains(rule.value))
        case .tag:
            guard let id = UUID(uuidString: rule.value) else { return rule.op == .isNot }
            return choice(!(org.tagAssignments[key] ?? []).isDisjoint(with: tagNames.descendants(ofTag: id)))
        case .set:
            guard let id = UUID(uuidString: rule.value) else { return rule.op == .isNot }
            return choice(tagNames.setMemberIndexes(id, catalog: context.catalog).contains(index))
        case .library:
            guard let id = UUID(uuidString: rule.value) else { return rule.op == .isNot }
            return choice(face.location == .library(id))
        case .duplicateState: return choice(context.catalog.duplicateStates[index].rawValue == rule.value)
        case .weight: return number(Double(face.weightClass))
        case .width: return number(Double(face.widthClass))
        case .xHeight: return number(face.xHeightRatio.map { $0 * 100 })
        case .useCount: return number(Double(org.usage[key]?.count ?? 0))
        case .glyphCount: return number(Double(face.glyphCount))
        case .italic: return boolean(face.isItalic)
        case .monospaced: return boolean(face.isMonospaced)
        case .variable: return boolean(face.isVariable)
        case .hasLicense: return boolean(face.hasLicenseText)
        case .favorite: return boolean(org.favorites[key] != nil)
        case .dateAdded: return date(face.dateAdded)
        case .dateModified: return date(face.dateModified)
        case .dateUsed: return date(org.usage[key]?.lastUsed)
        }
    }

    static func compareText(_ value: String, _ op: FilterOperator, _ target: String) -> Bool {
        switch op {
        case .contains: return value.contains(target)
        case .doesNotContain: return !value.contains(target)
        case .is: return value == target
        case .isNot: return value != target
        case .beginsWith: return value.hasPrefix(target)
        case .endsWith: return value.hasSuffix(target)
        default: return false
        }
    }

    // MARK: Grouping & sorting

    static func group(_ indexes: [Int], context: QueryContext, sort: SortDescriptor) -> [FontFamily] {
        let catalog = context.catalog
        var buckets: [String: [Int]] = [:]
        var order: [String] = []
        for index in indexes {
            let key = catalog.faces[index].familyKey
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(index)
        }
        var families: [(family: FontFamily, members: [Int])] = order.map { key in
            let members = buckets[key]!.sorted { faceOrder(catalog.faces[$0], catalog.faces[$1]) }
            let representative = members.min { representativeScore(catalog.faces[$0]) < representativeScore(catalog.faces[$1]) } ?? members[0]
            let family = FontFamily(
                id: key,
                name: catalog.faces[members[0]].familyName,
                faceIDs: members.map { catalog.faces[$0].id },
                representativeID: catalog.faces[representative].id
            )
            return (family, members)
        }
        sortFamilies(&families, context: context, sort: sort)
        return families.map(\.family)
    }

    /// Faces sort upright before italic, then by weight, width and style name.
    static func faceOrder(_ a: FontFace, _ b: FontFace) -> Bool {
        if a.widthClass != b.widthClass { return a.widthClass == 5 ? true : (b.widthClass == 5 ? false : a.widthClass < b.widthClass) }
        if a.weightClass != b.weightClass { return a.weightClass < b.weightClass }
        if a.isItalic != b.isItalic { return !a.isItalic }
        if a.styleName != b.styleName { return a.styleName.localizedStandardCompare(b.styleName) == .orderedAscending }
        return a.fileURL.path < b.fileURL.path
    }

    static func representativeScore(_ face: FontFace) -> Int {
        abs(face.weightClass - 400) + (face.isItalic ? 1_000 : 0) + abs(face.widthClass - 5) * 200 + (face.location == .system ? 0 : 1)
    }

    static func sortFamilies(_ families: inout [(family: FontFamily, members: [Int])], context: QueryContext, sort: SortDescriptor) {
        let catalog = context.catalog
        let org = context.organization
        // Which sets hold each PostScript name, looked up once instead of searching every set per family.
        var setsByName: [String: Set<UUID>] = [:]
        if sort.key == .sets {
            for set in org.sets.values { for member in set.members { setsByName[member.postScriptName, default: []].insert(set.id) } }
        }
        func rep(_ entry: (family: FontFamily, members: [Int])) -> FontFace { catalog.face(entry.family.representativeID) ?? catalog.faces[entry.members[0]] }
        func keyString(_ entry: (family: FontFamily, members: [Int])) -> String {
            let face = rep(entry)
            switch sort.key {
            case .format: return face.format.displayName
            case .category: return org.category(for: face).displayName
            case .version: return face.version ?? ""
            case .location: return face.location.displayName + face.fileURL.path
            case .designer: return face.designer ?? "\u{FFFF}"
            case .manufacturer: return face.manufacturer ?? "\u{FFFF}"
            case .license: return face.licenseSummary ?? "\u{FFFF}"
            case .tags: return entry.members.compactMap { org.tagAssignments[catalog.faces[$0].metadataKey]?.compactMap { org.tags[$0]?.name }.sorted().first }.sorted().first ?? "\u{FFFF}"
            default: return entry.family.name
            }
        }
        func number(_ entry: (family: FontFamily, members: [Int])) -> Double {
            switch sort.key {
            case .styles: return Double(entry.members.count)
            case .favorite: return entry.members.contains { org.favorites[catalog.faces[$0].metadataKey] != nil } ? 1 : 0
            case .variable: return entry.members.contains { catalog.faces[$0].isVariable } ? 1 : 0
            case .uses: return Double(entry.members.reduce(0) { $0 + (org.usage[catalog.faces[$1].metadataKey]?.count ?? 0) })
            case .popularity:
                let uses = Double(entry.members.reduce(0) { $0 + (org.usage[catalog.faces[$1].metadataKey]?.count ?? 0) })
                let rank = org.googlePopularity[entry.family.name].map { 1.0 / Double(max($0, 1)) } ?? 0
                return uses * 10 + rank
            case .dateAdded: return entry.members.map { catalog.faces[$0].dateAdded.timeIntervalSince1970 }.max() ?? 0
            case .dateModified: return entry.members.map { catalog.faces[$0].dateModified.timeIntervalSince1970 }.max() ?? 0
            case .dateUsed: return entry.members.compactMap { org.usage[catalog.faces[$0].metadataKey]?.lastUsed.timeIntervalSince1970 }.max() ?? 0
            case .sets:
                return Double(entry.members.reduce(into: Set<UUID>()) { $0.formUnion(setsByName[catalog.faces[$1].postScriptName] ?? []) }.count)
            case .activation:
                let rank: (ActivationState) -> Double = { state in
                    switch state {
                    case .activeByFontwell: 6
                    case .activeTemporarily: 5
                    case .activeExternally: 4
                    case .protectedSystem: 3
                    case .conflict: 2
                    case .inactive: 1
                    case .unavailable, .unsupported: 0
                    }
                }
                return entry.members.map { rank(context.activation.state(for: catalog.faces[$0])) }.max() ?? 0
            case .random:
                var hasher = Hasher()
                hasher.combine(sort.randomSeed)
                hasher.combine(entry.family.id)
                return Double(UInt32(truncatingIfNeeded: hasher.finalize()))
            default: return 0
            }
        }
        let numeric: Set<SortKey> = [.styles, .favorite, .variable, .uses, .popularity, .dateAdded, .dateModified, .dateUsed, .sets, .activation, .random]
        if numeric.contains(sort.key) {
            let values = families.map { number($0) }
            let names = families.map { $0.family.name }
            let order = families.indices.sorted { a, b in
                if values[a] != values[b] {
                    // Numeric "descending first" defaults feel natural: most styles, most used, newest.
                    return sort.ascending ? values[a] > values[b] : values[a] < values[b]
                }
                return names[a].localizedStandardCompare(names[b]) == .orderedAscending
            }
            families = order.map { families[$0] }
        } else {
            let keys = families.map { keyString($0) }
            let names = families.map { $0.family.name }
            let order = families.indices.sorted { a, b in
                let comparison = keys[a].localizedStandardCompare(keys[b])
                if comparison != .orderedSame { return sort.ascending ? comparison == .orderedAscending : comparison == .orderedDescending }
                return names[a].localizedStandardCompare(names[b]) == .orderedAscending
            }
            families = order.map { families[$0] }
        }
    }
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let dateOnly: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter
    }()
}

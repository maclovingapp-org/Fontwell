import Foundation

// MARK: - Smart filter rule model

/// Fields a smart filter rule can test.
enum FilterField: String, Codable, Sendable, CaseIterable, Identifiable {
    case anyName, family, style, postScriptName
    case activation, source, format, category
    case weight, width, italic, monospaced, xHeight
    case variable, axis
    case script, language
    case tag, set, library
    case hasLicense, license
    case duplicateState
    case favorite
    case designer, manufacturer
    case dateAdded, dateModified, dateUsed
    case useCount, glyphCount

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anyName: String(localized: "Any Name")
        case .family: String(localized: "Family")
        case .style: String(localized: "Style")
        case .postScriptName: String(localized: "PostScript Name")
        case .activation: String(localized: "Activation")
        case .source: String(localized: "Source")
        case .format: String(localized: "Format")
        case .category: String(localized: "Category")
        case .weight: String(localized: "Weight")
        case .width: String(localized: "Width")
        case .italic: String(localized: "Italic")
        case .monospaced: String(localized: "Monospaced")
        case .xHeight: String(localized: "x-Height")
        case .variable: String(localized: "Variable")
        case .axis: String(localized: "Variation Axis")
        case .script: String(localized: "Script")
        case .language: String(localized: "Language")
        case .tag: String(localized: "Tag")
        case .set: String(localized: "Set")
        case .library: String(localized: "Library")
        case .hasLicense: String(localized: "Has License")
        case .license: String(localized: "License")
        case .duplicateState: String(localized: "Duplicates")
        case .favorite: String(localized: "Starred")
        case .designer: String(localized: "Designer")
        case .manufacturer: String(localized: "Manufacturer")
        case .dateAdded: String(localized: "Date Added")
        case .dateModified: String(localized: "Date Modified")
        case .dateUsed: String(localized: "Date Used")
        case .useCount: String(localized: "Uses")
        case .glyphCount: String(localized: "Glyph Count")
        }
    }

    enum ValueKind: Sendable { case text, number, boolean, date, choice }

    var valueKind: ValueKind {
        switch self {
        case .anyName, .family, .style, .postScriptName, .designer, .manufacturer, .license, .axis, .language: .text
        case .weight, .width, .xHeight, .useCount, .glyphCount: .number
        case .italic, .monospaced, .variable, .hasLicense, .favorite: .boolean
        case .dateAdded, .dateModified, .dateUsed: .date
        case .activation, .source, .format, .category, .script, .tag, .set, .library, .duplicateState: .choice
        }
    }

    var operators: [FilterOperator] {
        switch valueKind {
        case .text: [.contains, .doesNotContain, .is, .isNot, .beginsWith, .endsWith]
        case .number: [.equals, .greaterThan, .lessThan]
        case .boolean: [.isTrue, .isFalse]
        case .date: [.inLastDays, .notInLastDays, .before, .after]
        case .choice: [.is, .isNot]
        }
    }
}

enum FilterOperator: String, Codable, Sendable, CaseIterable, Identifiable {
    case contains, doesNotContain, `is`, isNot, beginsWith, endsWith
    case equals, greaterThan, lessThan
    case isTrue, isFalse
    case inLastDays, notInLastDays, before, after

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contains: String(localized: "contains")
        case .doesNotContain: String(localized: "does not contain")
        case .is: String(localized: "is")
        case .isNot: String(localized: "is not")
        case .beginsWith: String(localized: "begins with")
        case .endsWith: String(localized: "ends with")
        case .equals: String(localized: "equals")
        case .greaterThan: String(localized: "is greater than")
        case .lessThan: String(localized: "is less than")
        case .isTrue: String(localized: "is yes")
        case .isFalse: String(localized: "is no")
        case .inLastDays: String(localized: "is in the last (days)")
        case .notInLastDays: String(localized: "is not in the last (days)")
        case .before: String(localized: "is before")
        case .after: String(localized: "is after")
        }
    }

    var needsValue: Bool { self != .isTrue && self != .isFalse }
}

struct FilterRule: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var field: FilterField
    var op: FilterOperator
    /// Values are stored as strings and interpreted per field (numbers, ISO dates, enum raw values,
    /// or UUIDs for tags/sets/libraries).
    var value: String

    init(id: UUID = UUID(), field: FilterField, op: FilterOperator? = nil, value: String = "") {
        self.id = id
        self.field = field
        self.op = op ?? field.operators[0]
        self.value = value
    }
}

enum FilterMatch: String, Codable, Sendable, CaseIterable {
    case all, any
    var title: String { self == .all ? String(localized: "All") : String(localized: "Any") }
}

indirect enum FilterNode: Codable, Hashable, Sendable, Identifiable {
    case rule(FilterRule)
    case group(FilterGroup)

    var id: UUID {
        switch self {
        case .rule(let rule): rule.id
        case .group(let group): group.id
        }
    }
}

struct FilterGroup: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var match: FilterMatch = .all
    var children: [FilterNode] = []

    var ruleCount: Int {
        children.reduce(0) { count, node in
            switch node {
            case .rule: count + 1
            case .group(let group): count + group.ruleCount
            }
        }
    }
}

/// A saved dynamic filter shown in the sidebar.
struct SmartFilter: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var name: String
    var root: FilterGroup
    var sortIndex: Int
    var symbolName: String

    init(id: UUID = UUID(), name: String, root: FilterGroup = FilterGroup(), sortIndex: Int = 0, symbolName: String = "line.3.horizontal.decrease.circle") {
        self.id = id
        self.name = name
        self.root = root
        self.sortIndex = sortIndex
        self.symbolName = symbolName
    }
}

// MARK: - Quick filter panel

enum ItalicFilter: String, Codable, Sendable, CaseIterable {
    case any, upright, italic
    var title: String {
        switch self {
        case .any: String(localized: "Any")
        case .upright: String(localized: "Upright")
        case .italic: String(localized: "Italic")
        }
    }
}

enum DuplicateState: String, Codable, Sendable, CaseIterable, Identifiable {
    case unique
    case exactDuplicate
    case otherVersion
    case nameCollision

    var id: String { rawValue }
    var title: String {
        switch self {
        case .unique: String(localized: "Unique")
        case .exactDuplicate: String(localized: "Exact duplicate")
        case .otherVersion: String(localized: "Other version exists")
        case .nameCollision: String(localized: "Same name, different file")
        }
    }
    var symbolName: String {
        switch self {
        case .unique: "circle"
        case .exactDuplicate: "square.on.square"
        case .otherVersion: "clock.arrow.2.circlepath"
        case .nameCollision: "exclamationmark.2"
        }
    }
}

/// Source kinds used by filters (a flattened view of `FontLocation`).
enum SourceKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case system, installed, library, folder, google, adobe, icons, external

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: String(localized: "macOS")
        case .installed: String(localized: "Installed")
        case .library: String(localized: "Libraries")
        case .folder: String(localized: "Folders")
        case .google: "Google Fonts"
        case .adobe: "Adobe Fonts"
        case .icons: String(localized: "Icon Collections")
        case .external: String(localized: "Other Apps")
        }
    }

    init(_ location: FontLocation) {
        switch location {
        case .system: self = .system
        case .computer, .user: self = .installed
        case .library: self = .library
        case .folder: self = .folder
        case .google: self = .google
        case .adobe: self = .adobe
        case .iconCollection: self = .icons
        case .external: self = .external
        }
    }
}

/// The state of the filter panel. Every active criterion is rendered as a removable token.
struct QuickFilters: Codable, Hashable, Sendable {
    var activation: Set<ActivationState> = []
    var categories: Set<FontCategory> = []
    var formats: Set<FontFormat> = []
    var sources: Set<SourceKind> = []
    var scripts: Set<String> = []
    var tagIDs: Set<UUID> = []
    var weightRange: ClosedRange<Double>? = nil
    var widthRange: ClosedRange<Double>? = nil
    var xHeightBand: XHeightBand? = nil
    var italic: ItalicFilter = .any
    var variableOnly = false
    var monospacedOnly = false
    var hasLicenseOnly = false
    var duplicates: Set<DuplicateState> = []
    var addedWithinDays: Int? = nil

    var isEmpty: Bool { self == QuickFilters() }

    var activeCount: Int {
        var count = activation.count + categories.count + formats.count + sources.count + scripts.count + tagIDs.count + duplicates.count
        if weightRange != nil { count += 1 }
        if widthRange != nil { count += 1 }
        if xHeightBand != nil { count += 1 }
        if italic != .any { count += 1 }
        if variableOnly { count += 1 }
        if monospacedOnly { count += 1 }
        if hasLicenseOnly { count += 1 }
        if addedWithinDays != nil { count += 1 }
        return count
    }
}

enum XHeightBand: String, Codable, Sendable, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var title: String {
        switch self {
        case .low: String(localized: "Low x-height")
        case .medium: String(localized: "Medium x-height")
        case .high: String(localized: "High x-height")
        }
    }
    func contains(_ ratio: Double) -> Bool {
        switch self {
        case .low: ratio < 0.46
        case .medium: ratio >= 0.46 && ratio < 0.54
        case .high: ratio >= 0.54
        }
    }
}

// MARK: - Sorting

enum SortKey: String, Codable, Sendable, CaseIterable, Identifiable {
    case name, styles, favorite, format, category, tags, sets, version, location, designer, manufacturer, license, variable, uses, dateAdded, dateModified, dateUsed, popularity, activation, random

    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: String(localized: "Name")
        case .styles: String(localized: "Number of Styles")
        case .favorite: String(localized: "Starred")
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
        case .activation: String(localized: "Activation")
        case .random: String(localized: "Random (Discover)")
        }
    }
}

struct SortDescriptor: Codable, Hashable, Sendable {
    var key: SortKey = .name
    var ascending = true
    var randomSeed: UInt64 = 1
}

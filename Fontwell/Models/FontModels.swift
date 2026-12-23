import Foundation

// MARK: - Format

/// The binary format of a font file. Determined from the file signature, not the extension.
enum FontFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case openTypeCFF = "otf"
    case openTypeTrueType = "ttf-ot"
    case trueType = "ttf"
    case collection = "ttc"
    case dfont
    case type1
    case woff
    case woff2
    case bitmap
    case unknown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openTypeCFF: "OpenType (CFF)"
        case .openTypeTrueType: "OpenType (TrueType)"
        case .trueType: "TrueType"
        case .collection: "TrueType Collection"
        case .dfont: "Datafork TrueType"
        case .type1: "PostScript Type 1"
        case .woff: "WOFF"
        case .woff2: "WOFF2"
        case .bitmap: "Bitmap"
        case .unknown: String(localized: "Unknown")
        }
    }

    var shortName: String {
        switch self {
        case .openTypeCFF, .openTypeTrueType: "OTF"
        case .trueType: "TTF"
        case .collection: "TTC"
        case .dfont: "DFONT"
        case .type1: "T1"
        case .woff: "WOFF"
        case .woff2: "WOFF2"
        case .bitmap: "BMP"
        case .unknown: "?"
        }
    }

    /// Web fonts may be inspected and previewed but are never offered for OS activation.
    var isWebFont: Bool { self == .woff || self == .woff2 }
    var canActivate: Bool { !isWebFont && self != .unknown }

    static let fontFileExtensions: Set<String> = ["otf", "ttf", "ttc", "otc", "dfont", "pfb", "pfa", "lwfn", "woff", "woff2", "suit", "fon"]
}

// MARK: - Location

/// Where a font file lives. Used for protection rules, activation ownership and sidebar scoping.
enum FontLocation: Hashable, Codable, Sendable {
    /// `/System/Library/Fonts` and system-managed downloadable assets. Never mutated.
    case system
    /// `/Library/Fonts` (installed for all users).
    case computer
    /// `~/Library/Fonts` (installed for this user).
    case user
    /// Copied into a portable Fontwell library package.
    case library(UUID)
    /// A user-selected referenced folder (never copied).
    case folder(UUID)
    /// Downloaded from Google Fonts into Fontwell's cache.
    case google
    /// Synchronized locally by Adobe Creative Cloud (read-only).
    case adobe
    /// A downloaded or imported icon collection.
    case iconCollection(String)
    /// Registered with the system by another app from an unknown location.
    case external

    var isProtected: Bool { self == .system }
    var isInstalledBySystem: Bool { self == .system || self == .computer || self == .user }

    var displayName: String {
        switch self {
        case .system: String(localized: "macOS")
        case .computer: String(localized: "Computer Fonts")
        case .user: String(localized: "User Fonts")
        case .library: String(localized: "Library")
        case .folder: String(localized: "Folder")
        case .google: "Google Fonts"
        case .adobe: "Adobe Fonts"
        case .iconCollection: String(localized: "Icon Collection")
        case .external: String(localized: "Other App")
        }
    }

    /// Compact string form used for persistence.
    var storageKey: String {
        switch self {
        case .system: "system"
        case .computer: "computer"
        case .user: "user"
        case .library(let id): "library:\(id.uuidString)"
        case .folder(let id): "folder:\(id.uuidString)"
        case .google: "google"
        case .adobe: "adobe"
        case .iconCollection(let name): "icons:\(name)"
        case .external: "external"
        }
    }

    init(storageKey: String) {
        let parts = storageKey.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts.first {
        case "system": self = .system
        case "computer": self = .computer
        case "user": self = .user
        case "library": self = parts.count > 1 ? UUID(uuidString: parts[1]).map { .library($0) } ?? .external : .external
        case "folder": self = parts.count > 1 ? UUID(uuidString: parts[1]).map { .folder($0) } ?? .external : .external
        case "google": self = .google
        case "adobe": self = .adobe
        case "icons": self = .iconCollection(parts.count > 1 ? parts[1] : "")
        default: self = .external
        }
    }
}

// MARK: - Category

/// Typographic classification. Derived from OS/2 family class, PANOSE and names, and correctable
/// by the user.
enum FontCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case serif, sansSerif, slabSerif, script, display, monospace, blackletter, symbol, other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .serif: String(localized: "Serif")
        case .sansSerif: String(localized: "Sans Serif")
        case .slabSerif: String(localized: "Slab Serif")
        case .script: String(localized: "Script")
        case .display: String(localized: "Display")
        case .monospace: String(localized: "Monospace")
        case .blackletter: String(localized: "Blackletter")
        case .symbol: String(localized: "Symbol")
        case .other: String(localized: "Other")
        }
    }
}

// MARK: - Variation axis

struct VariationAxis: Codable, Sendable, Hashable, Identifiable {
    var tag: String
    var name: String
    var minValue: Double
    var maxValue: Double
    var defaultValue: Double
    /// The numeric four-character identifier Core Text uses for the axis.
    var identifier: UInt32
    var id: String { tag }
}

/// An OpenType layout feature supported by a face.
struct OpenTypeFeature: Codable, Sendable, Hashable, Identifiable {
    var tag: String
    var name: String
    var id: String { tag }

    static let knownNames: [String: String] = [
        "aalt": "Access All Alternates", "abvs": "Above-base Substitutions", "afrc": "Alternative Fractions",
        "c2sc": "Small Capitals From Capitals", "calt": "Contextual Alternates", "case": "Case-Sensitive Forms",
        "ccmp": "Glyph Composition", "clig": "Contextual Ligatures", "cpsp": "Capital Spacing", "cswh": "Contextual Swash",
        "dlig": "Discretionary Ligatures", "dnom": "Denominators", "frac": "Fractions", "hist": "Historical Forms",
        "hlig": "Historical Ligatures", "kern": "Kerning", "liga": "Standard Ligatures", "lnum": "Lining Figures",
        "locl": "Localized Forms", "mark": "Mark Positioning", "mkmk": "Mark to Mark Positioning", "numr": "Numerators",
        "onum": "Oldstyle Figures", "ordn": "Ordinals", "ornm": "Ornaments", "pcap": "Petite Capitals",
        "pnum": "Proportional Figures", "rlig": "Required Ligatures", "salt": "Stylistic Alternates", "sinf": "Scientific Inferiors",
        "smcp": "Small Capitals", "subs": "Subscript", "sups": "Superscript", "swsh": "Swash", "titl": "Titling",
        "tnum": "Tabular Figures", "unic": "Unicase", "zero": "Slashed Zero", "size": "Optical Size",
        "init": "Initial Forms", "medi": "Medial Forms", "fina": "Terminal Forms", "isol": "Isolated Forms",
        "rclt": "Required Contextual Alternates", "vert": "Vertical Writing", "vkrn": "Vertical Kerning",
        "cv01": "Character Variant 1", "cv02": "Character Variant 2", "cv03": "Character Variant 3",
    ]

    static func displayName(for tag: String) -> String {
        if let known = knownNames[tag] { return known }
        if tag.hasPrefix("ss"), let number = Int(tag.dropFirst(2)) { return "Stylistic Set \(number)" }
        if tag.hasPrefix("cv"), let number = Int(tag.dropFirst(2)) { return "Character Variant \(number)" }
        return tag
    }

    /// Features that are applied by default and are not interesting as user toggles.
    static let alwaysOn: Set<String> = ["ccmp", "locl", "mark", "mkmk", "rlig", "rclt", "abvs", "blws", "init", "medi", "fina", "isol", "vert", "vkrn", "size"]
}

// MARK: - File

/// A font file on disk. One file may contain several faces (collections).
struct FontFile: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var url: URL
    var location: FontLocation
    var format: FontFormat
    var size: Int64
    var modified: Date
    var sha256: String?
    var faceCount: Int
    var issue: FontFileIssue?
}

/// Problems detected with a file during indexing. Never silently dropped.
enum FontFileIssue: String, Codable, Sendable, Hashable {
    case unreadable
    case unsupportedFormat
    case noFaces
    case missing
    case permissionDenied

    var message: String {
        switch self {
        case .unreadable: String(localized: "The file could not be read. It may be damaged.")
        case .unsupportedFormat: String(localized: "This macOS version cannot read this font format.")
        case .noFaces: String(localized: "Core Text found no usable fonts in this file.")
        case .missing: String(localized: "The file is missing or its volume is offline.")
        case .permissionDenied: String(localized: "Fontwell no longer has permission to read this file.")
        }
    }
}

// MARK: - Face

/// A single indexed font face. This is the central, lean, value-typed record that the browser,
/// search and filters operate on. Large text fields (license text, description) live in
/// `FontFaceDetails` and are loaded on demand.
struct FontFace: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var fileID: UUID
    var faceIndex: Int
    var fileURL: URL
    var location: FontLocation
    var format: FontFormat

    var postScriptName: String
    var familyName: String
    var styleName: String
    var fullName: String

    var version: String?
    var designer: String?
    var manufacturer: String?
    var licenseSummary: String?
    var hasLicenseText: Bool

    var category: FontCategory
    /// OS/2 usWeightClass (100–1000). Derived from Core Text weight when OS/2 is missing.
    var weightClass: Int
    /// OS/2 usWidthClass (1–9).
    var widthClass: Int
    var slant: Double
    var isItalic: Bool
    var isMonospaced: Bool
    var isVariable: Bool
    var isColor: Bool
    var axes: [VariationAxis]
    var glyphCount: Int
    var xHeightRatio: Double?
    var scripts: [String]
    var languages: [String]
    var featureTags: [String]
    var isIconFont: Bool

    var fingerprint: String?
    var fileSize: Int64
    var dateAdded: Date
    var dateModified: Date

    /// Stable key for user metadata (tags, favorites, usage) that survives re-indexing and is
    /// shared by byte-identical copies of the same face.
    var metadataKey: FaceKey { FaceKey(postScriptName: postScriptName, fingerprint: fingerprint) }

    var familyKey: String { FontFamily.key(for: familyName) }

    var displayStyle: String { styleName.isEmpty ? String(localized: "Regular") : styleName }
}

/// Portable identity of a face: PostScript name plus the file content hash (when known).
struct FaceKey: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    var postScriptName: String
    var fingerprint: String?

    var description: String { fingerprint.map { "\(postScriptName)|\($0.prefix(16))" } ?? postScriptName }
    var storageString: String { fingerprint.map { "\(postScriptName)|\($0)" } ?? postScriptName }

    init(postScriptName: String, fingerprint: String?) {
        self.postScriptName = postScriptName
        self.fingerprint = fingerprint
    }

    init(storageString: String) {
        let parts = storageString.split(separator: "|", maxSplits: 1).map(String.init)
        postScriptName = parts.first ?? storageString
        fingerprint = parts.count > 1 ? parts[1] : nil
    }

    static func < (lhs: FaceKey, rhs: FaceKey) -> Bool { lhs.storageString < rhs.storageString }
}

/// A portable reference to a face used by sets and App Sets. Resolves by exact fingerprint
/// first, then by PostScript name.
struct FaceReference: Hashable, Codable, Sendable {
    var postScriptName: String
    var fingerprint: String?
    var familyName: String?
    var styleName: String?

    init(postScriptName: String, fingerprint: String?, familyName: String? = nil, styleName: String? = nil) {
        self.postScriptName = postScriptName
        self.fingerprint = fingerprint
        self.familyName = familyName
        self.styleName = styleName
    }

    init(face: FontFace) {
        self.init(postScriptName: face.postScriptName, fingerprint: face.fingerprint, familyName: face.familyName, styleName: face.styleName)
    }

    var key: FaceKey { FaceKey(postScriptName: postScriptName, fingerprint: fingerprint) }
}

/// Long-form metadata loaded on demand for the inspector.
struct FontFaceDetails: Codable, Sendable, Hashable {
    var uniqueName: String?
    var copyright: String?
    var trademark: String?
    var licenseText: String?
    var licenseURL: String?
    var vendorURL: String?
    var designerURL: String?
    var descriptionText: String?
    var sampleText: String?
    var vendorID: String?
    var embedding: String?
    var panose: String?
    var unitsPerEm: Int?
    var ascender: Double?
    var descender: Double?
    var capHeight: Double?
    var xHeight: Double?
}

// MARK: - Family

/// A group of faces sharing a family name within a result set.
struct FontFamily: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var faceIDs: [UUID]
    /// The face used for the family specimen (closest to Regular).
    var representativeID: UUID

    static func key(for familyName: String) -> String {
        familyName.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

// MARK: - Activation

/// The activation state shown for a face. Always paired with a symbol and text in the UI.
enum ActivationState: String, Codable, Sendable, CaseIterable {
    case inactive
    case activeByFontwell
    case activeTemporarily
    case activeExternally
    case protectedSystem
    case conflict
    case unavailable
    case unsupported

    var isActive: Bool {
        switch self {
        case .activeByFontwell, .activeTemporarily, .activeExternally, .protectedSystem: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .inactive: String(localized: "Inactive")
        case .activeByFontwell: String(localized: "Active")
        case .activeTemporarily: String(localized: "Active until quit")
        case .activeExternally: String(localized: "Installed")
        case .protectedSystem: String(localized: "System")
        case .conflict: String(localized: "Name conflict")
        case .unavailable: String(localized: "Unavailable")
        case .unsupported: String(localized: "Preview only")
        }
    }

    var detail: String {
        switch self {
        case .inactive: String(localized: "Not available to other apps. Activate to use it.")
        case .activeByFontwell: String(localized: "Activated by Fontwell for this login session.")
        case .activeTemporarily: String(localized: "Activated by Fontwell and removed when Fontwell quits.")
        case .activeExternally: String(localized: "Installed or activated outside Fontwell. Fontwell will not deactivate it.")
        case .protectedSystem: String(localized: "Part of macOS. It is always available and protected.")
        case .conflict: String(localized: "A different font with the same PostScript name is already active.")
        case .unavailable: String(localized: "The file is missing, offline or unreadable.")
        case .unsupported: String(localized: "Web fonts can be previewed but not activated system-wide.")
        }
    }

    var symbolName: String {
        switch self {
        case .inactive: "checkmark.circle"
        case .activeByFontwell: "checkmark.circle.fill"
        case .activeTemporarily: "checkmark.circle.fill"
        case .activeExternally: "lock.circle.fill"
        case .protectedSystem: "lock.circle.fill"
        case .conflict: "exclamationmark.triangle.fill"
        case .unavailable: "questionmark.circle"
        case .unsupported: "eye.circle"
        }
    }
}

/// What a font's status pill says (owner decision, 14 Nov 2026): one answer for a family or a
/// style, worked out from the states of its faces. The on states mean other apps can use the
/// font now; the rest mean they can't. Every state has its own mark and word, so it never
/// depends on colour.
enum FontStatus: Equatable, Sendable {
    case active
    case activeUntilQuit
    /// Some styles are on and some are off.
    case partlyActive(on: Int, of: Int)
    /// On, but installed outside Fontwell, so Fontwell can't turn it off.
    case installed
    /// Part of macOS: always on.
    case system
    case off
    case conflict
    case missing
    case previewOnly

    /// The shape drawn before the word.
    enum Mark: Equatable, Sendable {
        case dot, dotInRing, halfDot, lock, ring, triangle, question, eye
    }

    /// What a click on the pill does.
    enum Toggle: Equatable, Sendable {
        case activate, deactivate
    }

    init(_ states: [ActivationState]) {
        let onCount = states.count(where: \.isActive)
        if onCount > 0, onCount < states.count {
            self = .partlyActive(on: onCount, of: states.count)
            return
        }
        // All on or all off: Fontwell's own states first, then the ones it can't change.
        let priority: [ActivationState] = [.activeByFontwell, .activeTemporarily, .protectedSystem, .activeExternally, .conflict, .inactive, .unsupported, .unavailable]
        self = switch priority.first(where: states.contains) ?? .inactive {
        case .activeByFontwell: .active
        case .activeTemporarily: .activeUntilQuit
        case .protectedSystem: .system
        case .activeExternally: .installed
        case .conflict: .conflict
        case .inactive: .off
        case .unsupported: .previewOnly
        case .unavailable: .missing
        }
    }

    /// Whether other apps can use the font now (all of it, or some styles).
    var isOn: Bool {
        switch self {
        case .active, .activeUntilQuit, .partlyActive, .installed, .system: true
        case .off, .conflict, .missing, .previewOnly: false
        }
    }

    /// On, but not Fontwell's to turn off.
    var isLocked: Bool { self == .installed || self == .system }

    var title: String {
        switch self {
        case .active: String(localized: "Active")
        case .activeUntilQuit: String(localized: "Active until quit")
        case .partlyActive(let on, let total): String(localized: "\(on) of \(total) active")
        case .installed: String(localized: "Installed")
        case .system: String(localized: "System")
        case .off: String(localized: "Off")
        case .conflict: String(localized: "Name conflict")
        case .missing: String(localized: "Missing")
        case .previewOnly: String(localized: "Preview only")
        }
    }

    /// One sentence for the tooltip and VoiceOver.
    var detail: String {
        switch self {
        case .active: ActivationState.activeByFontwell.detail
        case .activeUntilQuit: ActivationState.activeTemporarily.detail
        case .partlyActive(let on, let total): String(localized: "\(on) of its \(total) styles are active.")
        case .installed: ActivationState.activeExternally.detail
        case .system: ActivationState.protectedSystem.detail
        case .off: ActivationState.inactive.detail
        case .conflict: ActivationState.conflict.detail
        case .missing: ActivationState.unavailable.detail
        case .previewOnly: ActivationState.unsupported.detail
        }
    }

    var mark: Mark {
        switch self {
        case .active: .dot
        case .activeUntilQuit: .dotInRing
        case .partlyActive: .halfDot
        case .installed, .system: .lock
        case .off: .ring
        case .conflict: .triangle
        case .missing: .question
        case .previewOnly: .eye
        }
    }

    /// What a click does for faces in these states: activate while any of them is off and can
    /// be turned on, otherwise deactivate the ones Fontwell turned on. Nil when there is
    /// nothing Fontwell can change (System, Installed, Preview only, Missing).
    static func toggle(for states: [ActivationState]) -> Toggle? {
        if states.contains(where: { $0 == .inactive || $0 == .conflict }) { return .activate }
        if states.contains(where: { $0 == .activeByFontwell || $0 == .activeTemporarily }) { return .deactivate }
        return nil
    }
}

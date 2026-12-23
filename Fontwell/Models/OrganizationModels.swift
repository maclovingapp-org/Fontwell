import Foundation

// MARK: - Tags

/// A user tag. Tags nest through `parentID`; assigning a face to a tag never copies it.
struct Tag: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var name: String
    var parentID: UUID?
    var sortIndex: Int
    var colorName: String?

    init(id: UUID = UUID(), name: String, parentID: UUID? = nil, sortIndex: Int = 0, colorName: String? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.sortIndex = sortIndex
        self.colorName = colorName
    }
}

// MARK: - Libraries & sets

/// Runtime health of a portable library.
enum LibraryStatus: String, Codable, Sendable, Hashable {
    case ready
    case readOnly
    case offline
    case missing
    case conflicts
    case syncing
    case damaged

    var title: String {
        switch self {
        case .ready: String(localized: "Up to date")
        case .readOnly: String(localized: "Read-only")
        case .offline: String(localized: "Offline")
        case .missing: String(localized: "Missing")
        case .conflicts: String(localized: "Sync conflicts")
        case .syncing: String(localized: "Syncing")
        case .damaged: String(localized: "Needs repair")
        }
    }

    var symbolName: String {
        switch self {
        case .ready: "checkmark.icloud"
        case .readOnly: "lock"
        case .offline: "icloud.slash"
        case .missing: "questionmark.folder"
        case .conflicts: "exclamationmark.arrow.triangle.2.circlepath"
        case .syncing: "arrow.triangle.2.circlepath"
        case .damaged: "bandage"
        }
    }
}

/// A portable library opened in Fontwell.
struct FontLibrary: Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var url: URL
    var status: LibraryStatus
    var isShared: Bool
    var syncProvider: String?
    var fontCount: Int
    var conflictCount: Int
    var sets: [FontSet]
    var lastSynced: Date?
}

/// A nested set of faces inside a library. Members are portable references so a set can include
/// fonts copied into the library as well as fonts that live elsewhere on the Mac.
struct FontSet: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var libraryID: UUID
    var name: String
    var parentID: UUID?
    var sortIndex: Int
    var members: [FaceReference]
    var modifiedAt: Date
    var modifiedBy: String?

    init(id: UUID = UUID(), libraryID: UUID, name: String, parentID: UUID? = nil, sortIndex: Int = 0, members: [FaceReference] = [], modifiedAt: Date = Date(), modifiedBy: String? = nil) {
        self.id = id
        self.libraryID = libraryID
        self.name = name
        self.parentID = parentID
        self.sortIndex = sortIndex
        self.members = members
        self.modifiedAt = modifiedAt
        self.modifiedBy = modifiedBy
    }
}

// MARK: - Folders

/// A referenced folder. Files are indexed in place and never copied or deleted.
struct ReferencedFolder: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var name: String
    var path: String
    var bookmark: Data?
    var sortIndex: Int
    var status: FolderStatus
    var lastScan: Date?

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

enum FolderStatus: String, Codable, Sendable, Hashable {
    case ready, scanning, offline, permissionDenied, missing

    var title: String {
        switch self {
        case .ready: String(localized: "Watching for changes")
        case .scanning: String(localized: "Scanning")
        case .offline: String(localized: "Volume offline")
        case .permissionDenied: String(localized: "Permission needed")
        case .missing: String(localized: "Folder missing")
        }
    }

    var symbolName: String {
        switch self {
        case .ready: "folder"
        case .scanning: "arrow.clockwise"
        case .offline: "externaldrive.badge.xmark"
        case .permissionDenied: "lock.trianglebadge.exclamationmark"
        case .missing: "questionmark.folder"
        }
    }
}

// MARK: - App Sets

/// A collection of fonts tied to an application. Fonts are claimed while the app runs.
struct AppSet: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var name: String
    var bundleIdentifier: String
    var appName: String
    var appPath: String?
    var members: [FaceReference]
    var isEnabled: Bool
    var sortIndex: Int
    var lastResult: String?
    var lastActivated: Date?

    init(id: UUID = UUID(), name: String, bundleIdentifier: String, appName: String, appPath: String? = nil, members: [FaceReference] = [], isEnabled: Bool = true, sortIndex: Int = 0) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.appPath = appPath
        self.members = members
        self.isEnabled = isEnabled
        self.sortIndex = sortIndex
    }
}

// MARK: - Preview presets

struct PreviewPreset: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var name: String
    var text: String
    var isBuiltIn: Bool

    /// The three samples on the browser bar, in order: Sentence, Alphabet and Capitals.
    static var sentence: PreviewPreset { builtIns[1] }
    static var alphabet: PreviewPreset { builtIns[2] }
    static var capitals: PreviewPreset { builtIns[3] }
    /// What fonts show when no text is set: the Sentence sample.
    static var defaultText: String { sentence.text }

    static let builtIns: [PreviewPreset] = [
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000001")!, name: String(localized: "Family Name"), text: "", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000002")!, name: String(localized: "Pangram"), text: "Sphinx of black quartz, judge my vow.", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000003")!, name: String(localized: "Alphabet"), text: "AaBbCcDdEeFfGgHhIiJjKkLlMmNnOoPpQqRrSsTtUuVvWwXxYyZz", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000004")!, name: String(localized: "Uppercase"), text: "ABCDEFGHIJKLMNOPQRSTUVWXYZ", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000005")!, name: String(localized: "Lowercase"), text: "abcdefghijklmnopqrstuvwxyz", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000006")!, name: String(localized: "Numbers"), text: "0123456789 ½ ¾ 1st 2nd $4.20 €9,99 +12%", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000007")!, name: String(localized: "Symbols"), text: "&@#%*()[]{}<>/\\|!?¿¡§¶†‡•…–—«»“”‘’", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000008")!, name: String(localized: "Multilingual"), text: "Façade · Straße · Ελληνικά · Кириллица · עברית · العربية · हिन्दी · 日本語 · 한국어", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-000000000009")!, name: String(localized: "UI Copy"), text: "Save changes · Cancel · Settings · 3 new messages", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-00000000000A")!, name: String(localized: "Editorial Headline"), text: "The Quiet Revolution of Well-Set Type", isBuiltIn: true),
        .init(id: UUID(uuidString: "5F0E0000-0000-4000-8000-00000000000B")!, name: String(localized: "Paragraph"), text: "Typography is the craft of endowing human language with a durable visual form. Good type disappears into the reading, letting rhythm, contrast and spacing carry the meaning without calling attention to themselves.", isBuiltIn: true),
    ]
}

// MARK: - Issues & jobs

/// A user-facing, actionable problem. Always states what happened, what was affected, what
/// Fontwell did, and the next safe action.
struct ActionableIssue: Identifiable, Hashable, Sendable {
    enum Severity: String, Sendable { case info, warning, error }

    var id = UUID()
    var severity: Severity
    var title: String
    var detail: String
    var affected: [String] = []
    var whatFontwellDid: String?
    var nextAction: String?
    var date = Date()
}

/// Progress of a long-running background job (indexing, import, sync, download).
struct JobProgress: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case indexing, importing, syncing, downloading, activating, scanning }
    var id: UUID
    var kind: Kind
    var title: String
    var completed: Int
    var total: Int
    var isCancellable: Bool
    var detail: String?

    var fraction: Double { total > 0 ? min(1, Double(completed) / Double(total)) : 0 }
}

/// The outcome of a batch operation. Partial success is reported precisely.
struct BatchResult: Sendable, Hashable, Identifiable {
    struct Item: Sendable, Hashable {
        var name: String
        var reason: String
    }
    var id = UUID()
    var title: String
    var succeeded: [String] = []
    var skipped: [Item] = []
    var failed: [Item] = []

    var isCompleteSuccess: Bool { failed.isEmpty && skipped.isEmpty }
    var summary: String {
        var parts: [String] = []
        if !succeeded.isEmpty { parts.append(String(localized: "\(succeeded.count) succeeded")) }
        if !skipped.isEmpty { parts.append(String(localized: "\(skipped.count) skipped")) }
        if !failed.isEmpty { parts.append(String(localized: "\(failed.count) failed")) }
        return parts.isEmpty ? String(localized: "Nothing to do") : parts.joined(separator: ", ")
    }
}

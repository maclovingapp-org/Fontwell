import Foundation

/// Portable library package format (`.fontwelllibrary`). See README › Portable library format.
///
/// ```
/// Name.fontwelllibrary/
///   Library.json                  manifest (format id, schema version, id, name)
///   Fonts/<Family>/<file>         copied font binaries
///   Records/Fonts/<uuid>.json     one record per font file (portable metadata, tags)
///   Records/Sets/<uuid>.json      one record per set (nested via parentID)
///   Trash/<timestamp>-<uuid>/     recoverable deletions (binary + record)
///   README.txt
/// ```
///
/// Every entity is its own small JSON file so that two people editing different fonts or sets
/// through Dropbox, Google Drive, Box, iCloud Drive or a network share never touch the same
/// file. Sync-service conflict copies are detected and surfaced; they are never overwritten.
enum LibraryFormat {
    static let formatIdentifier = "app.fontwell.library"
    static let schemaVersion = 1
    static let packageExtension = "fontwelllibrary"
    static let manifestName = "Library.json"
    static let fontsDirectory = "Fonts"
    static let fontRecordsDirectory = "Records/Fonts"
    static let setRecordsDirectory = "Records/Sets"
    static let trashDirectory = "Trash"

    /// Whether a record's path stays inside its library. Records arrive through shared folders, so
    /// a path such as `../../Documents/x` must never reach a move or delete.
    static func isSafeRelativePath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !components.isEmpty && !path.contains("\0") && !components.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    static var deviceName: String { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }
}

struct LibraryManifest: Codable, Sendable, Hashable {
    var format = LibraryFormat.formatIdentifier
    var schemaVersion = LibraryFormat.schemaVersion
    var id: UUID
    var name: String
    var createdAt: Date
    var createdBy: String?
    var modifiedAt: Date
}

struct LibraryFaceInfo: Codable, Sendable, Hashable {
    var faceIndex: Int
    var postScriptName: String
    var familyName: String
    var styleName: String
    var version: String?
}

struct LibraryFontRecord: Codable, Sendable, Hashable, Identifiable {
    var id: UUID
    /// Path relative to the package root, always using `/`.
    var relativePath: String
    var sha256: String
    var size: Int64
    var format: String
    var originalFileName: String
    var addedAt: Date
    var addedBy: String?
    var faces: [LibraryFaceInfo]
    /// Tag paths such as `Brand/Primary`.
    var tags: [String]
    var modifiedAt: Date
    var modifiedBy: String?
}

/// A conflict copy created by a sync service next to an original record.
struct LibraryConflict: Identifiable, Sendable, Hashable {
    enum Kind: String, Sendable { case font, set, manifest }
    var id: String { conflictURL.path }
    var kind: Kind
    var recordID: UUID?
    var originalURL: URL
    var conflictURL: URL
    var originalSummary: String
    var conflictSummary: String
    var originalModified: Date?
    var conflictModified: Date?
}

enum ConflictChoice: Sendable {
    case keepOriginal
    case keepConflict
    /// For sets: union of members. For fonts: union of tags.
    case merge
}

/// The in-memory contents of an opened library.
struct LibraryContents: Sendable {
    var manifest: LibraryManifest
    var url: URL
    var fonts: [LibraryFontRecord]
    var sets: [FontSet]
    var conflicts: [LibraryConflict]
    var trash: [LibraryTrashItem]
    var isReadOnly: Bool
    var missingBinaries: [UUID]
    var orphanFiles: [String]
    var syncProvider: String?

    var status: LibraryStatus {
        if !conflicts.isEmpty { return .conflicts }
        if isReadOnly { return .readOnly }
        if !missingBinaries.isEmpty { return .syncing }
        return .ready
    }
}

struct LibraryTrashItem: Identifiable, Sendable, Hashable {
    var id: String { folderName }
    var folderName: String
    var record: LibraryFontRecord
    var deletedAt: Date
}

/// Detects conflict copies produced by common file-sync services.
enum ConflictCopyDetector {
    /// Returns the UUID of the original record if `fileName` is a conflict copy of one.
    static func originalID(forConflictFileName fileName: String) -> UUID? {
        guard fileName.hasSuffix(".json") else { return nil }
        let stem = String(fileName.dropLast(5))
        if UUID(uuidString: stem) != nil { return nil }
        // Leading UUID followed by a provider-specific suffix:
        //   Dropbox: "<uuid> (Jane's conflicted copy 2026-01-02).json"
        //   Google Drive / Box: "<uuid> (1).json", "<uuid> (Conflict).json"
        //   iCloud Drive: "<uuid> 2.json"
        //   Generic: "<uuid>-conflict-*.json", "<uuid>.sync-conflict-*.json" (Syncthing)
        let prefix = String(stem.prefix(36))
        guard let id = UUID(uuidString: prefix) else { return nil }
        let rest = stem.dropFirst(36).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }
        return id
    }

    static func syncProvider(for url: URL) -> String? {
        let path = url.path
        if path.contains("/Library/CloudStorage/Dropbox") || path.contains("/Dropbox/") { return "Dropbox" }
        if path.contains("/Library/CloudStorage/GoogleDrive") || path.contains("/Google Drive/") { return "Google Drive" }
        if path.contains("/Library/CloudStorage/Box") || path.contains("/Box/") { return "Box" }
        if path.contains("/Library/CloudStorage/OneDrive") || path.contains("/OneDrive") { return "OneDrive" }
        if path.contains("/Library/Mobile Documents/") { return "iCloud Drive" }
        if let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsRemovableKey, .volumeIsEjectableKey]) {
            if values.volumeIsLocal == false { return String(localized: "Network share") }
            if values.volumeIsRemovable == true || values.volumeIsEjectable == true { return String(localized: "External drive") }
        }
        return nil
    }
}

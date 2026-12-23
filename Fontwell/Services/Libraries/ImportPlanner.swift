import Foundation

/// How to treat an incoming font whose PostScript name already exists in the destination with a
/// different binary.
enum CollisionPolicy: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Keep both versions side by side (default; never discards a different version).
    case keepBoth
    /// Replace the existing copy only when the incoming version is newer; otherwise keep both.
    case replaceOlder
    /// Skip the incoming file.
    case skip

    var id: String { rawValue }
    var title: String {
        switch self {
        case .keepBoth: String(localized: "Keep both versions")
        case .replaceOlder: String(localized: "Replace older versions")
        case .skip: String(localized: "Skip the incoming font")
        }
    }
}

struct ImportOptions: Sendable, Hashable {
    var destinationLibrary: UUID?
    var destinationSet: UUID?
    var createSetsFromFolders = true
    var skipExactDuplicates = true
    var collisionPolicy: CollisionPolicy = .keepBoth
    var activateAfterImport = false
}

/// An inspected candidate file ready for planning.
struct ImportCandidate: Sendable, Hashable {
    var sourceURL: URL
    /// Relative folder path inside the dropped folder (for set creation), e.g. `Brand/Headlines`.
    var folderPath: String?
    var rootFolderName: String?
    var format: FontFormat
    var sha256: String?
    var size: Int64
    var faces: [LibraryFaceInfo]
    var issue: FontFileIssue?
}

/// The decision for one candidate.
enum ImportDisposition: Sendable, Hashable {
    case add
    case skipExactDuplicate(existing: String)
    case skipDuplicateInBatch
    case newerVersion(existing: String, existingVersion: String?)
    case olderVersion(existing: String, existingVersion: String?)
    case sameNameDifferentBinary(existing: String)
    case replace(recordID: UUID, existingVersion: String?)
    case skipCollision(existing: String)
    case rejected(String)

    var isAccepted: Bool {
        switch self {
        case .add, .newerVersion, .olderVersion, .sameNameDifferentBinary, .replace: true
        default: false
        }
    }

    var summary: String {
        switch self {
        case .add: String(localized: "New")
        case .skipExactDuplicate: String(localized: "Exact duplicate — skipped")
        case .skipDuplicateInBatch: String(localized: "Duplicate in this import — skipped")
        case .newerVersion(_, let v): String(localized: "Newer than the library copy (\(v ?? "unknown")) — both kept")
        case .olderVersion(_, let v): String(localized: "Older than the library copy (\(v ?? "unknown")) — both kept")
        case .sameNameDifferentBinary: String(localized: "Same name, different file — both kept")
        case .replace(_, let v): String(localized: "Replaces older version \(v ?? "")")
        case .skipCollision: String(localized: "Name already in library — skipped by policy")
        case .rejected(let reason): reason
        }
    }
}

struct PlannedImport: Sendable, Hashable {
    var candidate: ImportCandidate
    var disposition: ImportDisposition
}

/// Pure duplicate/version analysis. Uses PostScript name, face index, file hash, version and
/// format. A different version is never silently discarded.
enum ImportPlanner {
    static func plan(_ candidates: [ImportCandidate], existing: [LibraryFontRecord], options: ImportOptions) -> [PlannedImport] {
        var byHash: [String: LibraryFontRecord] = [:]
        var byPostScript: [String: [LibraryFontRecord]] = [:]
        for record in existing {
            byHash[record.sha256] = record
            for face in record.faces { byPostScript[face.postScriptName, default: []].append(record) }
        }
        var seenInBatch = Set<String>()
        return candidates.map { candidate in
            PlannedImport(candidate: candidate, disposition: disposition(for: candidate, byHash: byHash, byPostScript: byPostScript, seen: &seenInBatch, options: options))
        }
    }

    private static func disposition(for candidate: ImportCandidate, byHash: [String: LibraryFontRecord], byPostScript: [String: [LibraryFontRecord]], seen: inout Set<String>, options: ImportOptions) -> ImportDisposition {
        if let issue = candidate.issue { return .rejected(issue.message) }
        if candidate.faces.isEmpty { return .rejected(FontFileIssue.noFaces.message) }
        guard let hash = candidate.sha256 else { return .rejected(FontFileIssue.unreadable.message) }
        if !seen.insert(hash).inserted { return .skipDuplicateInBatch }
        if let existing = byHash[hash] {
            return options.skipExactDuplicates ? .skipExactDuplicate(existing: existing.originalFileName) : .add
        }
        for face in candidate.faces {
            guard let matches = byPostScript[face.postScriptName], let match = matches.first else { continue }
            let existingVersion = match.faces.first { $0.postScriptName == face.postScriptName }?.version
            let comparison = compareVersions(face.version, existingVersion)
            switch options.collisionPolicy {
            case .skip:
                return .skipCollision(existing: match.originalFileName)
            case .replaceOlder where comparison == .orderedDescending:
                return .replace(recordID: match.id, existingVersion: existingVersion)
            case .keepBoth, .replaceOlder:
                switch comparison {
                case .orderedDescending: return .newerVersion(existing: match.originalFileName, existingVersion: existingVersion)
                case .orderedAscending: return .olderVersion(existing: match.originalFileName, existingVersion: existingVersion)
                case .orderedSame: return .sameNameDifferentBinary(existing: match.originalFileName)
                }
            }
        }
        return .add
    }

    /// Compares font version strings numerically ("Version 2.010" > "1.9").
    static func compareVersions(_ a: String?, _ b: String?) -> ComparisonResult {
        let va = FontInspector.versionNumber(a.map(FontInspector.cleanVersion))
        let vb = FontInspector.versionNumber(b.map(FontInspector.cleanVersion))
        switch (va, vb) {
        case let (x?, y?):
            if abs(x - y) < 0.00001 { return .orderedSame }
            return x > y ? .orderedDescending : .orderedAscending
        default:
            return .orderedSame
        }
    }
}

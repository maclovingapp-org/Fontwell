import Foundation

/// An immutable, thread-safe view of the catalog used for searching, filtering and sorting off
/// the main actor. Rebuilt in the background whenever the catalog changes.
final class CatalogSnapshot: Sendable {
    let version: Int
    let faces: [FontFace]
    let indexByID: [UUID: Int]
    /// Normalized search text per face (same order as `faces`).
    let haystacks: [String]
    let duplicateStates: [DuplicateState]
    let indexesByPostScriptName: [String: [Int]]
    let issueFiles: [FontFile]

    init(version: Int, faces: [FontFace], issueFiles: [FontFile]) {
        self.version = version
        self.faces = faces
        self.issueFiles = issueFiles
        var indexByID: [UUID: Int] = [:]
        indexByID.reserveCapacity(faces.count)
        var haystacks: [String] = []
        haystacks.reserveCapacity(faces.count)
        var byPS: [String: [Int]] = [:]
        for (index, face) in faces.enumerated() {
            indexByID[face.id] = index
            byPS[face.postScriptName, default: []].append(index)
            let parts = [face.familyName, face.styleName, face.postScriptName, face.fullName, face.designer ?? "", face.manufacturer ?? ""]
            haystacks.append(SearchQuery.normalize(parts.joined(separator: "\u{1F}")))
        }
        self.indexByID = indexByID
        self.haystacks = haystacks
        self.indexesByPostScriptName = byPS
        self.duplicateStates = Self.computeDuplicates(faces: faces, byPS: byPS)
    }

    static let empty = CatalogSnapshot(version: 0, faces: [], issueFiles: [])

    func face(_ id: UUID) -> FontFace? { indexByID[id].map { faces[$0] } }

    /// Duplicate analysis by PostScript name, fingerprint and version. A different version is
    /// never treated as a duplicate to discard.
    static func computeDuplicates(faces: [FontFace], byPS: [String: [Int]]) -> [DuplicateState] {
        var states = [DuplicateState](repeating: .unique, count: faces.count)
        for (_, indexes) in byPS where indexes.count > 1 {
            for index in indexes {
                let face = faces[index]
                var state = DuplicateState.unique
                for other in indexes where other != index {
                    let candidate = faces[other]
                    if let a = face.fingerprint, let b = candidate.fingerprint, a == b {
                        state = .exactDuplicate
                        break
                    }
                    if face.version != candidate.version {
                        state = .otherVersion
                    } else if state == .unique {
                        state = .nameCollision
                    }
                }
                states[index] = state
            }
        }
        return states
    }

    /// Resolves portable references against the snapshot: exact fingerprint first, then name.
    func resolve(_ references: [FaceReference]) -> [Int] {
        var result: [Int] = []
        var seen = Set<Int>()
        for reference in references {
            guard let candidates = indexesByPostScriptName[reference.postScriptName] else { continue }
            let exact = candidates.filter { faces[$0].fingerprint != nil && faces[$0].fingerprint == reference.fingerprint }
            let chosen = exact.isEmpty ? candidates : exact
            for index in chosen where seen.insert(index).inserted { result.append(index) }
        }
        return result
    }
}

/// Organization data needed for filtering, captured as a value snapshot.
struct OrganizationSnapshot: Sendable {
    var tags: [UUID: Tag] = [:]
    var tagAssignments: [FaceKey: Set<UUID>] = [:]
    var favorites: [FaceKey: Date] = [:]
    var usage: [FaceKey: CatalogDatabase.Usage] = [:]
    var categoryOverrides: [FaceKey: FontCategory] = [:]
    var sets: [UUID: FontSet] = [:]
    var libraryNames: [UUID: String] = [:]
    var smartFilters: [UUID: SmartFilter] = [:]
    var appSets: [UUID: AppSet] = [:]
    var folders: [UUID: ReferencedFolder] = [:]
    var googlePopularity: [String: Int] = [:]

    func descendants(ofTag id: UUID) -> Set<UUID> {
        var result: Set<UUID> = [id]
        var frontier = [id]
        while let next = frontier.popLast() {
            for tag in tags.values where tag.parentID == next && !result.contains(tag.id) {
                result.insert(tag.id)
                frontier.append(tag.id)
            }
        }
        return result
    }

    func descendants(ofSet id: UUID) -> [FontSet] {
        var result: [FontSet] = []
        var frontier = [id]
        var seen: Set<UUID> = []
        while let next = frontier.popLast() {
            guard seen.insert(next).inserted, let set = sets[next] else { continue }
            result.append(set)
            frontier += sets.values.filter { $0.parentID == next }.map(\.id)
        }
        return result
    }

    func tagPath(_ id: UUID) -> String {
        var names: [String] = []
        var cursor: UUID? = id
        var guardCount = 0
        while let current = cursor, let tag = tags[current], guardCount < 32 {
            names.insert(tag.name, at: 0)
            cursor = tag.parentID
            guardCount += 1
        }
        return names.joined(separator: "/")
    }

    func category(for face: FontFace) -> FontCategory {
        categoryOverrides[face.metadataKey] ?? face.category
    }
}

/// Activation facts needed to compute a face's state without touching Core Text.
struct ActivationSnapshot: Sendable, Equatable {
    /// Paths registered by Fontwell, mapped to whether every claim is temporary.
    var ownedPaths: [String: Bool] = [:]
    /// Paths of every font currently available to apps.
    var availablePaths: Set<String> = []
    /// PostScript names currently available to apps.
    var availablePostScriptNames: Set<String> = []
    var unavailablePaths: Set<String> = []

    func state(for face: FontFace) -> ActivationState {
        if face.format.isWebFont { return .unsupported }
        if face.location == .system { return .protectedSystem }
        let path = face.fileURL.path
        if unavailablePaths.contains(path) { return .unavailable }
        if let temporaryOnly = ownedPaths[path] { return temporaryOnly ? .activeTemporarily : .activeByFontwell }
        if face.location == .computer || face.location == .user { return .activeExternally }
        if availablePaths.contains(path) { return .activeExternally }
        if availablePostScriptNames.contains(face.postScriptName) { return .conflict }
        return .inactive
    }
}

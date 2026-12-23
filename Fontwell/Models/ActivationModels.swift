import Foundation

/// Who holds a claim on an activated font file. Activation is reference-counted by owner so
/// manual, temporary, App Set and missing-font activations never deactivate each other.
enum ClaimOwner: Hashable, Codable, Sendable, CustomStringConvertible {
    /// Activated by the user; kept until the user deactivates it.
    case manual
    /// Activated temporarily; always released when Fontwell quits.
    case temporary
    /// Held while the given App Set's application is running.
    case appSet(UUID)
    /// Held for a missing-font request from an application/document.
    case missingFont(app: String, document: String)

    var description: String {
        switch self {
        case .manual: "manual"
        case .temporary: "temporary"
        case .appSet(let id): "appSet:\(id.uuidString)"
        case .missingFont(let app, let document): "missing:\(app):\(document)"
        }
    }

    var isAutomatic: Bool {
        switch self {
        case .missingFont: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .manual: String(localized: "Activated manually")
        case .temporary: String(localized: "Temporary activation")
        case .appSet: String(localized: "App Set")
        case .missingFont(let app, _): String(localized: "Auto-activated for \(app)")
        }
    }
}

/// A persisted record of a file Fontwell registered and the owners that still need it.
struct ActivationRecord: Codable, Sendable, Hashable {
    var path: String
    var postScriptNames: [String]
    var owners: Set<ClaimOwner>
    var registeredAt: Date
}

/// The on-disk journal used for crash recovery. Written atomically after every change.
struct ActivationJournal: Codable, Sendable {
    var schemaVersion = 1
    /// Process identifier of the Fontwell instance that last wrote the journal.
    var pid: Int32
    var cleanShutdown: Bool
    var records: [String: ActivationRecord] = [:]
}

/// The result of activating or deactivating a batch of faces.
struct ActivationOutcome: Sendable, Hashable {
    enum Status: Sendable, Hashable {
        case activated
        case alreadyActive
        case deactivated
        case stillClaimed(by: [String])
        case skipped(String)
        case failed(String)
    }
    var name: String
    var path: String?
    var status: Status

    var isSuccess: Bool {
        switch status {
        case .activated, .alreadyActive, .deactivated, .stillClaimed: true
        case .skipped, .failed: false
        }
    }
}

// MARK: - Missing fonts

/// A font an application or document asked for. Names are normalized, never collapsed.
struct MissingFontRequest: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var postScriptName: String?
    var familyName: String?
    var styleName: String?
    var sourceApp: String
    var document: String?

    var displayName: String {
        if let postScriptName, !postScriptName.isEmpty { return postScriptName }
        return [familyName, styleName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// How confidently a catalog face satisfies a missing-font request.
enum MatchQuality: Int, Codable, Sendable, Comparable {
    /// Same PostScript name.
    case exactPostScript = 3
    /// Same family and style name.
    case exactFamilyStyle = 2
    /// Same family, different style — only ever offered as an explicitly labeled alternative.
    case alternative = 1

    static func < (lhs: MatchQuality, rhs: MatchQuality) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .exactPostScript: String(localized: "Exact match")
        case .exactFamilyStyle: String(localized: "Family & style match")
        case .alternative: String(localized: "Alternative (not exact)")
        }
    }
}

struct MissingFontCandidate: Hashable, Sendable, Identifiable {
    var faceID: UUID
    var quality: MatchQuality
    var name: String
    var source: String
    var version: String?
    var canActivate: Bool
    var reason: String?
    var id: UUID { faceID }
}

/// Resolution state of one requested font inside the Missing Fonts sheet.
struct MissingFontResolution: Identifiable, Hashable, Sendable {
    enum State: Hashable, Sendable {
        case alreadyAvailable
        case uniqueExact
        case ambiguous
        case alternativesOnly
        case notFound
    }
    var request: MissingFontRequest
    var candidates: [MissingFontCandidate]
    var state: State
    var chosen: UUID?
    var ignored = false
    var remember = false
    var id: UUID { request.id }
}

/// A remembered mapping for a document/app pair, created by the user in the Missing Fonts sheet.
struct RememberedMapping: Codable, Hashable, Sendable {
    var app: String
    var document: String?
    var requestedName: String
    var reference: FaceReference
}

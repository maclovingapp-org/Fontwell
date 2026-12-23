import Foundation

/// Matches missing-font requests against the catalog.
///
/// Ranking: exact PostScript name first, then exact family + style, then explicitly labeled
/// alternatives (same family, different style). A merely similar font is never selected
/// automatically; alternatives are shown but never pre-chosen.
enum MissingFontResolver {
    static func normalize(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "  ", with: " ")
    }

    /// Normalizes a style name for comparison without collapsing distinct styles: only case,
    /// whitespace and the empty/"Regular" equivalence are normalized.
    static func normalizeStyle(_ style: String?) -> String {
        let value = normalize(style ?? "")
        return value.isEmpty ? "regular" : value
    }

    static func resolve(
        _ requests: [MissingFontRequest],
        catalog: CatalogSnapshot,
        activation: ActivationSnapshot,
        remembered: [RememberedMapping] = [],
        locationPreference: (FontLocation) -> Int = defaultPreference
    ) -> [MissingFontResolution] {
        var byFamily: [String: [Int]] = [:]
        var byPostScriptLower: [String: [Int]] = [:]
        for (index, face) in catalog.faces.enumerated() {
            byFamily[normalize(face.familyName), default: []].append(index)
            byPostScriptLower[face.postScriptName.lowercased(), default: []].append(index)
        }

        return deduplicated(requests).map { request in
            if let ps = request.postScriptName, activation.availablePostScriptNames.contains(ps) {
                return MissingFontResolution(request: request, candidates: [], state: .alreadyAvailable, chosen: nil)
            }
            var candidates: [MissingFontCandidate] = []
            var seenFaces = Set<UUID>()

            func add(_ index: Int, _ quality: MatchQuality) {
                let face = catalog.faces[index]
                guard seenFaces.insert(face.id).inserted else { return }
                let state = activation.state(for: face)
                let reason: String? = !face.format.canActivate ? String(localized: "Web font — preview only") : (state == .unavailable ? String(localized: "File unavailable") : (face.location == .adobe ? String(localized: "Turn on in Creative Cloud") : nil))
                candidates.append(MissingFontCandidate(
                    faceID: face.id,
                    quality: quality,
                    name: face.fullName,
                    source: sourceDescription(face),
                    version: face.version,
                    canActivate: reason == nil,
                    reason: reason
                ))
            }

            // Remembered mappings for this app/document come first.
            let requestedName = request.displayName
            if let mapping = remembered.first(where: { $0.app == request.sourceApp && ($0.document == nil || $0.document == request.document) && $0.requestedName == requestedName }) {
                for index in catalog.resolve([mapping.reference]) { add(index, .exactPostScript) }
            }
            if let ps = request.postScriptName {
                for index in byPostScriptLower[ps.lowercased()] ?? [] where catalog.faces[index].postScriptName == ps || catalog.faces[index].postScriptName.lowercased() == ps.lowercased() {
                    add(index, .exactPostScript)
                }
            }
            if let family = request.familyName {
                let familyMatches = byFamily[normalize(family)] ?? []
                let wantedStyle = normalizeStyle(request.styleName)
                let requestHasStyle = request.styleName != nil || request.postScriptName != nil
                for index in familyMatches {
                    let face = catalog.faces[index]
                    if normalizeStyle(face.styleName) == wantedStyle || (!requestHasStyle && request.postScriptName == nil) {
                        add(index, .exactFamilyStyle)
                    }
                }
                for index in familyMatches { add(index, .alternative) }
            } else if let ps = request.postScriptName, candidates.isEmpty {
                // Derive a family from "Family-Style" PostScript names only to offer labeled alternatives.
                let familyGuess = normalize(String(ps.split(separator: "-").first ?? Substring(ps)))
                for (key, indexes) in byFamily where key.replacingOccurrences(of: " ", with: "") == familyGuess.replacingOccurrences(of: " ", with: "") {
                    for index in indexes { add(index, .alternative) }
                }
            }

            candidates.sort {
                if $0.quality != $1.quality { return $0.quality > $1.quality }
                if $0.canActivate != $1.canActivate { return $0.canActivate }
                let a = catalog.face($0.faceID).map { locationPreference($0.location) } ?? 99
                let b = catalog.face($1.faceID).map { locationPreference($0.location) } ?? 99
                if a != b { return a < b }
                return ImportPlanner.compareVersions($0.version, $1.version) == .orderedDescending
            }

            let exact = candidates.filter { $0.quality >= .exactFamilyStyle && $0.canActivate }
            let state: MissingFontResolution.State
            var chosen: UUID?
            if exact.isEmpty {
                state = candidates.isEmpty ? .notFound : .alternativesOnly
            } else {
                // Distinct binaries among exact matches decide ambiguity; identical copies are one choice.
                let fingerprints = Set(exact.map { catalog.face($0.faceID)?.fingerprint ?? $0.faceID.uuidString })
                let familyOnlyRequest = request.postScriptName == nil && request.styleName == nil
                if fingerprints.count == 1 || familyOnlyRequest && Set(exact.compactMap { catalog.face($0.faceID)?.location }).count == 1 {
                    state = .uniqueExact
                } else {
                    state = .ambiguous
                }
                chosen = exact.first?.faceID
            }
            return MissingFontResolution(request: request, candidates: candidates, state: state, chosen: chosen)
        }
    }

    /// Removes duplicate requests (same PostScript name, or same family/style).
    static func deduplicated(_ requests: [MissingFontRequest]) -> [MissingFontRequest] {
        var seen = Set<String>()
        return requests.filter { request in
            let key = request.postScriptName.map { "ps:\($0)" } ?? "fs:\(normalize(request.familyName ?? ""))|\(normalizeStyle(request.styleName))"
            return seen.insert(key).inserted
        }
    }

    static func defaultPreference(_ location: FontLocation) -> Int {
        switch location {
        case .library: 0
        case .folder: 1
        case .google: 2
        case .user, .computer: 3
        case .adobe: 4
        case .iconCollection: 5
        case .external: 6
        case .system: 7
        }
    }

    static func sourceDescription(_ face: FontFace) -> String {
        switch face.location {
        case .library, .folder: face.fileURL.deletingLastPathComponent().lastPathComponent
        default: face.location.displayName
        }
    }

    /// In Silent Mode only unique exact matches are activated; everything else needs the user.
    static func silentActivations(_ resolutions: [MissingFontResolution]) -> (activate: [UUID], needsAttention: [MissingFontResolution]) {
        var activate: [UUID] = []
        var attention: [MissingFontResolution] = []
        for resolution in resolutions {
            switch resolution.state {
            case .alreadyAvailable: continue
            case .uniqueExact: if let chosen = resolution.chosen { activate.append(chosen) }
            case .ambiguous, .alternativesOnly, .notFound: attention.append(resolution)
            }
        }
        return (activate, attention)
    }
}

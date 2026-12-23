import Foundation

/// A file to activate or deactivate, with the facts needed to decide eligibility.
struct ActivationTarget: Sendable, Hashable {
    var path: String
    var postScriptNames: [String]
    var displayName: String
    var format: FontFormat
    var location: FontLocation

    var url: URL { URL(fileURLWithPath: path) }
}

/// Summary of crash recovery performed at launch.
struct RecoveryReport: Sendable, Equatable {
    var previousSessionCrashed = false
    var restored: [String] = []
    var released: [String] = []
    var dropped: [String] = []
}

/// Registers and unregisters fonts with Core Text on behalf of explicit owners.
///
/// Rules enforced here:
/// - Fontwell only unregisters files it registered itself (tracked in the journal).
/// - System fonts, installed fonts and fonts registered by other processes are never unregistered.
/// - A file stays registered while any owner (manual, temporary, App Set, missing-font) holds a claim.
/// - Temporary claims never survive Fontwell: they are released at quit and on the next launch
///   after a crash.
/// - The journal is written atomically after every mutation so an abnormal termination can be
///   reconciled on the next launch.
actor FontActivationService {
    private(set) var journal: ActivationJournal
    let journalURL: URL
    let registrar: FontRegistrar
    private let fileManager = FileManager.default

    init(journalURL: URL, registrar: FontRegistrar = CoreTextRegistrar()) {
        self.journalURL = journalURL
        self.registrar = registrar
        if let loaded = try? AtomicFile.read(ActivationJournal.self, from: journalURL, recoverFromBackup: true) {
            journal = loaded
        } else {
            journal = ActivationJournal(pid: ProcessInfo.processInfo.processIdentifier, cleanShutdown: true)
        }
    }

    private func persist() {
        do {
            try AtomicFile.write(journal, to: journalURL, keepBackup: true)
        } catch {
            Log.activation.error("Failed to write activation journal: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Queries

    func records() -> [String: ActivationRecord] { journal.records }

    func owners(of path: String) -> Set<ClaimOwner> { journal.records[path]?.owners ?? [] }

    func paths(ownedBy owner: ClaimOwner) -> [String] {
        journal.records.values.filter { $0.owners.contains(owner) }.map(\.path)
    }

    func snapshot(unavailablePaths: Set<String> = []) -> ActivationSnapshot {
        var owned: [String: Bool] = [:]
        for (path, record) in journal.records where !record.owners.isEmpty {
            owned[path] = record.owners.allSatisfy { $0 == .temporary }
        }
        return ActivationSnapshot(
            ownedPaths: owned,
            availablePaths: registrar.availableFontPaths(),
            availablePostScriptNames: registrar.availablePostScriptNames(),
            unavailablePaths: unavailablePaths
        )
    }

    // MARK: Activate

    func activate(_ targets: [ActivationTarget], owner: ClaimOwner) -> [ActivationOutcome] {
        var outcomes: [ActivationOutcome] = []
        var available: Set<String>? = nil
        for target in targets {
            let outcome = activateOne(target, owner: owner, availableNames: &available)
            outcomes.append(outcome)
        }
        persist()
        let succeeded = outcomes.filter(\.isSuccess).count
        Log.activation.info("Activate (\(owner.description, privacy: .public)): \(succeeded)/\(targets.count) succeeded")
        DiagnosticsJournal.shared.record("activation", "activate \(owner) \(succeeded)/\(targets.count)")
        return outcomes
    }

    private func activateOne(_ target: ActivationTarget, owner: ClaimOwner, availableNames: inout Set<String>?) -> ActivationOutcome {
        let name = target.displayName
        guard target.format.canActivate else {
            return ActivationOutcome(name: name, path: target.path, status: .skipped(String(localized: "Web fonts can be previewed but can't be activated system-wide.")))
        }
        switch target.location {
        case .system:
            return ActivationOutcome(name: name, path: target.path, status: .alreadyActive)
        case .computer, .user:
            return ActivationOutcome(name: name, path: target.path, status: .alreadyActive)
        case .adobe:
            return ActivationOutcome(name: name, path: target.path, status: .skipped(String(localized: "Adobe Fonts are activated by Creative Cloud. Turn the font on in the Creative Cloud app.")))
        default:
            break
        }
        guard fileManager.fileExists(atPath: target.path) else {
            return ActivationOutcome(name: name, path: target.path, status: .failed(String(localized: "The font file is missing or its volume is offline.")))
        }
        guard fileManager.isReadableFile(atPath: target.path) else {
            return ActivationOutcome(name: name, path: target.path, status: .failed(String(localized: "Fontwell doesn't have permission to read this file.")))
        }

        if var record = journal.records[target.path] {
            let wasEmpty = record.owners.isEmpty
            record.owners.insert(owner)
            if !registrar.isRegistered(target.url) {
                // Registration was lost (for example after logging out). Register again.
                switch registrar.register(target.url) {
                case .success, .alreadyRegistered: break
                case .notRegistered, .failure:
                    journal.records[target.path] = nil
                    return ActivationOutcome(name: name, path: target.path, status: .failed(String(localized: "macOS refused to activate the font.")))
                }
            }
            journal.records[target.path] = record
            return ActivationOutcome(name: name, path: target.path, status: wasEmpty ? .activated : .alreadyActive)
        }

        if registrar.isRegistered(target.url) {
            // Registered by another app. It's usable; Fontwell does not take ownership.
            return ActivationOutcome(name: name, path: target.path, status: .alreadyActive)
        }

        // Collision detection: never shadow a different file that already provides the name.
        if availableNames == nil { availableNames = registrar.availablePostScriptNames() }
        for postScriptName in target.postScriptNames where availableNames?.contains(postScriptName) == true {
            if let activeURL = registrar.activeURL(forPostScriptName: postScriptName), activeURL.canonicalFileURL.path != URL(fileURLWithPath: target.path).canonicalFileURL.path {
                let provider = activeURL.deletingPathExtension().lastPathComponent
                return ActivationOutcome(name: name, path: target.path, status: .skipped(String(localized: "“\(postScriptName)” is already provided by another active font (\(provider)). Deactivate that font first to avoid a conflict.")))
            }
        }

        switch registrar.register(target.url) {
        case .success:
            journal.records[target.path] = ActivationRecord(path: target.path, postScriptNames: target.postScriptNames, owners: [owner], registeredAt: Date())
            availableNames?.formUnion(target.postScriptNames)
            return ActivationOutcome(name: name, path: target.path, status: .activated)
        case .alreadyRegistered:
            return ActivationOutcome(name: name, path: target.path, status: .alreadyActive)
        case .notRegistered:
            return ActivationOutcome(name: name, path: target.path, status: .failed(String(localized: "macOS refused to activate the font.")))
        case .failure(_, let message):
            return ActivationOutcome(name: name, path: target.path, status: .failed(message))
        }
    }

    // MARK: Deactivate

    /// Removes claims. With `owners == nil`, removes the user-controlled claims (manual and
    /// temporary). With `force`, removes every claim Fontwell holds on the file.
    func deactivate(_ targets: [ActivationTarget], owners: Set<ClaimOwner>? = nil, force: Bool = false) -> [ActivationOutcome] {
        var outcomes: [ActivationOutcome] = []
        for target in targets {
            outcomes.append(deactivateOne(path: target.path, name: target.displayName, location: target.location, removing: owners, force: force))
        }
        persist()
        DiagnosticsJournal.shared.record("activation", "deactivate \(outcomes.filter(\.isSuccess).count)/\(targets.count)")
        return outcomes
    }

    /// Releases every claim held by `owner` (for example when an App Set's app quits).
    func release(owner: ClaimOwner) -> [ActivationOutcome] {
        let paths = paths(ownedBy: owner)
        let outcomes = paths.map { path in
            deactivateOne(path: path, name: URL(fileURLWithPath: path).lastPathComponent, location: nil, removing: [owner], force: false)
        }
        persist()
        return outcomes
    }

    /// Releases all claims matching a predicate.
    func release(where predicate: @Sendable (ClaimOwner) -> Bool) -> [ActivationOutcome] {
        var outcomes: [ActivationOutcome] = []
        for (path, record) in journal.records {
            let matching = record.owners.filter(predicate)
            guard !matching.isEmpty else { continue }
            outcomes.append(deactivateOne(path: path, name: URL(fileURLWithPath: path).lastPathComponent, location: nil, removing: matching, force: false))
        }
        persist()
        return outcomes
    }

    private func deactivateOne(path: String, name: String, location: FontLocation?, removing owners: Set<ClaimOwner>?, force: Bool) -> ActivationOutcome {
        guard var record = journal.records[path] else {
            if location == .system {
                return ActivationOutcome(name: name, path: path, status: .skipped(String(localized: "macOS system fonts are protected and are never deactivated.")))
            }
            if location == .computer || location == .user {
                return ActivationOutcome(name: name, path: path, status: .skipped(String(localized: "Installed in a Fonts folder. Remove it with Font Book if you want to uninstall it.")))
            }
            if registrar.isRegistered(URL(fileURLWithPath: path)) {
                return ActivationOutcome(name: name, path: path, status: .skipped(String(localized: "Activated by another app. Fontwell only deactivates fonts it activated.")))
            }
            return ActivationOutcome(name: name, path: path, status: .skipped(String(localized: "Not active.")))
        }
        let previous = record.owners
        if force {
            record.owners.removeAll()
        } else if let owners {
            record.owners.subtract(owners)
        } else {
            record.owners.remove(.manual)
            record.owners.remove(.temporary)
        }
        if !record.owners.isEmpty {
            journal.records[path] = record
            let holders = record.owners.map(\.title).sorted()
            return ActivationOutcome(name: name, path: path, status: .stillClaimed(by: holders))
        }
        switch registrar.unregister(URL(fileURLWithPath: path)) {
        case .success, .notRegistered:
            journal.records[path] = nil
            return ActivationOutcome(name: name, path: path, status: .deactivated)
        case .alreadyRegistered:
            journal.records[path] = nil
            return ActivationOutcome(name: name, path: path, status: .deactivated)
        case .failure(_, let message):
            record.owners = previous
            journal.records[path] = record
            return ActivationOutcome(name: name, path: path, status: .failed(message))
        }
    }

    // MARK: Lifecycle

    /// Reconciles the journal with reality at launch. Temporary claims from a previous session are
    /// always released; lost registrations for surviving claims are restored.
    func recoverOnLaunch(restoreManual: Bool, releaseAutomatic: Bool) -> RecoveryReport {
        var report = RecoveryReport()
        report.previousSessionCrashed = !journal.cleanShutdown && !journal.records.isEmpty
        // Re-key records by canonical path so they match the catalog even if a path was recorded
        // through a symlink (e.g. /tmp vs /private/tmp).
        var canonical: [String: ActivationRecord] = [:]
        for (path, record) in journal.records {
            let key = URL(fileURLWithPath: path).canonicalFileURL.path
            var updated = record
            updated.path = key
            if let existing = canonical[key] { updated.owners.formUnion(existing.owners) }
            canonical[key] = updated
        }
        journal.records = canonical
        for (path, var record) in journal.records {
            let url = URL(fileURLWithPath: path)
            let registered = registrar.isRegistered(url)
            guard fileManager.fileExists(atPath: path) else {
                if registered { _ = registrar.unregister(url) }
                journal.records[path] = nil
                report.dropped.append(path)
                continue
            }
            record.owners.remove(.temporary)
            if releaseAutomatic { record.owners = record.owners.filter { !$0.isAutomatic } }
            if !restoreManual { record.owners.remove(.manual) }
            if record.owners.isEmpty {
                if registered { _ = registrar.unregister(url) }
                journal.records[path] = nil
                report.released.append(path)
            } else if !registered {
                switch registrar.register(url) {
                case .success, .alreadyRegistered:
                    journal.records[path] = record
                    report.restored.append(path)
                case .notRegistered, .failure:
                    journal.records[path] = nil
                    report.dropped.append(path)
                }
            } else {
                journal.records[path] = record
            }
        }
        journal.pid = ProcessInfo.processInfo.processIdentifier
        journal.cleanShutdown = false
        persist()
        if report.previousSessionCrashed {
            Log.activation.notice("Recovered activation state after an unexpected quit: \(report.released.count) released, \(report.restored.count) restored")
        }
        return report
    }

    /// Called when Fontwell quits. Temporary claims are always released.
    func shutdown(releaseManual: Bool, releaseAutomatic: Bool, releaseAppSets: Bool) -> [ActivationOutcome] {
        let outcomes = release { owner in
            switch owner {
            case .temporary: true
            case .manual: releaseManual
            case .missingFont: releaseAutomatic
            case .appSet: releaseAppSets
            }
        }
        journal.cleanShutdown = true
        persist()
        return outcomes
    }

    /// Removes every claim and unregisters every file Fontwell registered (used by tests and the
    /// "Deactivate All Fontwell Activations" command).
    func releaseEverything() -> [ActivationOutcome] {
        release { _ in true }
    }
}

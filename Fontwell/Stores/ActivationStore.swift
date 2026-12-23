import AppKit
import CoreText
import Foundation
import Observation

/// Main-actor façade over `FontActivationService`: turns face selections into activation
/// targets, publishes an `ActivationSnapshot` for state display, drives App Sets, and reports
/// precise batch results.
@MainActor
@Observable
final class ActivationStore {
    private(set) var snapshot = ActivationSnapshot() { didSet { revision &+= 1 } }
    private(set) var revision = 0
    private(set) var appSetRuntime: [UUID: AppSetRuntime] = [:]
    private(set) var lastRecovery: RecoveryReport?

    struct AppSetRuntime: Equatable {
        var isAppRunning: Bool
        var isClaimed: Bool
        var lastEvent: Date?
    }

    @ObservationIgnored let service: FontActivationService
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var workspace: WorkspaceMonitoring?
    @ObservationIgnored private var claimedAppSets: Set<UUID> = []
    @ObservationIgnored private var fontChangeObserver: NSObjectProtocol?

    init(service: FontActivationService) {
        self.service = service
    }

    func state(for face: FontFace) -> ActivationState { snapshot.state(for: face) }

    // MARK: Lifecycle

    func recover() async {
        let defaults = UserDefaults.fontwell
        lastRecovery = await service.recoverOnLaunch(
            restoreManual: defaults.bool(SettingsKey.restoreManualActivations, default: true) && !defaults.bool(SettingsKey.deactivateManualOnQuit, default: false),
            releaseAutomatic: defaults.bool(SettingsKey.deactivateAutoOnQuit, default: true)
        )
        if let report = lastRecovery, report.previousSessionCrashed {
            model?.jobs.report(ActionableIssue(
                severity: .info,
                title: String(localized: "Recovered after an unexpected quit"),
                detail: String(localized: "Fontwell didn't quit normally last time."),
                affected: report.released.map { URL(fileURLWithPath: $0).lastPathComponent },
                whatFontwellDid: String(localized: "Removed \(report.released.count) temporary or automatic activations and restored \(report.restored.count) manual ones."),
                nextAction: nil
            ))
        }
        startObservingFontChanges()
        await refresh()
    }

    /// Releases activations at quit without depending on the main actor (the termination path
    /// can run inside a main-queue job, where awaiting main-actor work would deadlock). Waits at
    /// most `timeout` seconds; the journal makes any leftover temporary claims recoverable on the
    /// next launch.
    func shutdownSynchronously(timeout: TimeInterval = 5) {
        let defaults = UserDefaults.fontwell
        workspace?.stopObserving()
        let service = self.service
        let releaseManual = defaults.bool(SettingsKey.deactivateManualOnQuit, default: false)
        let releaseAutomatic = defaults.bool(SettingsKey.deactivateAutoOnQuit, default: true)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            _ = await service.shutdown(releaseManual: releaseManual, releaseAutomatic: releaseAutomatic, releaseAppSets: false)
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            Log.activation.error("Quit cleanup timed out; remaining temporary activations will be released on next launch")
        }
    }

    func shutdown() async {
        let defaults = UserDefaults.fontwell
        workspace?.stopObserving()
        _ = await service.shutdown(
            releaseManual: defaults.bool(SettingsKey.deactivateManualOnQuit, default: false),
            releaseAutomatic: defaults.bool(SettingsKey.deactivateAutoOnQuit, default: true),
            releaseAppSets: false
        )
    }

    private func startObservingFontChanges() {
        // Core Text posts this on the local center when the set of registered fonts changes.
        fontChangeObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name(kCTFontManagerRegisteredFontsChangedNotification as String), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
    }

    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    func refresh() async {
        let unavailable = Set(model?.catalog.files.values.filter { $0.issue == .missing || $0.issue == .permissionDenied }.map(\.url.path) ?? [])
        let fresh = await service.snapshot(unavailablePaths: unavailable)
        // Refreshes run on every app switch; an unchanged snapshot must not redraw every card
        // or re-run the query.
        if fresh != snapshot { snapshot = fresh }
    }

    // MARK: Targets

    /// Groups faces into per-file targets. Registration works per file, so activating one face of
    /// a collection activates the file's other faces too (reported in the result).
    func targets(for faces: [FontFace], entireFamily: Bool) -> [ActivationTarget] {
        var all = faces
        if entireFamily, let catalog = model?.catalog {
            var seen = Set(faces.map(\.id))
            for face in faces {
                for member in catalog.familyMembers(of: face) where seen.insert(member.id).inserted { all.append(member) }
            }
        }
        var byPath: [String: ActivationTarget] = [:]
        var order: [String] = []
        for face in all {
            let path = face.fileURL.path
            if var existing = byPath[path] {
                if !existing.postScriptNames.contains(face.postScriptName) { existing.postScriptNames.append(face.postScriptName) }
                byPath[path] = existing
            } else {
                let fileFaces = model?.catalog.faces(forFile: face.fileID) ?? [face]
                byPath[path] = ActivationTarget(path: path, postScriptNames: Array(Set(fileFaces.map(\.postScriptName) + [face.postScriptName])), displayName: face.fullName, format: face.format, location: face.location)
                order.append(path)
            }
        }
        return order.compactMap { byPath[$0] }
    }

    // MARK: Actions

    @discardableResult
    func activate(_ faces: [FontFace], temporary: Bool = false, owner: ClaimOwner? = nil, entireFamily: Bool? = nil, presentResult: Bool = true) async -> BatchResult {
        let family = entireFamily ?? UserDefaults.fontwell.bool(SettingsKey.activateEntireFamily, default: false)
        let targets = targets(for: faces, entireFamily: family)
        let claim = owner ?? (temporary ? .temporary : .manual)
        let jobID = targets.count > 20 ? model?.jobs.begin(.activating, title: String(localized: "Activating \(targets.count) fonts")) : nil
        let outcomes = await service.activate(targets, owner: claim)
        if let jobID { model?.jobs.end(jobID) }
        model?.organization.recordUse(faces.map(\.metadataKey))
        await refresh()
        let title = temporary ? String(localized: "Activate Temporarily") : String(localized: "Activate")
        let result = Self.batchResult(title: title, outcomes: outcomes)
        announce(result, verb: temporary ? String(localized: "Activated until quit") : String(localized: "Activated"), presentResult: presentResult)
        return result
    }

    @discardableResult
    func deactivate(_ faces: [FontFace], force: Bool = false, presentResult: Bool = true) async -> BatchResult {
        let targets = targets(for: faces, entireFamily: false)
        let outcomes = await service.deactivate(targets, owners: nil, force: force)
        await refresh()
        let result = Self.batchResult(title: String(localized: "Deactivate"), outcomes: outcomes)
        announce(result, verb: String(localized: "Deactivated"), presentResult: presentResult)
        return result
    }

    func deactivateAllFontwellActivations() async -> BatchResult {
        let outcomes = await service.releaseEverything()
        await refresh()
        let result = Self.batchResult(title: String(localized: "Deactivate All"), outcomes: outcomes)
        announce(result, verb: String(localized: "Deactivated"), presentResult: true)
        return result
    }

    private func announce(_ result: BatchResult, verb: String, presentResult: Bool) {
        guard let jobs = model?.jobs else { return }
        if result.isCompleteSuccess {
            if !result.succeeded.isEmpty { jobs.showToast("\(verb): \(result.succeeded.count == 1 ? result.succeeded[0] : String(localized: "\(result.succeeded.count) fonts"))") }
        } else if presentResult {
            jobs.presentedResult = result
        } else {
            jobs.report(ActionableIssue(severity: result.failed.isEmpty ? .info : .warning, title: result.title, detail: result.summary, affected: (result.failed + result.skipped).map { "\($0.name): \($0.reason)" }))
        }
    }

    nonisolated static func batchResult(title: String, outcomes: [ActivationOutcome]) -> BatchResult {
        var result = BatchResult(title: title)
        for outcome in outcomes {
            switch outcome.status {
            case .activated, .deactivated:
                result.succeeded.append(outcome.name)
            case .alreadyActive:
                result.skipped.append(.init(name: outcome.name, reason: String(localized: "Already active")))
            case .stillClaimed(let holders):
                result.skipped.append(.init(name: outcome.name, reason: String(localized: "Still in use by: \(holders.joined(separator: ", "))")))
            case .skipped(let reason):
                result.skipped.append(.init(name: outcome.name, reason: reason))
            case .failed(let reason):
                result.failed.append(.init(name: outcome.name, reason: reason))
            }
        }
        return result
    }

    // MARK: App Sets

    func startAppSetMonitoring(using monitor: WorkspaceMonitoring = NSWorkspaceMonitor()) {
        workspace = monitor
        monitor.startObserving { [weak self] in
            Task { await self?.reconcileAppSets() }
        }
        Task { await reconcileAppSets() }
    }

    /// Reconciles App Set claims with the apps that are actually running.
    func reconcileAppSets() async {
        guard let model, let workspace else { return }
        let running = workspace.runningBundleIdentifiers
        let appSets = model.organization.appSets
        let plan = AppSetReconciler.plan(running: running, appSets: appSets, claimed: claimedAppSets)
        for id in plan.activate {
            guard let appSet = appSets.first(where: { $0.id == id }) else { continue }
            let faces = model.resolve(appSet.members)
            let targets = targets(for: faces, entireFamily: false)
            let outcomes = await service.activate(targets, owner: .appSet(id))
            claimedAppSets.insert(id)
            let result = Self.batchResult(title: appSet.name, outcomes: outcomes)
            let missing = appSet.members.count - faces.count
            var summary = result.summary
            if missing > 0 { summary += String(localized: ", \(missing) not found in the catalog") }
            model.organization.recordAppSetResult(id, result: String(localized: "\(appSet.appName) opened — \(summary)"))
            if !result.failed.isEmpty {
                model.jobs.report(ActionableIssue(severity: .warning, title: String(localized: "App Set “\(appSet.name)” partly activated"), detail: summary, affected: result.failed.map { "\($0.name): \($0.reason)" }, whatFontwellDid: String(localized: "Activated the fonts that could be activated."), nextAction: String(localized: "Open the App Set to review its fonts.")))
            }
        }
        for id in plan.release {
            let outcomes = await service.release(owner: .appSet(id))
            claimedAppSets.remove(id)
            if let appSet = appSets.first(where: { $0.id == id }) {
                let released = outcomes.filter { if case .deactivated = $0.status { true } else { false } }.count
                let kept = outcomes.count - released
                model.organization.recordAppSetResult(id, result: String(localized: "\(appSet.appName) quit — released \(released), kept \(kept) still in use elsewhere"))
            }
        }
        // Release claims for App Sets that were deleted.
        let known = Set(appSets.map(\.id))
        for id in claimedAppSets where !known.contains(id) {
            _ = await service.release(owner: .appSet(id))
            claimedAppSets.remove(id)
        }
        var runtime: [UUID: AppSetRuntime] = [:]
        for appSet in appSets {
            runtime[appSet.id] = AppSetRuntime(isAppRunning: running.contains(appSet.bundleIdentifier), isClaimed: claimedAppSets.contains(appSet.id), lastEvent: appSet.lastActivated)
        }
        appSetRuntime = runtime
        await refresh()
    }

    /// Claims recovered from a previous session for App Sets are adopted so they are released
    /// correctly when the app quits.
    func adoptRecoveredAppSetClaims() async {
        let records = await service.records()
        for record in records.values {
            for owner in record.owners {
                if case .appSet(let id) = owner { claimedAppSets.insert(id) }
            }
        }
    }
}

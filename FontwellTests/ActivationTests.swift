import CoreText
import Foundation
import Testing
@testable import Fontwell

@Suite("Activation engine")
struct ActivationTests {
    struct Harness {
        let directory: URL
        let registrar = FakeRegistrar()
        let service: FontActivationService
        let fontA: URL
        let fontB: URL

        init() throws {
            directory = try Fixtures.temporaryDirectory("activation")
            fontA = directory.appendingPathComponent("A.ttf")
            fontB = directory.appendingPathComponent("B.ttf")
            try Data("font".utf8).write(to: fontA)
            try Data("font".utf8).write(to: fontB)
            service = FontActivationService(journalURL: directory.appendingPathComponent("journal.json"), registrar: registrar)
        }

        func target(_ url: URL, ps: String, location: FontLocation = .folder(UUID()), format: FontFormat = .openTypeCFF) -> ActivationTarget {
            ActivationTarget(path: url.path, postScriptNames: [ps], displayName: ps, format: format, location: location)
        }
    }

    @Test func referenceCountedClaimsDoNotDeactivateEachOther() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        let appSet = UUID()
        let target = h.target(h.fontA, ps: "A-Regular")
        #expect(await h.service.activate([target], owner: .manual).first?.status == .activated)
        #expect(await h.service.activate([target], owner: .appSet(appSet)).first?.status == .alreadyActive)
        #expect(h.registrar.registered.contains(h.fontA.path))

        // Releasing the App Set leaves the manual claim in place.
        _ = await h.service.release(owner: .appSet(appSet))
        #expect(h.registrar.registered.contains(h.fontA.path))

        // User deactivation removes the manual claim and unregisters.
        let outcome = await h.service.deactivate([target]).first
        #expect(outcome?.status == .deactivated)
        #expect(!h.registrar.registered.contains(h.fontA.path))
    }

    @Test func userDeactivateReportsRemainingClaims() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        let target = h.target(h.fontA, ps: "A")
        _ = await h.service.activate([target], owner: .manual)
        _ = await h.service.activate([target], owner: .missingFont(app: "Word", document: "doc.docx"))
        let outcome = await h.service.deactivate([target]).first
        guard case .stillClaimed(let holders) = outcome?.status else { Issue.record("expected stillClaimed"); return }
        #expect(holders.count == 1)
        #expect(h.registrar.registered.contains(h.fontA.path))
        #expect(await h.service.deactivate([target], force: true).first?.status == .deactivated)
    }

    @Test func neverUnregistersFontsItDidNotRegister() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        h.registrar.externallyRegistered.insert(h.fontB.path)
        let external = h.target(h.fontB, ps: "B")
        #expect(await h.service.activate([external], owner: .manual).first?.status == .alreadyActive)
        let outcome = await h.service.deactivate([external]).first
        guard case .skipped = outcome?.status else { Issue.record("expected skip"); return }
        #expect(h.registrar.unregisterCalls.isEmpty)

        let system = ActivationTarget(path: "/System/Library/Fonts/Helvetica.ttc", postScriptNames: ["Helvetica"], displayName: "Helvetica", format: .collection, location: .system)
        guard case .skipped = await h.service.deactivate([system]).first?.status else { Issue.record("system must be skipped"); return }
        #expect(h.registrar.unregisterCalls.isEmpty)
    }

    @Test func refusesWebFontsAdobeAndConflicts() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        guard case .skipped = await h.service.activate([h.target(h.fontA, ps: "W", format: .woff2)], owner: .manual).first?.status else { Issue.record("web font"); return }
        guard case .skipped = await h.service.activate([h.target(h.fontA, ps: "Ad", location: .adobe)], owner: .manual).first?.status else { Issue.record("adobe"); return }
        h.registrar.activeNames["Clash-Regular"] = "/Library/Fonts/Other.otf"
        guard case .skipped(let reason) = await h.service.activate([h.target(h.fontA, ps: "Clash-Regular")], owner: .manual).first?.status else { Issue.record("conflict"); return }
        #expect(reason.contains("Clash-Regular"))
        #expect(h.registrar.registered.isEmpty)
        let missing = h.target(h.directory.appendingPathComponent("missing.ttf"), ps: "M")
        guard case .failed = await h.service.activate([missing], owner: .manual).first?.status else { Issue.record("missing"); return }
    }

    @Test func partialBatchResultsArePrecise() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        h.registrar.failNextRegistration = true
        let outcomes = await h.service.activate([h.target(h.fontA, ps: "A"), h.target(h.fontB, ps: "B")], owner: .manual)
        let result = ActivationStore.batchResult(title: "Activate", outcomes: outcomes)
        #expect(result.failed.count == 1)
        #expect(result.succeeded.count == 1)
        #expect(!result.isCompleteSuccess)
        #expect(result.summary.contains("1 succeeded"))
    }

    @Test func temporaryActivationsAreReleasedAtQuitAndAfterCrash() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        _ = await h.service.activate([h.target(h.fontA, ps: "A")], owner: .temporary)
        _ = await h.service.activate([h.target(h.fontB, ps: "B")], owner: .manual)
        _ = await h.service.shutdown(releaseManual: false, releaseAutomatic: true, releaseAppSets: false)
        #expect(!h.registrar.registered.contains(h.fontA.path))
        #expect(h.registrar.registered.contains(h.fontB.path))
        #expect(await h.service.journal.cleanShutdown)

        // Simulate a crash: temporary claim exists, journal not cleanly closed.
        _ = await h.service.recoverOnLaunch(restoreManual: true, releaseAutomatic: true)
        _ = await h.service.activate([h.target(h.fontA, ps: "A")], owner: .temporary)
        let relaunched = FontActivationService(journalURL: h.directory.appendingPathComponent("journal.json"), registrar: h.registrar)
        let report = await relaunched.recoverOnLaunch(restoreManual: true, releaseAutomatic: true)
        #expect(report.previousSessionCrashed)
        #expect(report.released.contains(h.fontA.path))
        #expect(!h.registrar.registered.contains(h.fontA.path))
        #expect(h.registrar.registered.contains(h.fontB.path))
    }

    @Test func manualActivationsAreRestoredAfterLogout() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        _ = await h.service.activate([h.target(h.fontA, ps: "A")], owner: .manual)
        _ = await h.service.shutdown(releaseManual: false, releaseAutomatic: true, releaseAppSets: false)
        h.registrar.registered.removeAll() // logout clears session registrations
        let relaunched = FontActivationService(journalURL: h.directory.appendingPathComponent("journal.json"), registrar: h.registrar)
        let report = await relaunched.recoverOnLaunch(restoreManual: true, releaseAutomatic: true)
        #expect(report.restored == [h.fontA.path])
        #expect(h.registrar.registered.contains(h.fontA.path))
    }

    @Test func activationIsIdempotent() async throws {
        let h = try Harness()
        defer { Fixtures.remove(h.directory) }
        let target = h.target(h.fontA, ps: "A")
        _ = await h.service.activate([target], owner: .manual)
        _ = await h.service.activate([target], owner: .manual)
        #expect(await h.service.records().count == 1)
        _ = await h.service.deactivate([target])
        _ = await h.service.deactivate([target])
        #expect(await h.service.records().isEmpty)
    }

    /// Real Core Text registration with a disposable, uniquely named copy of a font. The test
    /// only ever unregisters the file it registered, and registers it for this process only, so
    /// no other app on the Mac sees it.
    @Test func realCoreTextActivationRoundTrip() async throws {
        let directory = try Fixtures.temporaryDirectory("coretext")
        defer { Fixtures.remove(directory) }
        let family = Fixtures.uniqueFamily("Live")
        let url = try Fixtures.makeFont(family: family, in: directory)
        let ps = Fixtures.postScriptName(family: family)
        let service = FontActivationService(journalURL: directory.appendingPathComponent("journal.json"), registrar: CoreTextRegistrar(scope: .process))
        let target = ActivationTarget(path: url.path, postScriptNames: [ps], displayName: family, format: .trueType, location: .folder(UUID()))

        #expect(!CoreTextRegistrar().availablePostScriptNames().contains(ps))
        #expect(await service.activate([target], owner: .temporary).first?.status == .activated)
        #expect(CTFontManagerGetScopeForURL(url as CFURL) == .process)
        #expect(CoreTextRegistrar().availablePostScriptNames().contains(ps))
        #expect(CoreTextRegistrar().activeURL(forPostScriptName: ps)?.standardizedFileURL.path == url.standardizedFileURL.path)
        let snapshot = await service.snapshot()
        #expect(snapshot.ownedPaths[url.path] == true)

        // Quit cleanup removes temporary activations.
        _ = await service.shutdown(releaseManual: false, releaseAutomatic: true, releaseAppSets: false)
        #expect(CTFontManagerGetScopeForURL(url as CFURL) == .none)
        #expect(!CoreTextRegistrar().availablePostScriptNames().contains(ps))
    }

    @Test func realCollisionIsDetected() async throws {
        let directory = try Fixtures.temporaryDirectory("collision")
        defer { Fixtures.remove(directory) }
        let family = Fixtures.uniqueFamily("Collide")
        let first = try Fixtures.makeFont(family: family, in: directory, fileName: "first.ttf")
        let second = try Fixtures.makeFont(family: family, in: directory, fileName: "second.ttf", base: Fixtures.baseFonts[1])
        let ps = Fixtures.postScriptName(family: family)
        let service = FontActivationService(journalURL: directory.appendingPathComponent("journal.json"), registrar: CoreTextRegistrar(scope: .process))
        let a = ActivationTarget(path: first.path, postScriptNames: [ps], displayName: "first", format: .trueType, location: .folder(UUID()))
        let b = ActivationTarget(path: second.path, postScriptNames: [ps], displayName: "second", format: .trueType, location: .folder(UUID()))
        #expect(await service.activate([a], owner: .manual).first?.status == .activated)
        guard case .skipped = await service.activate([b], owner: .manual).first?.status else {
            Issue.record("A second file with the same PostScript name must not be activated")
            _ = await service.releaseEverything()
            return
        }
        _ = await service.releaseEverything()
        #expect(CTFontManagerGetScopeForURL(first as CFURL) == .none)
        #expect(CTFontManagerGetScopeForURL(second as CFURL) == .none)
    }
}

@Suite("App Sets")
struct AppSetTests {
    @Test func planActivatesRunningAndReleasesQuitApps() {
        let figma = AppSet(name: "Figma", bundleIdentifier: "com.figma.Desktop", appName: "Figma")
        let word = AppSet(name: "Word", bundleIdentifier: "com.microsoft.Word", appName: "Word")
        var paused = AppSet(name: "Paused", bundleIdentifier: "com.apple.TextEdit", appName: "TextEdit")
        paused.isEnabled = false

        let launch = AppSetReconciler.plan(running: ["com.figma.Desktop", "com.apple.TextEdit"], appSets: [figma, word, paused], claimed: [])
        #expect(launch.activate == [figma.id])
        #expect(launch.release.isEmpty)

        let steady = AppSetReconciler.plan(running: ["com.figma.Desktop"], appSets: [figma, word], claimed: [figma.id])
        #expect(steady == AppSetReconciler.Plan())

        let quit = AppSetReconciler.plan(running: [], appSets: [figma, word], claimed: [figma.id])
        #expect(quit.release == [figma.id])

        // Pausing a claimed App Set releases it.
        let pausedPlan = AppSetReconciler.plan(running: ["com.apple.TextEdit"], appSets: [paused], claimed: [paused.id])
        #expect(pausedPlan.release == [paused.id])
    }

    @Test func appSetReleaseKeepsFontsClaimedElsewhere() async throws {
        let directory = try Fixtures.temporaryDirectory("appset")
        defer { Fixtures.remove(directory) }
        let registrar = FakeRegistrar()
        let service = FontActivationService(journalURL: directory.appendingPathComponent("j.json"), registrar: registrar)
        let url = directory.appendingPathComponent("shared.ttf")
        try Data("x".utf8).write(to: url)
        let target = ActivationTarget(path: url.path, postScriptNames: ["Shared"], displayName: "Shared", format: .trueType, location: .folder(UUID()))
        let figma = UUID(), sketch = UUID()
        _ = await service.activate([target], owner: .appSet(figma))
        _ = await service.activate([target], owner: .appSet(sketch))
        _ = await service.release(owner: .appSet(figma))
        #expect(registrar.registered.contains(url.path))
        _ = await service.release(owner: .appSet(sketch))
        #expect(!registrar.registered.contains(url.path))
    }

    /// Workspace-event driven reconciliation with a controllable fake monitor.
    @MainActor
    @Test func workspaceEventsDriveReconciliation() async {
        final class FakeMonitor: WorkspaceMonitoring {
            var runningBundleIdentifiers: Set<String> = []
            var handler: (@MainActor () -> Void)?
            func startObserving(_ handler: @escaping @MainActor () -> Void) { self.handler = handler }
            func stopObserving() { handler = nil }
        }
        let monitor = FakeMonitor()
        var claimed: Set<UUID> = []
        let appSet = AppSet(name: "Pages", bundleIdentifier: "com.apple.Pages", appName: "Pages")
        var log: [String] = []
        monitor.startObserving {
            let plan = AppSetReconciler.plan(running: monitor.runningBundleIdentifiers, appSets: [appSet], claimed: claimed)
            for id in plan.activate { claimed.insert(id); log.append("activate") }
            for id in plan.release { claimed.remove(id); log.append("release") }
        }
        monitor.runningBundleIdentifiers = ["com.apple.Pages"]
        monitor.handler?()
        monitor.runningBundleIdentifiers = ["com.apple.Pages", "com.apple.Keynote"]
        monitor.handler?()
        monitor.runningBundleIdentifiers = []
        monitor.handler?()
        #expect(log == ["activate", "release"])
    }
}

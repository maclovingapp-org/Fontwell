import AppKit
import Foundation

/// Pure reconciliation logic for App Sets, separated from `NSWorkspace` for testing.
enum AppSetReconciler {
    struct Plan: Equatable, Sendable {
        var activate: [UUID] = []
        var release: [UUID] = []
    }

    /// Given the bundle identifiers currently running, the App Sets, and which App Sets currently
    /// hold claims, decide which to activate and which to release. Multiple instances of the same
    /// app count once; an App Set is released only when no instance is left.
    static func plan(running: Set<String>, appSets: [AppSet], claimed: Set<UUID>) -> Plan {
        var plan = Plan()
        for appSet in appSets.sorted(by: { $0.sortIndex < $1.sortIndex }) {
            let isRunning = appSet.isEnabled && running.contains(appSet.bundleIdentifier)
            if isRunning && !claimed.contains(appSet.id) { plan.activate.append(appSet.id) }
            if !isRunning && claimed.contains(appSet.id) { plan.release.append(appSet.id) }
        }
        return plan
    }
}

/// Provides running applications and launch/termination events. The real implementation wraps
/// `NSWorkspace`; tests inject a fake.
@MainActor
protocol WorkspaceMonitoring: AnyObject {
    var runningBundleIdentifiers: Set<String> { get }
    func startObserving(_ handler: @escaping @MainActor () -> Void)
    func stopObserving()
}

@MainActor
final class NSWorkspaceMonitor: WorkspaceMonitoring {
    private var observers: [NSObjectProtocol] = []

    var runningBundleIdentifiers: Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    func startObserving(_ handler: @escaping @MainActor () -> Void) {
        stopObserving()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler() }
            })
        }
    }

    func stopObserving() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
    }
}

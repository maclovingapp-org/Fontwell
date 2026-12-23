import Foundation
import Observation

/// Tracks background jobs, recoverable issues and short confirmations. Recoverable background
/// problems are listed here instead of interrupting with modal alerts.
@MainActor
@Observable
final class JobCenter {
    private(set) var jobs: [JobProgress] = []
    private(set) var issues: [ActionableIssue] = []
    /// The most recent batch result, shown as a sheet when the user asked for the operation.
    var presentedResult: BatchResult?
    /// A short confirmation banner (e.g. "Activated 12 fonts").
    private(set) var toast: Toast?
    private var cancelHandlers: [UUID: @MainActor () -> Void] = [:]
    private var toastTask: Task<Void, Never>?

    struct Toast: Identifiable, Equatable {
        var id = UUID()
        var message: String
        var symbolName: String
        var isWarning = false
    }

    var isBusy: Bool { !jobs.isEmpty }
    var unreadIssueCount: Int { issues.count }

    @discardableResult
    func begin(_ kind: JobProgress.Kind, title: String, total: Int = 0, cancel: (@MainActor () -> Void)? = nil) -> UUID {
        let id = UUID()
        jobs.append(JobProgress(id: id, kind: kind, title: title, completed: 0, total: total, isCancellable: cancel != nil))
        if let cancel { cancelHandlers[id] = cancel }
        return id
    }

    func update(_ id: UUID, completed: Int, total: Int? = nil, detail: String? = nil) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].completed = completed
        if let total { jobs[index].total = total }
        if let detail { jobs[index].detail = detail }
    }

    func end(_ id: UUID) {
        jobs.removeAll { $0.id == id }
        cancelHandlers[id] = nil
    }

    func cancel(_ id: UUID) {
        cancelHandlers[id]?()
        end(id)
    }

    func report(_ issue: ActionableIssue) {
        // Collapse repeats of the same problem.
        issues.removeAll { $0.title == issue.title && $0.detail == issue.detail }
        issues.insert(issue, at: 0)
        if issues.count > 200 { issues.removeLast(issues.count - 200) }
        DiagnosticsJournal.shared.record("issue", "\(issue.severity.rawValue): \(issue.title)")
    }

    func dismiss(_ issue: ActionableIssue) {
        issues.removeAll { $0.id == issue.id }
    }

    func clearIssues() { issues.removeAll() }

    func showToast(_ message: String, symbol: String = "checkmark.circle.fill", warning: Bool = false) {
        toast = Toast(message: message, symbolName: symbol, isWarning: warning)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func dismissToast() { toast = nil }
}

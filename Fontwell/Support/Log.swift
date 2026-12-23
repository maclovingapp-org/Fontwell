import Foundation
import os

/// Structured, privacy-aware logging. Paths, font file names and document names must be logged
/// with `privacy: .private` (the default for interpolated strings) so they are redacted in normal logs.
enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "app.fontwell.Fontwell"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let catalog = Logger(subsystem: subsystem, category: "catalog")
    static let activation = Logger(subsystem: subsystem, category: "activation")
    static let library = Logger(subsystem: subsystem, category: "library")
    static let folders = Logger(subsystem: subsystem, category: "folders")
    static let integrations = Logger(subsystem: subsystem, category: "integrations")
    static let cloud = Logger(subsystem: subsystem, category: "cloud")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
    static let ui = Logger(subsystem: subsystem, category: "ui")

    /// Signposts for performance measurement in Instruments.
    static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
}

/// A small in-memory ring buffer of recent diagnostic events. It is included in a user-initiated
/// diagnostics export (with paths redacted unless the user opts in). Nothing is ever uploaded.
final class DiagnosticsJournal: @unchecked Sendable {
    static let shared = DiagnosticsJournal()

    struct Entry: Codable, Sendable {
        var date: Date
        var category: String
        var message: String
        var path: String?
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private let capacity = 2_000

    func record(_ category: String, _ message: String, path: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(Entry(date: Date(), category: category, message: message, path: path))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
    }

    func snapshot() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

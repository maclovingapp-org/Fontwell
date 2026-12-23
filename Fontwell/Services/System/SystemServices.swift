import AppKit
import Foundation
import ServiceManagement

/// Launch at login via the modern ServiceManagement API.
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: String(localized: "Fontwell opens when you log in.")
        case .requiresApproval: String(localized: "Waiting for approval in System Settings › General › Login Items.")
        case .notRegistered: String(localized: "Off")
        case .notFound: String(localized: "Unavailable for this copy of Fontwell. Move Fontwell to the Applications folder and try again.")
        @unknown default: String(localized: "Unknown")
        }
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    @MainActor
    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// User-initiated diagnostics export. Paths are redacted unless the user opts in. Nothing is
/// uploaded anywhere.
@MainActor
enum DiagnosticsExporter {
    struct Report: Codable {
        var generatedAt: Date
        var appVersion: String
        var build: String
        var macOS: String
        var catalog: [String: Int]
        var libraries: [LibraryInfo]
        var folders: [FolderInfo]
        var activation: [String: Int]
        var integrations: [IntegrationInfo]
        var issues: [String]
        var recentEvents: [DiagnosticsJournal.Entry]
        var settings: [String: String]
    }
    struct LibraryInfo: Codable { var name: String; var status: String; var fonts: Int; var conflicts: Int; var location: String }
    struct FolderInfo: Codable { var name: String; var status: String; var location: String }
    struct IntegrationInfo: Codable { var name: String; var installed: Bool; var enabled: Bool; var permission: String; var verification: String }

    static func makeReport(model: AppModel, includePaths: Bool) async -> Report {
        func redact(_ path: String) -> String {
            guard !includePaths else { return path }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            if path.hasPrefix(home) { return "~/…/" + URL(fileURLWithPath: path).lastPathComponent }
            return "…/" + URL(fileURLWithPath: path).lastPathComponent
        }
        let info = Bundle.main.infoDictionary ?? [:]
        let records = await model.activation.service.records()
        var owners: [String: Int] = [:]
        for record in records.values {
            for owner in record.owners {
                let key: String
                switch owner {
                case .manual: key = "manual"
                case .temporary: key = "temporary"
                case .appSet: key = "appSet"
                case .missingFont: key = "missingFont"
                }
                owners[key, default: 0] += 1
            }
        }
        owners["registeredFiles"] = records.count
        let settingsKeys = [SettingsKey.autoActivationEnabled, SettingsKey.autoActivationSilent, SettingsKey.activateEntireFamily, SettingsKey.deactivateAutoOnQuit, SettingsKey.deactivateManualOnQuit, SettingsKey.showMenuBarItem, SettingsKey.keepRunningInBackground, SettingsKey.googleAutoRefresh, SettingsKey.googleLoadPreviews]
        var settings: [String: String] = [:]
        for key in settingsKeys { settings[key] = UserDefaults.fontwell.object(forKey: key).map { "\($0)" } ?? "default" }
        return Report(
            generatedAt: Date(),
            appVersion: info["CFBundleShortVersionString"] as? String ?? "?",
            build: info["CFBundleVersion"] as? String ?? "?",
            macOS: ProcessInfo.processInfo.operatingSystemVersionString,
            catalog: ["faces": model.catalog.faces.count, "files": model.catalog.files.count, "filesWithIssues": model.catalog.issueFiles.count, "schema": await model.database.schemaVersion],
            libraries: model.libraries.libraries.map { LibraryInfo(name: $0.name, status: $0.status.rawValue, fonts: $0.fontCount, conflicts: $0.conflictCount, location: redact($0.url.path)) },
            folders: model.folders.folders.map { FolderInfo(name: $0.name, status: $0.status.rawValue, location: redact($0.path)) },
            activation: owners,
            integrations: model.integrations.descriptors.map { IntegrationInfo(name: $0.name, installed: model.integrations.installed[$0.id] != nil, enabled: model.integrations.isEnabled($0.id), permission: model.integrations.permissions[$0.id]?.rawValue ?? "n/a", verification: $0.verification.rawValue) },
            issues: model.jobs.issues.map { "\($0.severity.rawValue): \($0.title) — \($0.detail)" },
            recentEvents: DiagnosticsJournal.shared.snapshot().map { entry in
                var copy = entry
                if let path = entry.path { copy.path = redact(path) }
                return copy
            },
            settings: settings
        )
    }

    static func export(model: AppModel, includePaths: Bool, to url: URL) async throws {
        let report = await makeReport(model: model, includePaths: includePaths)
        try AtomicFile.write(report, to: url)
    }
}

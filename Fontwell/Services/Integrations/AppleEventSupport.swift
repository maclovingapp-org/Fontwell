import AppKit
import Carbon
import Foundation

/// Automation permission state for one target app, determined without prompting.
enum AutomationPermission: String, Sendable {
    case granted
    case denied
    case notDetermined
    case appNotRunning
    case unknown

    var title: String {
        switch self {
        case .granted: String(localized: "Allowed")
        case .denied: String(localized: "Denied")
        case .notDetermined: String(localized: "Not requested yet")
        case .appNotRunning: String(localized: "Open the app to check")
        case .unknown: String(localized: "Unknown")
        }
    }

    var symbolName: String {
        switch self {
        case .granted: "checkmark.shield"
        case .denied: "xmark.shield"
        case .notDetermined: "questionmark.circle"
        case .appNotRunning: "moon.zzz"
        case .unknown: "questionmark.circle"
        }
    }
}

enum AutomationPermissions {
    /// Checks (and optionally requests) permission to send Apple Events to `bundleIdentifier`.
    /// Requesting is only done in response to an explicit user action in Settings.
    static func check(_ bundleIdentifier: String, askIfNeeded: Bool = false) -> AutomationPermission {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first != nil else { return .appNotRunning }
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleIdentifier)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, askIfNeeded)
        switch Int(status) {
        case Int(noErr): return .granted
        case -1743: return .denied            // errAEEventNotPermitted
        case -1744: return .notDetermined     // errAEEventWouldRequireUserConsent
        case -600: return .appNotRunning      // procNotFound
        default: return .unknown
        }
    }

    /// Opens System Settings › Privacy & Security › Automation.
    @MainActor
    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum AppleScriptError: LocalizedError {
    case timedOut
    case notPermitted
    case appNotRunning(String)
    case scriptFailed(String)

    var errorDescription: String? {
        switch self {
        case .timedOut: String(localized: "The app didn't respond in time.")
        case .notPermitted: String(localized: "Fontwell isn't allowed to control this app. Allow it in System Settings › Privacy & Security › Automation.")
        case .appNotRunning(let name): String(localized: "\(name) isn't running.")
        case .scriptFailed(let message): message
        }
    }
}

private final class PipeBuffer: @unchecked Sendable {
    var data = Data()
}

/// Runs AppleScript via `/usr/bin/osascript` off the main thread with a timeout. User-provided
/// values are always passed as `argv` items — never interpolated into script source — so a font
/// or document name can't inject script code.
struct AppleScriptRunner: Sendable {
    var timeout: TimeInterval = 12

    func run(_ source: String, arguments: [String] = []) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try runSync(source, arguments: arguments))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func runSync(_ source: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-"] + arguments
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        // Drain both pipes concurrently so large outputs can't fill the pipe buffer and stall.
        let outBox = PipeBuffer()
        let errBox = PipeBuffer()
        let drained = DispatchGroup()
        for (pipe, box) in [(output, outBox), (errors, errBox)] {
            drained.enter()
            DispatchQueue.global(qos: .utility).async {
                box.data = pipe.fileHandleForReading.readDataToEndOfFile()
                drained.leave()
            }
        }
        input.fileHandleForWriting.write(Data(source.utf8))
        try? input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning {
            process.terminate()
            throw AppleScriptError.timedOut
        }
        _ = drained.wait(timeout: .now() + 2)
        let outData = outBox.data
        let errData = errBox.data
        let stdout = String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self)
            if message.contains("-1743") || message.contains("Not authorized") { throw AppleScriptError.notPermitted }
            if message.contains("-600") { throw AppleScriptError.appNotRunning("") }
            throw AppleScriptError.scriptFailed(Self.clean(message))
        }
        return stdout
    }

    /// Removes the osascript location prefix ("123:456: execution error:") from messages.
    static func clean(_ message: String) -> String {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "execution error: ") { text = String(text[range.upperBound...]) }
        return text.isEmpty ? String(localized: "The app reported an error.") : text
    }
}

import CoreText
import Foundation

/// Abstraction over Core Text font registration so the activation engine can be tested with a
/// fake registrar and verified against the real one with disposable fonts.
protocol FontRegistrar: Sendable {
    func register(_ url: URL) -> RegistrationResult
    func unregister(_ url: URL) -> RegistrationResult
    /// Whether the file is currently registered at session scope.
    func isRegistered(_ url: URL) -> Bool
    /// The file URL currently providing a PostScript name to apps, if any.
    func activeURL(forPostScriptName name: String) -> URL?
    func availablePostScriptNames() -> Set<String>
    func availableFontPaths() -> Set<String>
}

enum RegistrationResult: Sendable, Equatable {
    case success
    case alreadyRegistered
    case notRegistered
    case failure(code: Int, message: String)
}

/// The real registrar. Uses `kCTFontManagerScopeSession`: fonts are available to every app in
/// the current login session and disappear at logout. Fontwell never uses persistent scope, so
/// it never writes to the user's permanent font registry.
struct CoreTextRegistrar: FontRegistrar {
    /// Tests use `.process`, which no other app can see.
    var scope: CTFontManagerScope = .session

    func register(_ url: URL) -> RegistrationResult {
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, scope, &error) { return .success }
        return Self.map(error?.takeRetainedValue())
    }

    func unregister(_ url: URL) -> RegistrationResult {
        var error: Unmanaged<CFError>?
        if CTFontManagerUnregisterFontsForURL(url as CFURL, scope, &error) { return .success }
        return Self.map(error?.takeRetainedValue())
    }

    func isRegistered(_ url: URL) -> Bool {
        CTFontManagerGetScopeForURL(url as CFURL) == scope
    }

    func activeURL(forPostScriptName name: String) -> URL? {
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        let mandatory: Set<CFString> = [kCTFontNameAttribute]
        guard let match = CTFontDescriptorCreateMatchingFontDescriptor(descriptor, mandatory as CFSet),
              let matchedName = CTFontDescriptorCopyAttribute(match, kCTFontNameAttribute) as? String,
              matchedName == name else { return nil }
        return CTFontDescriptorCopyAttribute(match, kCTFontURLAttribute) as? URL
    }

    /// Whether a font with this display (full) name is available, e.g. "Helvetica Neue Light".
    func activeURL(forFullName name: String) -> URL? {
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontDisplayNameAttribute: name] as CFDictionary)
        let mandatory: Set<CFString> = [kCTFontDisplayNameAttribute]
        guard let match = CTFontDescriptorCreateMatchingFontDescriptor(descriptor, mandatory as CFSet) else { return nil }
        return CTFontDescriptorCopyAttribute(match, kCTFontURLAttribute) as? URL
    }

    func availablePostScriptNames() -> Set<String> {
        Set((CTFontManagerCopyAvailablePostScriptNames() as? [String]) ?? [])
    }

    func availableFontPaths() -> Set<String> {
        Set(FontDiscovery.availableFontURLs().map { $0.canonicalFileURL.path })
    }

    static func map(_ error: CFError?) -> RegistrationResult {
        guard let error else { return .failure(code: -1, message: String(localized: "Core Text reported an unknown error.")) }
        let code = CFErrorGetCode(error)
        switch code {
        case CTFontManagerError.alreadyRegistered.rawValue: return .alreadyRegistered
        case CTFontManagerError.notRegistered.rawValue: return .notRegistered
        default:
            return .failure(code: code, message: message(for: code) ?? (CFErrorCopyDescription(error) as String? ?? "Error \(code)"))
        }
    }

    static func message(for code: Int) -> String? {
        switch code {
        case CTFontManagerError.fileNotFound.rawValue: String(localized: "The font file could not be found.")
        case CTFontManagerError.insufficientPermissions.rawValue: String(localized: "Fontwell doesn't have permission to read this file.")
        case CTFontManagerError.unrecognizedFormat.rawValue: String(localized: "macOS doesn't recognize this font format.")
        case CTFontManagerError.invalidFontData.rawValue: String(localized: "The font data is invalid or damaged.")
        case CTFontManagerError.inUse.rawValue: String(localized: "The font is in use and can't be deactivated right now.")
        case CTFontManagerError.systemRequired.rawValue: String(localized: "macOS requires this font.")
        case CTFontManagerError.duplicatedName.rawValue: String(localized: "A font with the same name is already active.")
        default: nil
        }
    }
}

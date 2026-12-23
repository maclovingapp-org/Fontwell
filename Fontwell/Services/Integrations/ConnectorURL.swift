import Foundation

/// Parses and validates `fontwell://` requests from connectors such as the Figma plug-in.
///
/// Supported:
/// - `fontwell://missing-fonts?app=Figma&document=<name>&fonts=<base64url JSON>` where the JSON
///   is `[{"family": "...", "style": "...", "postscript": "..."}]`.
/// - `fontwell://show?ps=<PostScript name>` — reveals a font in the browser.
///
/// Everything else is rejected. Payloads are size-limited and every string is checked for length
/// and control characters. Requests never trigger activation by themselves: Fontwell always shows
/// the Missing Fonts sheet (or applies Silent Mode rules the user enabled).
enum ConnectorRequest: Equatable, Sendable {
    case missingFonts(app: String, document: String?, requests: [MissingFontRequest])
    case show(postScriptName: String)
}

enum ConnectorURLError: Error, Equatable, LocalizedError {
    case wrongScheme
    case unknownAction
    case payloadTooLarge
    case malformedPayload
    case invalidValue(String)
    case tooManyFonts

    var errorDescription: String? {
        switch self {
        case .wrongScheme: String(localized: "The link isn't a Fontwell link.")
        case .unknownAction: String(localized: "The link asks for something Fontwell doesn't do.")
        case .payloadTooLarge: String(localized: "The request was too large and was ignored.")
        case .malformedPayload: String(localized: "The request was malformed and was ignored.")
        case .invalidValue(let field): String(localized: "The request contained an invalid \(field) and was ignored.")
        case .tooManyFonts: String(localized: "The request listed too many fonts and was ignored.")
        }
    }
}

enum ConnectorURLParser {
    static let maxURLLength = 96 * 1024
    static let maxFonts = 500
    static let maxNameLength = 256

    static func parse(_ url: URL) throws -> ConnectorRequest {
        guard url.scheme?.lowercased() == "fontwell" else { throw ConnectorURLError.wrongScheme }
        guard url.absoluteString.utf8.count <= maxURLLength else { throw ConnectorURLError.payloadTooLarge }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw ConnectorURLError.malformedPayload }
        let items = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        switch url.host?.lowercased() {
        case "missing-fonts":
            let app = try validated(items["app"] ?? "", field: "app", allowEmpty: false)
            let document = try items["document"].map { try validated($0, field: "document", allowEmpty: true) }
            guard let encoded = items["fonts"], !encoded.isEmpty else { throw ConnectorURLError.malformedPayload }
            guard let data = base64URLDecode(encoded) else { throw ConnectorURLError.malformedPayload }
            guard let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw ConnectorURLError.malformedPayload }
            guard raw.count <= maxFonts else { throw ConnectorURLError.tooManyFonts }
            var requests: [MissingFontRequest] = []
            for entry in raw {
                let family = try (entry["family"] as? String).map { try validated($0, field: "family", allowEmpty: true) }
                let style = try (entry["style"] as? String).map { try validated($0, field: "style", allowEmpty: true) }
                let postscript = try (entry["postscript"] as? String).map { try validated($0, field: "PostScript name", allowEmpty: true) }
                let hasName = !(family ?? "").isEmpty || !(postscript ?? "").isEmpty
                guard hasName else { throw ConnectorURLError.invalidValue("font") }
                requests.append(MissingFontRequest(
                    postScriptName: (postscript?.isEmpty ?? true) ? nil : postscript,
                    familyName: (family?.isEmpty ?? true) ? nil : family,
                    styleName: (style?.isEmpty ?? true) ? nil : style,
                    sourceApp: app,
                    document: (document?.isEmpty ?? true) ? nil : document
                ))
            }
            return .missingFonts(app: app, document: (document?.isEmpty ?? true) ? nil : document, requests: requests)
        case "show":
            return .show(postScriptName: try validated(items["ps"] ?? "", field: "PostScript name", allowEmpty: false))
        default:
            throw ConnectorURLError.unknownAction
        }
    }

    static func validated(_ value: String, field: String, allowEmpty: Bool) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && !allowEmpty { throw ConnectorURLError.invalidValue(field) }
        guard trimmed.count <= maxNameLength else { throw ConnectorURLError.invalidValue(field) }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw ConnectorURLError.invalidValue(field) }
        return trimmed
    }

    static func base64URLDecode(_ string: String) -> Data? {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        return Data(base64Encoded: base64)
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

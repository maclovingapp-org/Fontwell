import Foundation

/// A parsed search string. Supports:
/// - plain words (all must match, in any searchable field),
/// - `"quoted phrases"`,
/// - field prefixes: `family:`, `style:`, `ps:`, `designer:`, `foundry:`/`manufacturer:`, `tag:`,
///   `set:`, `format:`, `script:`, `lang:`, `category:`, `license:`,
/// - exclusions with a leading `-`.
struct SearchQuery: Hashable, Sendable {
    enum Field: String, Sendable, CaseIterable {
        case any, family, style, postScript = "ps", designer, manufacturer, tag, set, format, script, language = "lang", category, license
    }

    struct Term: Hashable, Sendable {
        var field: Field
        var value: String
        var negated: Bool
    }

    var terms: [Term]

    var isEmpty: Bool { terms.isEmpty }

    static let fieldAliases: [String: Field] = [
        "family": .family, "f": .family,
        "style": .style,
        "ps": .postScript, "postscript": .postScript,
        "designer": .designer, "by": .designer,
        "foundry": .manufacturer, "manufacturer": .manufacturer, "vendor": .manufacturer,
        "tag": .tag, "#": .tag,
        "set": .set,
        "format": .format,
        "script": .script,
        "lang": .language, "language": .language,
        "category": .category, "cat": .category,
        "license": .license,
    ]

    static func normalize(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    init(terms: [Term]) { self.terms = terms }

    init(_ text: String) {
        var terms: [Term] = []
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for character in text {
            if character == "\"" {
                inQuotes.toggle()
                if !inQuotes, !current.isEmpty { tokens.append("\u{1}" + current); current = "" }
                continue
            }
            if character.isWhitespace && !inQuotes {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(inQuotes ? "\u{1}" + current : current) }

        for raw in tokens.prefix(32) {
            var token = raw
            let isPhrase = token.hasPrefix("\u{1}")
            if isPhrase { token.removeFirst() }
            var negated = false
            if !isPhrase, token.hasPrefix("-"), token.count > 1 {
                negated = true
                token.removeFirst()
            }
            var field: Field = .any
            if !isPhrase {
                if token.hasPrefix("#"), token.count > 1 {
                    field = .tag
                    token.removeFirst()
                } else if let colon = token.firstIndex(of: ":"), colon != token.startIndex {
                    let prefix = token[..<colon].lowercased()
                    if let mapped = Self.fieldAliases[prefix] {
                        field = mapped
                        token = String(token[token.index(after: colon)...])
                    }
                }
            }
            let value = Self.normalize(token.trimmingCharacters(in: .whitespaces))
            guard !value.isEmpty else { continue }
            terms.append(Term(field: field, value: String(value.prefix(200)), negated: negated))
        }
        self.terms = terms
    }
}

import CoreGraphics
import Foundation

/// A font reference found in a document.
struct DocumentFontReference: Hashable, Sendable {
    var postScriptName: String?
    var familyName: String?
    var styleName: String?
    /// For PDFs: whether the font program is embedded (embedded fonts don't need activation).
    var isEmbedded = false
}

enum DocumentParseError: LocalizedError {
    case unsupportedType(String)
    case unreadable
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .unsupportedType(let ext): String(localized: "Fontwell can't read fonts from .\(ext) documents.")
        case .unreadable: String(localized: "The document couldn't be read. It may be damaged or still syncing.")
        case .tooLarge: String(localized: "The document is too large to inspect.")
        }
    }
}

/// Extracts font references from document files without executing anything in them.
enum DocumentFontParser {
    static let supportedExtensions: Set<String> = ["rtf", "rtfd", "docx", "pptx", "xlsx", "sketch", "idml", "pdf", "svg", "html", "htm", "css"]
    static let maxDocumentSize = 400 * 1024 * 1024
    /// The most a zipped document may unpack to in total. Each entry has its own limit too, but a
    /// small file can hold thousands of them.
    static let maxExpandedSize = 512 * 1024 * 1024

    static func fonts(in url: URL) throws -> [DocumentFontReference] {
        let ext = url.pathExtension.lowercased()
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxDocumentSize { throw DocumentParseError.tooLarge }
        switch ext {
        case "rtf":
            return rtf(try Data(contentsOf: url))
        case "rtfd":
            return rtf(try Data(contentsOf: url.appendingPathComponent("TXT.rtf")))
        case "docx", "pptx", "xlsx":
            return try officeOpenXML(ZipReader(url: url), kind: ext)
        case "sketch":
            return try sketch(ZipReader(url: url))
        case "idml":
            return try idml(ZipReader(url: url))
        case "pdf":
            return try pdf(url)
        case "svg", "html", "htm", "css":
            return css(String(decoding: try Data(contentsOf: url), as: UTF8.self))
        default:
            throw DocumentParseError.unsupportedType(ext)
        }
    }

    // MARK: RTF

    /// Parses the RTF font table (`{\fonttbl{\f0\fswiss\fcharset0 Helvetica-Bold;}...}`). Cocoa
    /// writes PostScript names here.
    static func rtf(_ data: Data) -> [DocumentFontReference] {
        let text = String(decoding: data.prefix(2_000_000), as: UTF8.self)
        guard let tableStart = text.range(of: "{\\fonttbl") else { return [] }
        var depth = 0
        var index = tableStart.lowerBound
        var end = text.endIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 { end = index; break }
            }
            index = text.index(after: index)
        }
        let table = text[tableStart.upperBound..<end]
        var references: [DocumentFontReference] = []
        var seen = Set<String>()
        for entry in table.split(separator: ";") {
            // Remove control words and braces, keep the trailing font name.
            var name = ""
            var scanner = entry.makeIterator()
            var inControl = false
            while let character = scanner.next() {
                if character == "\\" { inControl = true; name = ""; continue }
                if inControl {
                    if character == " " { inControl = false }
                    continue
                }
                if character == "{" || character == "}" { continue }
                name.append(character)
            }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count < 128, seen.insert(trimmed).inserted else { continue }
            let looksPostScript = !trimmed.contains(" ")
            references.append(DocumentFontReference(postScriptName: looksPostScript ? trimmed : nil, familyName: looksPostScript ? nil : trimmed))
        }
        return references
    }

    // MARK: Office Open XML

    static func officeOpenXML(_ zip: ZipReader, kind: String, budget: Int = maxExpandedSize) throws -> [DocumentFontReference] {
        var families = Set<String>()
        let candidates = zip.entries.filter { entry in
            let name = entry.name
            switch kind {
            case "docx": return name == "word/fontTable.xml" || name == "word/document.xml" || name == "word/styles.xml" || name.hasPrefix("word/header") || name.hasPrefix("word/footer")
            case "pptx": return (name.hasPrefix("ppt/slides/slide") || name.hasPrefix("ppt/slideLayouts/") || name.hasPrefix("ppt/slideMasters/") || name.hasPrefix("ppt/theme/")) && name.hasSuffix(".xml")
            default: return name == "xl/styles.xml" || name.hasPrefix("xl/theme/")
            }
        }
        var remaining = budget
        for entry in candidates.prefix(2_000) {
            remaining -= max(entry.uncompressedSize, entry.compressedSize)
            guard remaining >= 0 else { throw DocumentParseError.tooLarge }
            guard let data = try? zip.extract(entry) else { continue }
            let xml = String(decoding: data, as: UTF8.self)
            for attribute in ["w:ascii=\"", "w:hAnsi=\"", "w:name=\"", "typeface=\"", "<name val=\""] {
                var searchRange = xml.startIndex..<xml.endIndex
                while let found = xml.range(of: attribute, range: searchRange) {
                    guard let close = xml[found.upperBound...].firstIndex(of: "\"") else { break }
                    let value = decodeXMLEntities(String(xml[found.upperBound..<close]))
                    // Theme placeholders (+mn-lt, +mj-ea) and empty values are not fonts.
                    if !value.isEmpty, !value.hasPrefix("+"), value.count < 128 { families.insert(value) }
                    searchRange = close..<xml.endIndex
                }
            }
        }
        return families.sorted().map { DocumentFontReference(postScriptName: nil, familyName: $0) }
    }

    // MARK: Sketch

    static func sketch(_ zip: ZipReader, budget: Int = maxExpandedSize) throws -> [DocumentFontReference] {
        var names = Set<String>()
        var remaining = budget
        for entry in zip.entries where entry.name.hasPrefix("pages/") && entry.name.hasSuffix(".json") {
            remaining -= max(entry.uncompressedSize, entry.compressedSize)
            guard remaining >= 0 else { throw DocumentParseError.tooLarge }
            autoreleasepool {
                guard let data = try? zip.extract(entry) else { return }
                collectSketchFontNames(in: try? JSONSerialization.jsonObject(with: data), into: &names)
            }
        }
        return names.sorted().map { DocumentFontReference(postScriptName: $0, familyName: nil) }
    }

    private static func collectSketchFontNames(in object: Any?, into names: inout Set<String>, depth: Int = 0) {
        guard depth < 200 else { return }
        if let dictionary = object as? [String: Any] {
            if let descriptor = dictionary["MSAttributedStringFontAttribute"] as? [String: Any],
               let attributes = descriptor["attributes"] as? [String: Any],
               let name = attributes["name"] as? String {
                names.insert(name)
            }
            for value in dictionary.values { collectSketchFontNames(in: value, into: &names, depth: depth + 1) }
        } else if let array = object as? [Any] {
            for value in array { collectSketchFontNames(in: value, into: &names, depth: depth + 1) }
        }
    }

    // MARK: IDML (InDesign Markup Language)

    static func idml(_ zip: ZipReader) throws -> [DocumentFontReference] {
        guard let data = try? zip.extract("Resources/Fonts.xml") else { return [] }
        let xml = String(decoding: data, as: UTF8.self)
        var references: [DocumentFontReference] = []
        var searchRange = xml.startIndex..<xml.endIndex
        while let start = xml.range(of: "<Font ", range: searchRange) {
            guard let end = xml[start.upperBound...].firstIndex(of: ">") else { break }
            let tag = String(xml[start.upperBound..<end])
            references.append(DocumentFontReference(
                postScriptName: attribute("PostScriptName", in: tag),
                familyName: attribute("FontFamily", in: tag),
                styleName: attribute("FontStyleName", in: tag)
            ))
            searchRange = end..<xml.endIndex
        }
        return references
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let range = tag.range(of: "\(name)=\"") else { return nil }
        guard let close = tag[range.upperBound...].firstIndex(of: "\"") else { return nil }
        let value = decodeXMLEntities(String(tag[range.upperBound..<close]))
        return value.isEmpty || value == "$ID/" ? nil : value
    }

    // MARK: PDF

    static func pdf(_ url: URL) throws -> [DocumentFontReference] {
        guard let document = CGPDFDocument(url as CFURL) else { throw DocumentParseError.unreadable }
        var references: [String: DocumentFontReference] = [:]
        for pageNumber in 1...max(1, min(document.numberOfPages, 500)) {
            guard let page = document.page(at: pageNumber), let pageDictionary = page.dictionary else { continue }
            var resources: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(pageDictionary, "Resources", &resources), let resources else { continue }
            var fonts: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts else { continue }
            final class Box { var found: [(String, Bool)] = [] }
            let box = Box()
            CGPDFDictionaryApplyBlock(fonts, { _, value, info in
                guard let info else { return true }
                let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
                var fontDictionary: CGPDFDictionaryRef?
                guard CGPDFObjectGetValue(value, .dictionary, &fontDictionary), let fontDictionary else { return true }
                var baseFont: UnsafePointer<CChar>?
                guard CGPDFDictionaryGetName(fontDictionary, "BaseFont", &baseFont), let baseFont else { return true }
                box.found.append((String(cString: baseFont), DocumentFontParser.pdfFontIsEmbedded(fontDictionary)))
                return true
            }, Unmanaged.passUnretained(box).toOpaque())
            for (rawName, embedded) in box.found {
                let name = stripSubsetPrefix(rawName)
                if var existing = references[name] {
                    existing.isEmbedded = existing.isEmbedded || embedded
                    references[name] = existing
                } else {
                    references[name] = DocumentFontReference(postScriptName: name, familyName: nil, isEmbedded: embedded)
                }
            }
        }
        return references.values.sorted { ($0.postScriptName ?? "") < ($1.postScriptName ?? "") }
    }

    static func pdfFontIsEmbedded(_ font: CGPDFDictionaryRef) -> Bool {
        func descriptorEmbeds(_ dictionary: CGPDFDictionaryRef) -> Bool {
            var descriptor: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(dictionary, "FontDescriptor", &descriptor), let descriptor else { return false }
            var stream: CGPDFStreamRef?
            let keys: [String] = ["FontFile", "FontFile2", "FontFile3"]
            return keys.contains { key in CGPDFDictionaryGetStream(descriptor, key, &stream) }
        }
        if descriptorEmbeds(font) { return true }
        var descendants: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(font, "DescendantFonts", &descendants), let descendants {
            var child: CGPDFDictionaryRef?
            if CGPDFArrayGetDictionary(descendants, 0, &child), let child { return descriptorEmbeds(child) }
        }
        var subtype: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(font, "Subtype", &subtype), let subtype, String(cString: subtype) == "Type3" { return true }
        return false
    }

    static func stripSubsetPrefix(_ name: String) -> String {
        // Subset fonts are named "ABCDEF+RealName".
        if name.count > 7, name[name.index(name.startIndex, offsetBy: 6)] == "+", name.prefix(6).allSatisfy({ $0.isUppercase && $0.isLetter }) {
            return String(name.dropFirst(7))
        }
        return name
    }

    // MARK: SVG / HTML / CSS

    static func css(_ text: String) -> [DocumentFontReference] {
        var families = Set<String>()
        let generic: Set<String> = ["serif", "sans-serif", "monospace", "cursive", "fantasy", "system-ui", "ui-sans-serif", "ui-serif", "ui-monospace", "ui-rounded", "inherit", "initial", "unset", "-apple-system", "blinkmacsystemfont", "emoji", "math", "fangsong"]
        for marker in ["font-family:", "font-family=\""] {
            var searchRange = text.startIndex..<text.endIndex
            while let found = text.range(of: marker, options: .caseInsensitive, range: searchRange) {
                let rest = text[found.upperBound...]
                let isAttribute = marker.hasSuffix("\"")
                let terminators: Set<Character> = isAttribute ? [";", "}", "\""] : [";", "}"]
                let end = rest.firstIndex(where: { terminators.contains($0) }) ?? rest.endIndex
                for part in rest[..<end].split(separator: ",") {
                    let name = part.replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "'\"").union(.whitespacesAndNewlines))
                    if !name.isEmpty, name.count < 100, !generic.contains(name.lowercased()) { families.insert(name) }
                }
                searchRange = end..<text.endIndex
            }
        }
        return families.sorted().map { DocumentFontReference(postScriptName: nil, familyName: $0) }
    }

    static func decodeXMLEntities(_ string: String) -> String {
        string.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }
}

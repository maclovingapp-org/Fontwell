import CoreText
import Foundation

/// An icon font collection shown in the Icon Fonts browser.
struct IconCollection: Identifiable, Hashable, Sendable {
    enum Origin: Hashable, Sendable {
        /// An open-source collection the user downloaded through Fontwell.
        case downloaded(String)
        /// An icon/symbol font already in the catalog (for example Zapf Dingbats or an imported font).
        case catalog(UUID)
    }

    var id: String
    var name: String
    var origin: Origin
    var fileURL: URL
    var faceIndex: Int
    var license: String
    var attribution: String
    var sourceURL: URL?
}

/// A downloadable, properly licensed open-source icon collection. Pinned to exact versions.
struct DownloadableIconCollection: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var license: String
    var attribution: String
    var fontURL: URL
    var namesURL: URL
    var licenseURL: URL
    var homepage: URL
    var approximateSize: String
    var namesFormat: NamesFormat

    enum NamesFormat: Sendable, Hashable { case codepoints, lucideInfoJSON }

    static let all: [DownloadableIconCollection] = [
        DownloadableIconCollection(
            id: "material-symbols-outlined",
            name: "Material Symbols Outlined",
            license: "Apache License 2.0",
            attribution: "Material Symbols © Google LLC, licensed under the Apache License, Version 2.0.",
            fontURL: URL(string: "https://raw.githubusercontent.com/google/material-design-icons/27e9ef1dbeedc13d682fece4a58e1eda4cb0961a/variablefont/MaterialSymbolsOutlined%5BFILL,GRAD,opsz,wght%5D.ttf")!,
            namesURL: URL(string: "https://raw.githubusercontent.com/google/material-design-icons/27e9ef1dbeedc13d682fece4a58e1eda4cb0961a/variablefont/MaterialSymbolsOutlined%5BFILL,GRAD,opsz,wght%5D.codepoints")!,
            licenseURL: URL(string: "https://raw.githubusercontent.com/google/material-design-icons/27e9ef1dbeedc13d682fece4a58e1eda4cb0961a/LICENSE")!,
            homepage: URL(string: "https://fonts.google.com/icons")!,
            approximateSize: "10.7 MB",
            namesFormat: .codepoints
        ),
        DownloadableIconCollection(
            id: "lucide",
            name: "Lucide",
            license: "ISC License",
            attribution: "Lucide icons © Lucide Contributors, licensed under the ISC License (portions © Cole Bemis, MIT).",
            fontURL: URL(string: "https://cdn.jsdelivr.net/npm/lucide-static@1.47.0/font/lucide.ttf")!,
            namesURL: URL(string: "https://cdn.jsdelivr.net/npm/lucide-static@1.47.0/font/info.json")!,
            licenseURL: URL(string: "https://cdn.jsdelivr.net/npm/lucide-static@1.47.0/LICENSE")!,
            homepage: URL(string: "https://lucide.dev")!,
            approximateSize: "0.9 MB",
            namesFormat: .lucideInfoJSON
        ),
    ]
}

/// A single icon glyph.
struct IconGlyph: Identifiable, Hashable, Sendable {
    var id: Int { Int(glyph) }
    var glyph: CGGlyph
    var scalar: UInt32?
    var name: String
    var searchText: String

    var character: String? { scalar.flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
    var codePointLabel: String? { scalar.map { String(format: "U+%04X", $0) } }
}

/// Downloads open-source icon collections on request and indexes glyph names for search.
actor IconFontService {
    static let allowedHosts: Set<String> = ["raw.githubusercontent.com", "cdn.jsdelivr.net"]

    let root: URL
    let client: HTTPClient
    private var glyphCache: [String: [IconGlyph]] = [:]

    init(root: URL, client: HTTPClient = URLSessionHTTPClient(allowedHosts: IconFontService.allowedHosts, maxBytes: 30 * 1024 * 1024)) {
        self.root = root
        self.client = client
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func directory(for id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func fontURL(for id: String) -> URL { directory(for: id).appendingPathComponent("font.ttf") }
    func namesURL(for id: String) -> URL { directory(for: id).appendingPathComponent("names.json") }

    func downloadedCollections() -> [IconCollection] {
        DownloadableIconCollection.all.compactMap { collection in
            let url = fontURL(for: collection.id)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return IconCollection(id: collection.id, name: collection.name, origin: .downloaded(collection.id), fileURL: url, faceIndex: 0, license: collection.license, attribution: collection.attribution, sourceURL: collection.homepage)
        }
    }

    func download(_ collection: DownloadableIconCollection) async throws -> IconCollection {
        let (fontData, _) = try await client.get(collection.fontURL, headers: [:])
        guard GoogleFontsService.isValidFont(fontData) else { throw NetworkError.invalidResponse }
        let (namesData, _) = try await client.get(collection.namesURL, headers: [:])
        let names = Self.parseNames(namesData, format: collection.namesFormat)
        let (licenseData, _) = try await client.get(collection.licenseURL, headers: [:])
        let directory = directory(for: collection.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try fontData.write(to: fontURL(for: collection.id), options: .atomic)
        try AtomicFile.write(names, to: namesURL(for: collection.id))
        try licenseData.write(to: directory.appendingPathComponent("LICENSE.txt"), options: .atomic)
        glyphCache[collection.id] = nil
        return IconCollection(id: collection.id, name: collection.name, origin: .downloaded(collection.id), fileURL: fontURL(for: collection.id), faceIndex: 0, license: collection.license, attribution: collection.attribution, sourceURL: collection.homepage)
    }

    func remove(_ id: String) throws {
        try FileManager.default.removeItem(at: directory(for: id))
        glyphCache[id] = nil
    }

    /// Maps code points to names. Supports Material `.codepoints` files ("name hex" per line) and
    /// Lucide's `info.json`.
    static func parseNames(_ data: Data, format: DownloadableIconCollection.NamesFormat) -> [String: String] {
        var result: [String: String] = [:]
        switch format {
        case .codepoints:
            let text = String(decoding: data, as: UTF8.self)
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: " ")
                guard parts.count == 2, let value = UInt32(parts[1], radix: 16) else { continue }
                let key = String(value)
                if result[key] == nil { result[key] = String(parts[0]) }
            }
        case .lucideInfoJSON:
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [:] }
            for (name, info) in object {
                guard let encoded = info["encodedCode"] as? String else { continue }
                let hex = encoded.replacingOccurrences(of: "\\", with: "")
                if let value = UInt32(hex, radix: 16) { result[String(value)] = name }
            }
        }
        return result
    }

    /// Enumerates the glyphs of an icon font with names for search. Names come from the
    /// collection's name index, then the font's glyph names, then Unicode character names.
    func glyphs(for collection: IconCollection, limit: Int = 12_000) -> [IconGlyph] {
        if let cached = glyphCache[collection.id] { return cached }
        guard let font = FontRenderCache.shared.font(fileURL: collection.fileURL, faceIndex: collection.faceIndex, size: 32) else { return [] }
        var names: [String: String] = [:]
        if case .downloaded(let id) = collection.origin {
            names = (try? AtomicFile.read([String: String].self, from: namesURL(for: id))) ?? [:]
        }
        let characterSet = CTFontCopyCharacterSet(font) as CharacterSet
        let cgFont = CTFontCopyGraphicsFont(font, nil)
        var glyphs: [IconGlyph] = []
        var seenGlyphs = Set<CGGlyph>()
        for plane in 0..<17 where characterSet.hasMember(inPlane: UInt8(plane)) {
            let start = UInt32(plane) << 16
            for value in start..<(start + 0x10000) {
                guard glyphs.count < limit, let scalar = Unicode.Scalar(value), characterSet.contains(scalar) else { continue }
                if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control { continue }
                guard let glyph = GlyphRenderer.glyph(for: scalar, in: font), seenGlyphs.insert(glyph).inserted else { continue }
                // Skip empty placeholder glyphs (some icon fonts map ASCII to blank outlines).
                guard let outline = CTFontCreatePathForGlyph(font, glyph, nil), !outline.boundingBoxOfPath.isEmpty else { continue }
                let glyphName = cgFont.name(for: glyph) as String?
                let name = names[String(value)] ?? (glyphName.flatMap { $0.hasPrefix("uni") || $0.hasPrefix("glyph") ? nil : $0 }) ?? scalar.properties.name?.lowercased() ?? String(format: "U+%04X", value)
                let search = SearchQuery.normalize([name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " "), glyphName ?? "", String(format: "%04x", value)].joined(separator: " "))
                glyphs.append(IconGlyph(glyph: glyph, scalar: value, name: name, searchText: search))
            }
        }
        glyphs.sort { $0.name < $1.name }
        glyphCache[collection.id] = glyphs
        return glyphs
    }
}

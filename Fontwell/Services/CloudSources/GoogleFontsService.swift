import CoreText
import Foundation

/// A family in the official Google Fonts catalog.
struct GoogleFamily: Codable, Sendable, Hashable, Identifiable {
    struct Axis: Codable, Sendable, Hashable {
        var tag: String
        var min: Double
        var max: Double
    }

    var family: String
    var category: String
    var subsets: [String]
    var styles: [String]
    var axes: [Axis]
    var designers: [String]
    var lastModified: String?
    var dateAdded: String?
    var popularity: Int
    var isNoto: Bool

    var id: String { family }

    var fontCategory: FontCategory {
        switch category.lowercased() {
        case "serif": .serif
        case "sans serif": .sansSerif
        case "display": .display
        case "handwriting": .script
        case "monospace": .monospace
        default: .other
        }
    }

    var isVariable: Bool { !axes.isEmpty }

    /// The script the family is made for, when that isn't Latin.
    var previewScript: PreviewScript? { PreviewScript.primary(googleSubsets: subsets, family: family) }
    var nativeSample: NativeSample? { previewScript?.sample }

    var sourceURL: URL? { URL(string: "https://fonts.google.com/specimen/\(family.replacingOccurrences(of: " ", with: "+"))") }
}

struct GoogleCatalogCache: Codable, Sendable {
    var fetchedAt: Date
    var families: [GoogleFamily]
}

/// Fetches official Google Fonts metadata and font files, caches them under Application Support,
/// and works offline from the cache. Nothing is downloaded without an explicit user action or the
/// disclosed "refresh automatically" / "load previews" preferences.
actor GoogleFontsService {
    static let allowedHosts: Set<String> = ["fonts.google.com", "fonts.gstatic.com", "fonts.googleapis.com"]

    let root: URL
    let client: HTTPClient
    private var previewTasks: [String: Task<URL, Error>] = [:]

    init(root: URL, client: HTTPClient = URLSessionHTTPClient(allowedHosts: GoogleFontsService.allowedHosts)) {
        self.root = root
        self.client = client
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    var catalogURL: URL { root.appendingPathComponent("catalog.json") }
    var familiesDirectory: URL { root.appendingPathComponent("Families", isDirectory: true) }
    var previewsDirectory: URL { root.appendingPathComponent("Previews", isDirectory: true) }

    func cachedCatalog() -> GoogleCatalogCache? {
        try? AtomicFile.read(GoogleCatalogCache.self, from: catalogURL)
    }

    /// Downloads the latest catalog. Local organization is unaffected; new families simply appear.
    func refreshCatalog() async throws -> GoogleCatalogCache {
        let (data, _) = try await client.get(URL(string: "https://fonts.google.com/metadata/fonts")!, headers: [:])
        let families = try Self.parseMetadata(data)
        let cache = GoogleCatalogCache(fetchedAt: Date(), families: families)
        try AtomicFile.write(cache, to: catalogURL)
        Log.cloud.info("Google Fonts catalog refreshed: \(families.count) families")
        return cache
    }

    static func stripXSSIPrefix(_ data: Data) -> Data {
        let prefix = Data(")]}'".utf8)
        guard data.starts(with: prefix) else { return data }
        return data.dropFirst(prefix.count)
    }

    /// Parses the public metadata document. Unknown fields are ignored so upstream additions
    /// don't break parsing.
    static func parseMetadata(_ raw: Data) throws -> [GoogleFamily] {
        let data = stripXSSIPrefix(raw)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["familyMetadataList"] as? [[String: Any]] else { throw NetworkError.invalidResponse }
        return list.compactMap { entry in
            guard let family = entry["family"] as? String, !family.isEmpty else { return nil }
            let fonts = (entry["fonts"] as? [String: Any]).map { Array($0.keys).sorted() } ?? []
            let axes = (entry["axes"] as? [[String: Any]] ?? []).compactMap { axis -> GoogleFamily.Axis? in
                guard let tag = axis["tag"] as? String else { return nil }
                return GoogleFamily.Axis(tag: tag, min: (axis["min"] as? Double) ?? 0, max: (axis["max"] as? Double) ?? 0)
            }
            return GoogleFamily(
                family: family,
                category: entry["category"] as? String ?? "",
                subsets: entry["subsets"] as? [String] ?? [],
                styles: fonts,
                axes: axes,
                designers: entry["designers"] as? [String] ?? [],
                lastModified: entry["lastModified"] as? String,
                dateAdded: entry["dateAdded"] as? String,
                popularity: entry["popularity"] as? Int ?? Int.max,
                isNoto: entry["isNoto"] as? Bool ?? false
            )
        }
    }

    // MARK: Previews

    static let previewCharacters: String = {
        var scalars = (0x20...0x7E).compactMap(Unicode.Scalar.init).map(Character.init)
        scalars += Array("ÀÉÎÕÜàéîõüßçñ€£¥©®™–—‘’“”…·•")
        return String(scalars)
    }()

    /// Previews with letters of another script have a name of their own, so a Latin-only preview
    /// saved by an earlier version isn't used for them.
    func previewFileURL(for family: String, native: PreviewScript? = nil) -> URL {
        previewsDirectory.appendingPathComponent(Self.safeFileName(family) + (native.map { "-\($0.rawValue)" } ?? "") + ".ttf")
    }

    /// Returns a small subset font for previews, fetching it once. Concurrent requests for the
    /// same family share one download.
    func previewFont(for family: String, native: PreviewScript? = nil) async throws -> URL {
        let destination = previewFileURL(for: family, native: native)
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        if let existing = previewTasks[destination.path] { return try await existing.value }
        let client = self.client
        let characters = Self.previewCharacters + (native?.sample.characters ?? "")
        let task = Task<URL, Error> {
            var components = URLComponents(string: "https://fonts.googleapis.com/css2")!
            components.queryItems = [URLQueryItem(name: "family", value: family), URLQueryItem(name: "text", value: characters)]
            guard let cssURL = components.url else { throw NetworkError.invalidResponse }
            let (cssData, _) = try await client.get(cssURL, headers: [:])
            guard let css = String(data: cssData, encoding: .utf8), let fontURL = Self.firstFontURL(inCSS: css) else { throw NetworkError.invalidResponse }
            let (fontData, _) = try await client.get(fontURL, headers: [:])
            guard Self.isValidFont(fontData) else { throw NetworkError.invalidResponse }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fontData.write(to: destination, options: .atomic)
            return destination
        }
        previewTasks[destination.path] = task
        defer { previewTasks[destination.path] = nil }
        return try await task.value
    }

    static func firstFontURL(inCSS css: String) -> URL? {
        guard let range = css.range(of: "url(") else { return nil }
        let rest = css[range.upperBound...]
        guard let end = rest.firstIndex(of: ")") else { return nil }
        let value = rest[..<end].trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
        guard let url = URL(string: value), url.scheme == "https", url.host == "fonts.gstatic.com" else { return nil }
        return url
    }

    static func isValidFont(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        return !((CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor]) ?? []).isEmpty
    }

    // MARK: Downloads

    func familyDirectory(_ family: String) -> URL {
        familiesDirectory.appendingPathComponent(Self.safeFileName(family), isDirectory: true)
    }

    func isDownloaded(_ family: String) -> Bool {
        let directory = familyDirectory(family)
        return ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).contains { FontDiscovery.isFontFile(URL(fileURLWithPath: $0)) }
    }

    func downloadedFamilies() -> Set<String> {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: familiesDirectory.path) else { return [] }
        return Set(names.filter { isDownloaded($0) })
    }

    /// Downloads a family's official files (variable fonts where provided) plus its license,
    /// verifies each file with Core Text, and returns the verified file URLs.
    func download(_ family: String, progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> [URL] {
        var components = URLComponents(string: "https://fonts.google.com/download/list")!
        components.queryItems = [URLQueryItem(name: "family", value: family)]
        let (data, _) = try await client.get(components.url!, headers: [:])
        guard let object = try JSONSerialization.jsonObject(with: Self.stripXSSIPrefix(data)) as? [String: Any],
              let manifest = object["manifest"] as? [String: Any] else { throw NetworkError.invalidResponse }
        let refs = (manifest["fileRefs"] as? [[String: Any]] ?? []).compactMap { ref -> (String, URL)? in
            guard let name = ref["filename"] as? String, let urlString = ref["url"] as? String, let url = URL(string: urlString) else { return nil }
            return (name, url)
        }
        let directory = familyDirectory(family)
        let staging = root.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var verified: [(String, Data)] = []
        for (index, ref) in refs.enumerated() {
            try Task.checkCancellation()
            let fileName = URL(fileURLWithPath: ref.0).lastPathComponent
            guard FontDiscovery.isFontFile(URL(fileURLWithPath: fileName)) else { continue }
            let (fontData, _) = try await client.get(ref.1, headers: [:])
            guard Self.isValidFont(fontData) else { throw NetworkError.invalidResponse }
            verified.append((fileName, fontData))
            progress?(index + 1, refs.count)
        }
        guard !verified.isEmpty else { throw NetworkError.invalidResponse }
        for (name, fontData) in verified {
            try fontData.write(to: staging.appendingPathComponent(name), options: .atomic)
        }
        for file in manifest["files"] as? [[String: Any]] ?? [] {
            if let name = file["filename"] as? String, name.uppercased().contains("OFL") || name.uppercased().contains("LICENSE"), let contents = file["contents"] as? String {
                try? contents.write(to: staging.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent), atomically: true, encoding: .utf8)
            }
        }
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: staging, to: directory)
        Log.cloud.info("Downloaded Google family with \(verified.count) files")
        return verified.map { directory.appendingPathComponent($0.0) }
    }

    func remove(_ family: String) throws {
        let directory = familyDirectory(family)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    func cacheSize() -> Int64 {
        FileManager.default.allocatedSize(of: root)
    }

    func clearPreviews() {
        try? FileManager.default.removeItem(at: previewsDirectory)
    }

    static func safeFileName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        return String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }).prefix(100).description
    }
}

extension FileManager {
    func allocatedSize(of directory: URL) -> Int64 {
        guard let enumerator = enumerator(at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return total
    }
}

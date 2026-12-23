import CoreText
import Foundation
@testable import Fontwell

/// Test fixtures. Every font produced here is a disposable copy of a macOS font with a unique,
/// clearly-marked family/PostScript name, written to a private temporary directory. Tests never
/// touch real libraries, real user fonts or system fonts.
enum Fixtures {
    static let runID = String(UUID().uuidString.prefix(6))

    static let baseFonts = [
        "/System/Library/Fonts/Supplemental/Georgia.ttf",
        "/System/Library/Fonts/Supplemental/Verdana.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
    ]

    static func temporaryDirectory(_ label: String = "fixture") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FontwellTests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Canonical (symlink-free) like every path Fontwell stores: /var/folders → /private/var/folders.
        return url.canonicalFileURL
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// A unique PostScript-safe token for this run so names never collide with real fonts.
    static func uniqueFamily(_ base: String) -> String { "FWTest \(runID) \(base)" }

    @discardableResult
    static func makeFont(family: String, style: String = "Regular", version: String = "Version 1.000", in directory: URL, fileName: String? = nil, base: String = baseFonts[0]) throws -> URL {
        let data = try Data(contentsOf: URL(fileURLWithPath: base))
        let postScript = (family + "-" + style).replacingOccurrences(of: " ", with: "")
        let renamed = try SFNTRenamer.rename(data: data, family: family, style: style, postScriptName: postScript, version: version)
        let url = directory.appendingPathComponent(fileName ?? "\(postScript).ttf")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try renamed.write(to: url)
        return url
    }

    static func postScriptName(family: String, style: String = "Regular") -> String {
        (family + "-" + style).replacingOccurrences(of: " ", with: "")
    }

    /// Builds a synthetic face (no file needed) for pure query/search tests.
    static func face(
        family: String,
        style: String = "Regular",
        weight: Int = 400,
        italic: Bool = false,
        category: FontCategory = .sansSerif,
        location: FontLocation = .user,
        format: FontFormat = .openTypeCFF,
        variable: Bool = false,
        designer: String? = nil,
        version: String? = "1.000",
        fingerprint: String? = nil,
        scripts: [String] = ["Latin"],
        dateAdded: Date = Date()
    ) -> FontFace {
        let ps = (family + "-" + style).replacingOccurrences(of: " ", with: "")
        return FontFace(
            id: UUID(), fileID: UUID(), faceIndex: 0,
            fileURL: URL(fileURLWithPath: "/tmp/fontwell-synthetic/\(ps).otf"),
            location: location, format: format,
            postScriptName: ps, familyName: family, styleName: style, fullName: "\(family) \(style)",
            version: version, designer: designer, manufacturer: nil, licenseSummary: nil, hasLicenseText: false,
            category: category, weightClass: weight, widthClass: 5, slant: italic ? -0.2 : 0, isItalic: italic,
            isMonospaced: category == .monospace, isVariable: variable, isColor: false, axes: [],
            glyphCount: 300, xHeightRatio: 0.5, scripts: scripts, languages: ["en"], featureTags: ["kern", "liga"],
            isIconFont: false, fingerprint: fingerprint ?? UUID().uuidString, fileSize: 1000,
            dateAdded: dateAdded, dateModified: dateAdded
        )
    }

    /// A synthetic catalog of `count` faces spread over families, for performance tests.
    static func syntheticCatalog(count: Int) -> [FontFace] {
        let categories = FontCategory.allCases
        let styles = ["Thin", "Light", "Regular", "Medium", "Bold", "Black", "Italic", "Bold Italic"]
        var result: [FontFace] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let familyIndex = index / styles.count
            let style = styles[index % styles.count]
            result.append(face(
                family: "Family \(familyIndex) \(["Grotesk", "Serif", "Mono", "Script", "Display"][familyIndex % 5])",
                style: style,
                weight: [100, 300, 400, 500, 700, 900, 400, 700][index % styles.count],
                italic: style.contains("Italic"),
                category: categories[familyIndex % categories.count],
                variable: familyIndex % 7 == 0,
                designer: "Designer \(familyIndex % 50)"
            ))
        }
        return result
    }
}

/// Minimal ZIP writer (stored entries) for building document fixtures.
enum ZipWriter {
    static func make(_ entries: [(String, Data)]) -> Data {
        var output = Data()
        var central = Data()
        func le16(_ v: Int) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
        func le32(_ v: UInt32) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)]) }
        for (name, data) in entries {
            let offset = UInt32(output.count)
            let nameData = Data(name.utf8)
            let crc = crc32(data)
            var header = le32(0x0403_4B50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
            header += le32(crc) + le32(UInt32(data.count)) + le32(UInt32(data.count)) + le16(nameData.count) + le16(0)
            output += header + nameData + data
            var record = le32(0x0201_4B50) + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
            record += le32(crc) + le32(UInt32(data.count)) + le32(UInt32(data.count)) + le16(nameData.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(offset)
            central += record + nameData
        }
        let centralOffset = UInt32(output.count)
        output += central
        output += le32(0x0605_4B50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count) + le32(UInt32(central.count)) + le32(centralOffset) + le16(0)
        return output
    }

    static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

/// In-memory registrar used to test activation logic without touching Core Text.
final class FakeRegistrar: FontRegistrar, @unchecked Sendable {
    private let lock = NSLock()
    var registered = Set<String>()
    var externallyRegistered = Set<String>()
    var activeNames: [String: String] = [:] // PostScript name -> path
    var failNextRegistration = false
    private(set) var unregisterCalls: [String] = []

    func register(_ url: URL) -> RegistrationResult {
        lock.lock(); defer { lock.unlock() }
        if failNextRegistration { failNextRegistration = false; return .failure(code: 104, message: "invalid") }
        if registered.contains(url.path) || externallyRegistered.contains(url.path) { return .alreadyRegistered }
        registered.insert(url.path)
        return .success
    }

    func unregister(_ url: URL) -> RegistrationResult {
        lock.lock(); defer { lock.unlock() }
        unregisterCalls.append(url.path)
        guard registered.remove(url.path) != nil else { return .notRegistered }
        return .success
    }

    func isRegistered(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return registered.contains(url.path) || externallyRegistered.contains(url.path)
    }

    func activeURL(forPostScriptName name: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        return activeNames[name].map { URL(fileURLWithPath: $0) }
    }

    func availablePostScriptNames() -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(activeNames.keys)
    }

    func availableFontPaths() -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        return registered.union(externallyRegistered)
    }
}

/// Mocked network layer for cloud-source tests.
final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    var responses: [String: Data] = [:]
    private(set) var requested: [URL] = []
    private let lock = NSLock()

    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        let match = lock.withLock {
            requested.append(url)
            return responses.first { url.absoluteString.hasPrefix($0.key) }?.value
        }
        guard let match else { throw NetworkError.badStatus(404) }
        return (match, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

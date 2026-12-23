import Foundation

/// Bounds-checked big-endian reader. Every accessor returns `nil` instead of trapping, so a
/// malformed or truncated table can never crash an import batch.
struct BinaryReader {
    let data: Data
    init(_ data: Data) { self.data = data }

    var count: Int { data.count }

    func u8(_ offset: Int) -> UInt8? {
        guard offset >= 0, offset < data.count else { return nil }
        return data[data.startIndex + offset]
    }
    func u16(_ offset: Int) -> UInt16? {
        guard let a = u8(offset), let b = u8(offset + 1) else { return nil }
        return UInt16(a) << 8 | UInt16(b)
    }
    func i16(_ offset: Int) -> Int16? { u16(offset).map { Int16(bitPattern: $0) } }
    func u32(_ offset: Int) -> UInt32? {
        guard let a = u16(offset), let b = u16(offset + 2) else { return nil }
        return UInt32(a) << 16 | UInt32(b)
    }
    func tag(_ offset: Int) -> String? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let bytes = data[(data.startIndex + offset)..<(data.startIndex + offset + 4)]
        return String(bytes: bytes, encoding: .ascii)
    }
    func bytes(_ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length >= 0, offset + length <= data.count else { return nil }
        return data[(data.startIndex + offset)..<(data.startIndex + offset + length)]
    }
}

/// Recognized container signatures, detected from the first bytes of a file independent of
/// its extension.
enum SFNTContainer: String, Sendable {
    case trueType, openTypeCFF, collection, woff, woff2, appleTrueType, unknown

    static func detect(_ header: Data) -> SFNTContainer {
        let reader = BinaryReader(header)
        guard let magic = reader.u32(0) else { return .unknown }
        switch magic {
        case 0x0001_0000: return .trueType
        case 0x4F54_544F: return .openTypeCFF   // 'OTTO'
        case 0x7474_6366: return .collection    // 'ttcf'
        case 0x774F_4646: return .woff          // 'wOFF'
        case 0x774F_4632: return .woff2         // 'wOF2'
        case 0x7472_7565: return .appleTrueType // 'true'
        default: return .unknown
        }
    }

    static func detect(fileAt url: URL) -> SFNTContainer {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unknown }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 4)) ?? Data()
        return detect(header)
    }
}

/// Parses OpenType layout tables. Used for feature discovery; tolerant of malformed input.
enum OpenTypeLayout {
    /// Returns the unique feature tags declared in a GSUB or GPOS table.
    static func featureTags(in table: Data?) -> [String] {
        guard let table, table.count >= 10 else { return [] }
        let reader = BinaryReader(table)
        guard let featureListOffset = reader.u16(6).map(Int.init), featureListOffset > 0,
              let featureCount = reader.u16(featureListOffset).map(Int.init) else { return [] }
        var tags: [String] = []
        var seen = Set<String>()
        // Cap the count so a corrupted table cannot cause a pathological loop.
        for index in 0..<min(featureCount, 2_048) {
            let recordOffset = featureListOffset + 2 + index * 6
            guard let tag = reader.tag(recordOffset) else { break }
            let printable = tag.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0x7F }
            guard printable, !tag.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            if seen.insert(tag).inserted { tags.append(tag) }
        }
        return tags
    }
}

/// Fields read directly from the OS/2 table.
struct OS2Info: Sendable, Equatable {
    var version: Int
    var weightClass: Int
    var widthClass: Int
    var fsType: Int
    var familyClass: Int
    var panose: [UInt8]
    var vendorID: String?
    var xHeight: Int?
    var capHeight: Int?
    var fsSelection: Int

    static func parse(_ table: Data?) -> OS2Info? {
        guard let table, table.count >= 68 else { return nil }
        let r = BinaryReader(table)
        guard let version = r.u16(0), let weight = r.u16(4), let width = r.u16(6), let fsType = r.u16(8) else { return nil }
        let familyClass = Int(r.i16(30) ?? 0)
        var panose: [UInt8] = []
        for i in 0..<10 { panose.append(r.u8(32 + i) ?? 0) }
        let vendor = r.tag(58)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        var xHeight: Int?
        var capHeight: Int?
        if version >= 2, table.count >= 90 {
            xHeight = r.i16(86).map(Int.init)
            capHeight = r.i16(88).map(Int.init)
        }
        return OS2Info(
            version: Int(version),
            weightClass: Int(weight),
            widthClass: Int(width),
            fsType: Int(fsType),
            familyClass: familyClass,
            panose: panose,
            vendorID: (vendor?.isEmpty ?? true) ? nil : vendor,
            xHeight: xHeight,
            capHeight: capHeight,
            fsSelection: Int(r.u16(62) ?? 0)
        )
    }

    /// Human-readable embedding permission derived from `fsType`.
    var embeddingDescription: String {
        if fsType & 0x0002 != 0 { return String(localized: "Restricted license embedding") }
        if fsType & 0x0004 != 0 { return String(localized: "Preview & print embedding") }
        if fsType & 0x0008 != 0 { return String(localized: "Editable embedding") }
        return String(localized: "Installable embedding")
    }
}

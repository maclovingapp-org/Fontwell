import Foundation

/// Rewrites the `name` table of a single-face SFNT (TrueType/OpenType) so that a disposable,
/// uniquely named copy of a font can be produced for tests.
enum SFNTRenamer {
    enum RenameError: Error { case notSFNT, truncated }

    static func rename(data: Data, family: String, style: String, postScriptName: String, version: String = "Version 1.000") throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 12 else { throw RenameError.truncated }
        func u16(_ o: Int) -> Int { Int(bytes[o]) << 8 | Int(bytes[o + 1]) }
        func u32(_ o: Int) -> UInt32 { UInt32(bytes[o]) << 24 | UInt32(bytes[o + 1]) << 16 | UInt32(bytes[o + 2]) << 8 | UInt32(bytes[o + 3]) }
        let sfntVersion = u32(0)
        guard sfntVersion == 0x00010000 || sfntVersion == 0x4F54544F || sfntVersion == 0x74727565 else { throw RenameError.notSFNT }
        let numTables = u16(4)
        guard bytes.count >= 12 + numTables * 16 else { throw RenameError.truncated }
        var tables: [(tag: UInt32, data: [UInt8])] = []
        for i in 0..<numTables {
            let rec = 12 + i * 16
            let tag = u32(rec)
            let offset = Int(u32(rec + 8)), length = Int(u32(rec + 12))
            guard offset + length <= bytes.count else { throw RenameError.truncated }
            tables.append((tag, Array(bytes[offset..<offset + length])))
        }
        let nameTag: UInt32 = 0x6E616D65, headTag: UInt32 = 0x68656164
        let full = style == "Regular" ? family : "\(family) \(style)"
        let unique = "\(postScriptName);\(version)"
        let names: [(Int, String)] = [(1, family), (2, style), (3, unique), (4, full), (5, version), (6, postScriptName)]
        tables.removeAll { $0.tag == nameTag }
        tables.append((nameTag, buildNameTable(names)))
        tables.sort { $0.tag < $1.tag }

        var out = [UInt8]()
        func w16(_ v: Int) { out += [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        func w32(_ v: UInt32) { out += [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        let n = tables.count
        var entrySelector = 0
        while (1 << (entrySelector + 1)) <= n { entrySelector += 1 }
        let searchRange = (1 << entrySelector) * 16
        w32(sfntVersion); w16(n); w16(searchRange); w16(entrySelector); w16(n * 16 - searchRange)
        var offset = 12 + n * 16
        var headOffset = -1
        var body = [UInt8]()
        var directory = [UInt8]()
        for t in tables {
            var d = t.data
            if t.tag == headTag, d.count >= 12 { d[8] = 0; d[9] = 0; d[10] = 0; d[11] = 0; headOffset = offset }
            let sum = checksum(d)
            directory += be32(t.tag) + be32(sum) + be32(UInt32(offset)) + be32(UInt32(d.count))
            body += d
            while body.count % 4 != 0 { body.append(0) }
            offset = 12 + n * 16 + body.count
        }
        out += directory + body
        if headOffset >= 0 {
            let adj = 0xB1B0AFBA &- checksum(out)
            let b = be32(adj)
            for k in 0..<4 { out[headOffset + 8 + k] = b[k] }
        }
        return Data(out)
    }

    private static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }

    private static func checksum(_ d: [UInt8]) -> UInt32 {
        var sum: UInt32 = 0
        var i = 0
        while i < d.count {
            var v: UInt32 = 0
            for k in 0..<4 { v = v << 8 | UInt32(i + k < d.count ? d[i + k] : 0) }
            sum = sum &+ v
            i += 4
        }
        return sum
    }

    private static func buildNameTable(_ names: [(Int, String)]) -> [UInt8] {
        var records = [(platform: Int, encoding: Int, language: Int, nameID: Int, data: [UInt8])]()
        for (id, s) in names {
            records.append((1, 0, 0, id, Array(s.unicodeScalars.map { $0.value < 128 ? UInt8($0.value) : UInt8(63) })))
            var utf16 = [UInt8]()
            for u in s.utf16 { utf16 += [UInt8(u >> 8), UInt8(u & 0xFF)] }
            records.append((3, 1, 0x409, id, utf16))
        }
        records.sort { ($0.platform, $0.encoding, $0.language, $0.nameID) < ($1.platform, $1.encoding, $1.language, $1.nameID) }
        var out = [UInt8]()
        func w16(_ v: Int) { out += [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        w16(0); w16(records.count); w16(6 + records.count * 12)
        var storage = [UInt8]()
        for r in records {
            w16(r.platform); w16(r.encoding); w16(r.language); w16(r.nameID); w16(r.data.count); w16(storage.count)
            storage += r.data
        }
        return out + storage
    }
}

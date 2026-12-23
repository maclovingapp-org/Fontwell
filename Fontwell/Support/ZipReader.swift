import Compression
import Foundation

/// A minimal, read-only ZIP reader for document parsing adapters (Office Open XML, Sketch).
/// Supports stored and deflated entries, bounds every size, and never follows paths outside the
/// archive (it only returns bytes in memory).
struct ZipReader {
    struct Entry: Sendable {
        var name: String
        var method: UInt16
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
    }

    enum ZipError: Error { case notZip, corrupt, unsupportedMethod(UInt16), tooLarge, missingEntry(String) }

    static let maxEntrySize = 64 * 1024 * 1024
    static let maxEntries = 20_000

    let data: Data
    let entries: [Entry]

    init(url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attributes[.size] as? Int, size > 512 * 1024 * 1024 { throw ZipError.tooLarge }
        try self.init(data: Data(contentsOf: url, options: [.mappedIfSafe]))
    }

    init(data: Data) throws {
        self.data = data
        let reader = BinaryReaderLE(data)
        // Locate End Of Central Directory within the last 64 KiB + 22 bytes.
        let minOffset = max(0, data.count - 65_557)
        var eocd = -1
        var position = data.count - 22
        while position >= minOffset {
            if reader.u32(position) == 0x0605_4B50 { eocd = position; break }
            position -= 1
        }
        guard eocd >= 0, let count = reader.u16(eocd + 10), let cdOffset = reader.u32(eocd + 16) else { throw ZipError.notZip }
        var entries: [Entry] = []
        var offset = Int(cdOffset)
        for _ in 0..<min(Int(count), Self.maxEntries) {
            guard reader.u32(offset) == 0x0201_4B50,
                  let method = reader.u16(offset + 10),
                  let compressed = reader.u32(offset + 20),
                  let uncompressed = reader.u32(offset + 24),
                  let nameLength = reader.u16(offset + 28),
                  let extraLength = reader.u16(offset + 30),
                  let commentLength = reader.u16(offset + 32),
                  let localOffset = reader.u32(offset + 42),
                  let nameData = reader.bytes(offset + 46, Int(nameLength)) else { throw ZipError.corrupt }
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            entries.append(Entry(name: name, method: method, compressedSize: Int(compressed), uncompressedSize: Int(uncompressed), localHeaderOffset: Int(localOffset)))
            offset += 46 + Int(nameLength) + Int(extraLength) + Int(commentLength)
        }
        self.entries = entries
    }

    func entry(named name: String) -> Entry? { entries.first { $0.name == name } }

    func extract(_ name: String) throws -> Data {
        guard let entry = entry(named: name) else { throw ZipError.missingEntry(name) }
        return try extract(entry)
    }

    func extract(_ entry: Entry) throws -> Data {
        guard entry.uncompressedSize <= Self.maxEntrySize, entry.compressedSize <= Self.maxEntrySize else { throw ZipError.tooLarge }
        let reader = BinaryReaderLE(data)
        let header = entry.localHeaderOffset
        guard reader.u32(header) == 0x0403_4B50,
              let nameLength = reader.u16(header + 26),
              let extraLength = reader.u16(header + 28) else { throw ZipError.corrupt }
        let start = header + 30 + Int(nameLength) + Int(extraLength)
        guard let payload = reader.bytes(start, entry.compressedSize) else { throw ZipError.corrupt }
        switch entry.method {
        case 0:
            return payload
        case 8:
            return try Self.inflate(payload, expectedSize: entry.uncompressedSize)
        default:
            throw ZipError.unsupportedMethod(entry.method)
        }
    }

    static func inflate(_ payload: Data, expectedSize: Int) throws -> Data {
        let capacity = max(expectedSize, 64)
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { outBuffer -> Int in
            payload.withUnsafeBytes { inBuffer -> Int in
                guard let outBase = outBuffer.bindMemory(to: UInt8.self).baseAddress,
                      let inBase = inBuffer.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(outBase, capacity, inBase, payload.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 || expectedSize == 0 else { throw ZipError.corrupt }
        output.count = written
        return output
    }
}

/// Little-endian bounds-checked reader used by the ZIP parser.
struct BinaryReaderLE {
    let data: Data
    init(_ data: Data) { self.data = data }
    func u16(_ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let base = data.startIndex + offset
        return UInt16(data[base]) | UInt16(data[base + 1]) << 8
    }
    func u32(_ offset: Int) -> UInt32? {
        guard let low = u16(offset), let high = u16(offset + 2) else { return nil }
        return UInt32(low) | UInt32(high) << 16
    }
    func bytes(_ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length >= 0, offset + length <= data.count else { return nil }
        return data[(data.startIndex + offset)..<(data.startIndex + offset + length)]
    }
}

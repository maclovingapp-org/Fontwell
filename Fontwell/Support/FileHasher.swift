import CryptoKit
import Foundation

/// Streaming SHA-256 of a file. Reads in bounded chunks so very large fonts (for example colour
/// emoji collections) never load fully into memory.
enum FileHasher {
    static func sha256(of url: URL, chunkSize: Int = 1 << 20) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try autoreleasepool { try handle.read(upToCount: chunkSize) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Atomic, backup-aware JSON persistence used for small state files (activation journal,
/// portable library records). Writes go to a temporary file in the same directory and are then
/// swapped into place, so readers never observe a half-written file.
enum AtomicFile {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func write<T: Encodable>(_ value: T, to url: URL, keepBackup: Bool = false) throws {
        let data = try encoder.encode(value)
        try write(data, to: url, keepBackup: keepBackup)
    }

    static func write(_ data: Data, to url: URL, keepBackup: Bool = false) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if keepBackup, fm.fileExists(atPath: url.path) {
            let backup = url.appendingPathExtension("bak")
            try? fm.removeItem(at: backup)
            try? fm.copyItem(at: url, to: backup)
        }
        try data.write(to: url, options: [.atomic])
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL, recoverFromBackup: Bool = false) throws -> T {
        do {
            let data = try Data(contentsOf: url)
            return try decoder.decode(type, from: data)
        } catch {
            let backup = url.appendingPathExtension("bak")
            if recoverFromBackup, let data = try? Data(contentsOf: backup), let value = try? decoder.decode(type, from: data) {
                Log.persistence.error("Recovered \(url.lastPathComponent, privacy: .public) from backup after read failure")
                return value
            }
            throw error
        }
    }
}

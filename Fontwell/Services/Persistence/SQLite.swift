import Foundation
import SQLite3

/// Errors raised by the thin SQLite wrapper.
struct SQLiteError: Error, CustomStringConvertible {
    var code: Int32
    var message: String
    var description: String { "SQLite error \(code): \(message)" }
    /// SQLITE_CORRUPT or SQLITE_NOTADB (extended codes keep the primary code in the low byte).
    var isDamage: Bool { [SQLITE_CORRUPT, SQLITE_NOTADB].contains(code & 0xFF) }
}

/// A value bindable to a SQLite statement.
enum SQLiteValue: Sendable, Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

protocol SQLiteBindable {
    var sqliteValue: SQLiteValue { get }
}

extension Int: SQLiteBindable { var sqliteValue: SQLiteValue { .int(Int64(self)) } }
extension Int64: SQLiteBindable { var sqliteValue: SQLiteValue { .int(self) } }
extension Double: SQLiteBindable { var sqliteValue: SQLiteValue { .double(self) } }
extension Bool: SQLiteBindable { var sqliteValue: SQLiteValue { .int(self ? 1 : 0) } }
extension String: SQLiteBindable { var sqliteValue: SQLiteValue { .text(self) } }
extension Data: SQLiteBindable { var sqliteValue: SQLiteValue { .blob(self) } }
extension UUID: SQLiteBindable { var sqliteValue: SQLiteValue { .text(uuidString) } }
extension Date: SQLiteBindable { var sqliteValue: SQLiteValue { .double(timeIntervalSince1970) } }
extension Optional: SQLiteBindable where Wrapped: SQLiteBindable {
    var sqliteValue: SQLiteValue {
        switch self {
        case .none: .null
        case .some(let value): value.sqliteValue
        }
    }
}

/// A row returned from a query. Column access is by name.
struct SQLiteRow: Sendable {
    fileprivate var values: [String: SQLiteValue]

    subscript(_ column: String) -> SQLiteValue { values[column] ?? .null }

    func string(_ column: String) -> String? {
        switch values[column] {
        case .text(let s): s
        case .int(let i): String(i)
        case .double(let d): String(d)
        default: nil
        }
    }
    func int(_ column: String) -> Int? {
        switch values[column] {
        case .int(let i): Int(i)
        case .double(let d): Int(d)
        case .text(let s): Int(s)
        default: nil
        }
    }
    func double(_ column: String) -> Double? {
        switch values[column] {
        case .int(let i): Double(i)
        case .double(let d): d
        case .text(let s): Double(s)
        default: nil
        }
    }
    func bool(_ column: String) -> Bool { (int(column) ?? 0) != 0 }
    func data(_ column: String) -> Data? {
        switch values[column] {
        case .blob(let d): d
        case .text(let s): Data(s.utf8)
        default: nil
        }
    }
    func uuid(_ column: String) -> UUID? { string(column).flatMap(UUID.init(uuidString:)) }
    func date(_ column: String) -> Date? { double(column).map(Date.init(timeIntervalSince1970:)) }
}

/// Minimal, synchronous SQLite connection. It is not thread-safe by itself; it is owned and
/// serialized by an actor (`CatalogDatabase`).
final class SQLiteConnection {
    private var handle: OpaquePointer?
    private var statementCache: [String: OpaquePointer] = [:]
    let path: String

    init(path: String) throws {
        self.path = path
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db)
            throw SQLiteError(code: rc, message: message)
        }
        handle = db
        sqlite3_busy_timeout(db, 3_000)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA synchronous=NORMAL;")
        try execute("PRAGMA foreign_keys=ON;")
    }

    deinit {
        for (_, statement) in statementCache { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    var userVersion: Int {
        get { (try? query("PRAGMA user_version;").first?.int("user_version")) ?? 0 }
    }

    func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version);")
    }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &error)
        if rc != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(error)
            throw SQLiteError(code: rc, message: message)
        }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let cached = statementCache[sql] {
            sqlite3_reset(cached)
            sqlite3_clear_bindings(cached)
            return cached
        }
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard rc == SQLITE_OK, let statement else {
            throw SQLiteError(code: rc, message: String(cString: sqlite3_errmsg(handle)))
        }
        statementCache[sql] = statement
        return statement
    }

    private func bind(_ values: [SQLiteValue], to statement: OpaquePointer) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let rc: Int32
            switch value {
            case .null: rc = sqlite3_bind_null(statement, position)
            case .int(let v): rc = sqlite3_bind_int64(statement, position, v)
            case .double(let v): rc = sqlite3_bind_double(statement, position, v)
            case .text(let v): rc = sqlite3_bind_text(statement, position, v, -1, transient)
            case .blob(let v):
                rc = v.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, position, buffer.baseAddress, Int32(buffer.count), transient)
                }
            }
            guard rc == SQLITE_OK else { throw SQLiteError(code: rc, message: String(cString: sqlite3_errmsg(handle))) }
        }
    }

    @discardableResult
    func run(_ sql: String, _ values: [SQLiteBindable] = []) throws -> Int {
        let statement = try prepared(sql)
        try bind(values.map(\.sqliteValue), to: statement)
        let rc = sqlite3_step(statement)
        defer { sqlite3_reset(statement) }
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw SQLiteError(code: rc, message: String(cString: sqlite3_errmsg(handle)))
        }
        return Int(sqlite3_changes(handle))
    }

    func query(_ sql: String, _ values: [SQLiteBindable] = []) throws -> [SQLiteRow] {
        let statement = try prepared(sql)
        try bind(values.map(\.sqliteValue), to: statement)
        defer { sqlite3_reset(statement) }
        var rows: [SQLiteRow] = []
        let columnCount = sqlite3_column_count(statement)
        var names: [String] = []
        for i in 0..<columnCount { names.append(String(cString: sqlite3_column_name(statement, i))) }
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw SQLiteError(code: rc, message: String(cString: sqlite3_errmsg(handle))) }
            var values: [String: SQLiteValue] = [:]
            values.reserveCapacity(Int(columnCount))
            for i in 0..<columnCount {
                let name = names[Int(i)]
                switch sqlite3_column_type(statement, i) {
                case SQLITE_INTEGER: values[name] = .int(sqlite3_column_int64(statement, i))
                case SQLITE_FLOAT: values[name] = .double(sqlite3_column_double(statement, i))
                case SQLITE_TEXT:
                    if let text = sqlite3_column_text(statement, i) { values[name] = .text(String(cString: text)) }
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, i))
                    if let bytes = sqlite3_column_blob(statement, i), count > 0 {
                        values[name] = .blob(Data(bytes: bytes, count: count))
                    } else {
                        values[name] = .blob(Data())
                    }
                default: values[name] = .null
                }
            }
            rows.append(SQLiteRow(values: values))
        }
        return rows
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let result = try body()
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }
}

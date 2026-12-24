import Foundation

/// Local, migration-safe index of discovered fonts plus user organization data (tags, favorites,
/// usage, smart filters, App Sets, referenced folders). Font binaries are never stored here.
///
/// Schema changes are applied as ordered migrations keyed by `PRAGMA user_version`.
actor CatalogDatabase {
    static let currentSchemaVersion = 2

    private let connection: SQLiteConnection
    let url: URL

    init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        connection = try SQLiteConnection(path: url.path)
        try Self.migrate(connection)
    }

    /// A database that lives only in memory, for a session in which the real one can't be opened.
    init(inMemory: Void) throws {
        url = URL(fileURLWithPath: "/dev/null")
        connection = try SQLiteConnection(path: ":memory:")
        try Self.migrate(connection)
    }

    enum OpenProblem: Sendable, Equatable {
        /// The file was damaged: it was set aside and a new one started.
        case replacedDamaged(URL)
        /// The file couldn't be opened for another reason (disk full, locked, no access). It was
        /// left alone and this session's changes stay in memory.
        case temporary(String)
    }

    /// Opens the database. The file holds tags, favorites and App Sets as well as the index, so it
    /// is only replaced when SQLite says it is damaged, never because of a passing problem.
    static func open(at url: URL) -> (database: CatalogDatabase, problem: OpenProblem?) {
        do {
            return (try CatalogDatabase(url: url), nil)
        } catch {
            Log.persistence.error("Catalog database unavailable: \(String(describing: error), privacy: .public)")
            if let error = error as? SQLiteError, error.isDamage {
                let damaged = url.appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970))")
                // The write-ahead log belongs to the damaged file; left behind, SQLite would replay it into the new one.
                for suffix in ["", "-wal", "-shm"] {
                    try? FileManager.default.moveItem(atPath: url.path + suffix, toPath: damaged.path + suffix)
                }
                if let fresh = try? CatalogDatabase(url: url) { return (fresh, .replacedDamaged(damaged)) }
            }
            // An empty in-memory database needs neither disk space nor file access.
            return (try! CatalogDatabase(inMemory: ()), .temporary(String(describing: error)))
        }
    }

    /// Ordered migrations. Never edit an existing step; append a new one.
    static let migrations: [(version: Int, sql: String)] = [
        (1, """
        CREATE TABLE IF NOT EXISTS files (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            location TEXT NOT NULL,
            format TEXT NOT NULL,
            size INTEGER NOT NULL,
            mtime REAL NOT NULL,
            sha256 TEXT,
            face_count INTEGER NOT NULL DEFAULT 0,
            issue TEXT,
            date_added REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS files_location ON files(location);
        CREATE INDEX IF NOT EXISTS files_sha ON files(sha256);
        CREATE TABLE IF NOT EXISTS faces (
            id TEXT PRIMARY KEY,
            file_id TEXT NOT NULL REFERENCES files(id) ON DELETE CASCADE,
            face_index INTEGER NOT NULL,
            ps_name TEXT NOT NULL,
            family TEXT NOT NULL,
            style TEXT NOT NULL,
            full_name TEXT NOT NULL,
            version TEXT,
            designer TEXT,
            manufacturer TEXT,
            license_summary TEXT,
            has_license INTEGER NOT NULL DEFAULT 0,
            category TEXT NOT NULL,
            weight INTEGER NOT NULL,
            width INTEGER NOT NULL,
            slant REAL NOT NULL,
            italic INTEGER NOT NULL,
            mono INTEGER NOT NULL,
            variable INTEGER NOT NULL,
            color INTEGER NOT NULL,
            axes TEXT,
            glyphs INTEGER NOT NULL,
            xheight REAL,
            scripts TEXT,
            languages TEXT,
            features TEXT,
            icon INTEGER NOT NULL DEFAULT 0,
            details TEXT,
            UNIQUE(file_id, face_index)
        );
        CREATE INDEX IF NOT EXISTS faces_ps ON faces(ps_name);
        CREATE INDEX IF NOT EXISTS faces_family ON faces(family);
        CREATE TABLE IF NOT EXISTS tags (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            parent_id TEXT,
            sort INTEGER NOT NULL DEFAULT 0,
            color TEXT
        );
        CREATE TABLE IF NOT EXISTS tag_assignments (
            tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
            face_key TEXT NOT NULL,
            PRIMARY KEY(tag_id, face_key)
        );
        CREATE TABLE IF NOT EXISTS favorites (
            face_key TEXT PRIMARY KEY,
            added REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS usage (
            face_key TEXT PRIMARY KEY,
            count INTEGER NOT NULL DEFAULT 0,
            last_used REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS kv (
            key TEXT PRIMARY KEY,
            value BLOB NOT NULL
        );
        """),
        (2, """
        CREATE TABLE IF NOT EXISTS category_overrides (
            face_key TEXT PRIMARY KEY,
            category TEXT NOT NULL
        );
        """),
    ]

    static func migrate(_ connection: SQLiteConnection) throws {
        let current = connection.userVersion
        guard current < currentSchemaVersion else { return }
        for migration in migrations where migration.version > current {
            try connection.transaction {
                try connection.execute(migration.sql)
                try connection.setUserVersion(migration.version)
            }
            Log.persistence.info("Migrated catalog schema to v\(migration.version)")
        }
    }

    var schemaVersion: Int { connection.userVersion }

    // MARK: Files & faces

    struct StoredFileState: Sendable {
        var id: UUID
        var size: Int64
        var mtime: Double
        var sha256: String?
        var location: FontLocation
        var dateAdded: Date
    }

    func loadCatalog() throws -> (files: [FontFile], faces: [FontFace]) {
        let fileRows = try connection.query("SELECT * FROM files")
        var files: [FontFile] = []
        var fileByID: [UUID: (FontFile, Date)] = [:]
        files.reserveCapacity(fileRows.count)
        for row in fileRows {
            guard let id = row.uuid("id"), let path = row.string("path") else { continue }
            let file = FontFile(
                id: id,
                url: URL(fileURLWithPath: path),
                location: FontLocation(storageKey: row.string("location") ?? "external"),
                format: FontFormat(rawValue: row.string("format") ?? "") ?? .unknown,
                size: Int64(row.int("size") ?? 0),
                modified: row.date("mtime") ?? Date(),
                sha256: row.string("sha256"),
                faceCount: row.int("face_count") ?? 0,
                issue: row.string("issue").flatMap(FontFileIssue.init(rawValue:))
            )
            files.append(file)
            fileByID[id] = (file, row.date("date_added") ?? Date())
        }
        let faceRows = try connection.query("SELECT id, file_id, face_index, ps_name, family, style, full_name, version, designer, manufacturer, license_summary, has_license, category, weight, width, slant, italic, mono, variable, color, axes, glyphs, xheight, scripts, languages, features, icon FROM faces")
        var faces: [FontFace] = []
        faces.reserveCapacity(faceRows.count)
        let decoder = JSONDecoder()
        for row in faceRows {
            guard let id = row.uuid("id"), let fileID = row.uuid("file_id"), let (file, added) = fileByID[fileID] else { continue }
            let axes = row.data("axes").flatMap { try? decoder.decode([VariationAxis].self, from: $0) } ?? []
            faces.append(FontFace(
                id: id,
                fileID: fileID,
                faceIndex: row.int("face_index") ?? 0,
                fileURL: file.url,
                location: file.location,
                format: file.format,
                postScriptName: row.string("ps_name") ?? "",
                familyName: row.string("family") ?? "",
                styleName: row.string("style") ?? "",
                fullName: row.string("full_name") ?? "",
                version: row.string("version"),
                designer: row.string("designer"),
                manufacturer: row.string("manufacturer"),
                licenseSummary: row.string("license_summary"),
                hasLicenseText: row.bool("has_license"),
                category: FontCategory(rawValue: row.string("category") ?? "") ?? .other,
                weightClass: row.int("weight") ?? 400,
                widthClass: row.int("width") ?? 5,
                slant: row.double("slant") ?? 0,
                isItalic: row.bool("italic"),
                isMonospaced: row.bool("mono"),
                isVariable: row.bool("variable"),
                isColor: row.bool("color"),
                axes: axes,
                glyphCount: row.int("glyphs") ?? 0,
                xHeightRatio: row.double("xheight"),
                scripts: Self.split(row.string("scripts")),
                languages: Self.split(row.string("languages")),
                featureTags: Self.split(row.string("features")),
                isIconFont: row.bool("icon"),
                fingerprint: file.sha256,
                fileSize: file.size,
                dateAdded: added,
                dateModified: file.modified
            ))
        }
        return (files, faces)
    }

    private static func split(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: ",").map(String.init)
    }

    func storedFileStates() throws -> [String: StoredFileState] {
        var result: [String: StoredFileState] = [:]
        for row in try connection.query("SELECT id, path, size, mtime, sha256, location, date_added FROM files") {
            guard let id = row.uuid("id"), let path = row.string("path") else { continue }
            result[path] = StoredFileState(
                id: id,
                size: Int64(row.int("size") ?? 0),
                mtime: row.double("mtime") ?? 0,
                sha256: row.string("sha256"),
                location: FontLocation(storageKey: row.string("location") ?? "external"),
                dateAdded: row.date("date_added") ?? Date()
            )
        }
        return result
    }

    /// Existing face IDs for a file keyed by PostScript name, so re-indexing a changed file keeps
    /// face identity (and therefore user organization) stable.
    func faceIDs(forFile fileID: UUID) throws -> [String: UUID] {
        var result: [String: UUID] = [:]
        for row in try connection.query("SELECT id, ps_name, face_index FROM faces WHERE file_id = ?", [fileID]) {
            if let id = row.uuid("id"), let ps = row.string("ps_name") { result["\(ps)#\(row.int("face_index") ?? 0)"] = id }
        }
        return result
    }

    func upsert(file: FontFile, dateAdded: Date, faces: [FontFace], details: [UUID: FontFaceDetails]) throws {
        let encoder = JSONEncoder()
        try connection.transaction {
            try connection.run("""
            INSERT INTO files (id, path, location, format, size, mtime, sha256, face_count, issue, date_added)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(path) DO UPDATE SET id = excluded.id, location = excluded.location, format = excluded.format, size = excluded.size,
                mtime = excluded.mtime, sha256 = excluded.sha256, face_count = excluded.face_count, issue = excluded.issue
            """, [file.id, file.url.path, file.location.storageKey, file.format.rawValue, file.size, file.modified.timeIntervalSince1970, file.sha256, file.faceCount, file.issue?.rawValue, dateAdded])
            try connection.run("DELETE FROM faces WHERE file_id = ?", [file.id])
            for face in faces {
                let axes = (try? encoder.encode(face.axes)).flatMap { String(data: $0, encoding: .utf8) }
                let detailJSON = details[face.id].flatMap { try? encoder.encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
                try connection.run("""
                INSERT OR REPLACE INTO faces (id, file_id, face_index, ps_name, family, style, full_name, version, designer, manufacturer, license_summary, has_license, category, weight, width, slant, italic, mono, variable, color, axes, glyphs, xheight, scripts, languages, features, icon, details)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [
                    face.id, file.id, face.faceIndex, face.postScriptName, face.familyName, face.styleName, face.fullName,
                    face.version, face.designer, face.manufacturer, face.licenseSummary, face.hasLicenseText,
                    face.category.rawValue, face.weightClass, face.widthClass, face.slant, face.isItalic, face.isMonospaced,
                    face.isVariable, face.isColor, axes, face.glyphCount, face.xHeightRatio,
                    face.scripts.joined(separator: ","), face.languages.joined(separator: ","), face.featureTags.joined(separator: ","),
                    face.isIconFont, detailJSON,
                ])
            }
        }
    }

    func deleteFiles(_ ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        try connection.transaction {
            for id in ids { try connection.run("DELETE FROM files WHERE id = ?", [id]) }
        }
    }

    func deleteFiles(atPaths paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try connection.transaction {
            for path in paths { try connection.run("DELETE FROM files WHERE path = ?", [path]) }
        }
    }

    func deleteFiles(location: FontLocation) throws {
        try connection.run("DELETE FROM files WHERE location = ?", [location.storageKey])
    }

    func details(for faceID: UUID) throws -> FontFaceDetails? {
        guard let json = try connection.query("SELECT details FROM faces WHERE id = ?", [faceID]).first?.data("details") else { return nil }
        return try? JSONDecoder().decode(FontFaceDetails.self, from: json)
    }

    func wipeIndex() throws {
        try connection.transaction {
            try connection.run("DELETE FROM faces")
            try connection.run("DELETE FROM files")
        }
    }

    func counts() throws -> (files: Int, faces: Int) {
        let files = try connection.query("SELECT COUNT(*) AS n FROM files").first?.int("n") ?? 0
        let faces = try connection.query("SELECT COUNT(*) AS n FROM faces").first?.int("n") ?? 0
        return (files, faces)
    }

    // MARK: Organization

    func loadTags() throws -> [Tag] {
        try connection.query("SELECT * FROM tags ORDER BY sort, name").compactMap { row in
            guard let id = row.uuid("id"), let name = row.string("name") else { return nil }
            return Tag(id: id, name: name, parentID: row.uuid("parent_id"), sortIndex: row.int("sort") ?? 0, colorName: row.string("color"))
        }
    }

    func saveTag(_ tag: Tag) throws {
        // Not INSERT OR REPLACE: replacing deletes the old row first, and that cascades to every
        // assignment of the tag.
        try connection.run("""
        INSERT INTO tags (id, name, parent_id, sort, color) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET name = excluded.name, parent_id = excluded.parent_id, sort = excluded.sort, color = excluded.color
        """, [tag.id, tag.name, tag.parentID, tag.sortIndex, tag.colorName])
    }

    func deleteTag(_ id: UUID) throws {
        try connection.run("DELETE FROM tags WHERE id = ?", [id])
    }

    func loadTagAssignments() throws -> [FaceKey: Set<UUID>] {
        var result: [FaceKey: Set<UUID>] = [:]
        for row in try connection.query("SELECT tag_id, face_key FROM tag_assignments") {
            guard let tag = row.uuid("tag_id"), let key = row.string("face_key") else { continue }
            result[FaceKey(storageString: key), default: []].insert(tag)
        }
        return result
    }

    func setTagAssignments(_ tagIDs: Set<UUID>, for key: FaceKey) throws {
        try connection.transaction {
            try connection.run("DELETE FROM tag_assignments WHERE face_key = ?", [key.storageString])
            for tag in tagIDs {
                try connection.run("INSERT OR IGNORE INTO tag_assignments (tag_id, face_key) VALUES (?, ?)", [tag, key.storageString])
            }
        }
    }

    func loadFavorites() throws -> [FaceKey: Date] {
        var result: [FaceKey: Date] = [:]
        for row in try connection.query("SELECT face_key, added FROM favorites") {
            if let key = row.string("face_key") { result[FaceKey(storageString: key)] = row.date("added") ?? Date() }
        }
        return result
    }

    func setFavorite(_ key: FaceKey, _ isFavorite: Bool) throws {
        if isFavorite {
            try connection.run("INSERT OR REPLACE INTO favorites (face_key, added) VALUES (?, ?)", [key.storageString, Date()])
        } else {
            try connection.run("DELETE FROM favorites WHERE face_key = ?", [key.storageString])
        }
    }

    struct Usage: Sendable, Hashable, Codable {
        var count: Int
        var lastUsed: Date
    }

    func loadUsage() throws -> [FaceKey: Usage] {
        var result: [FaceKey: Usage] = [:]
        for row in try connection.query("SELECT face_key, count, last_used FROM usage") {
            if let key = row.string("face_key") { result[FaceKey(storageString: key)] = Usage(count: row.int("count") ?? 0, lastUsed: row.date("last_used") ?? Date()) }
        }
        return result
    }

    func recordUse(_ keys: [FaceKey], at date: Date = Date()) throws {
        try connection.transaction {
            for key in keys {
                try connection.run("""
                INSERT INTO usage (face_key, count, last_used) VALUES (?, 1, ?)
                ON CONFLICT(face_key) DO UPDATE SET count = count + 1, last_used = excluded.last_used
                """, [key.storageString, date])
            }
        }
    }

    func loadCategoryOverrides() throws -> [FaceKey: FontCategory] {
        var result: [FaceKey: FontCategory] = [:]
        for row in try connection.query("SELECT face_key, category FROM category_overrides") {
            if let key = row.string("face_key"), let category = row.string("category").flatMap(FontCategory.init(rawValue:)) {
                result[FaceKey(storageString: key)] = category
            }
        }
        return result
    }

    func setCategoryOverride(_ category: FontCategory?, for key: FaceKey) throws {
        if let category {
            try connection.run("INSERT OR REPLACE INTO category_overrides (face_key, category) VALUES (?, ?)", [key.storageString, category.rawValue])
        } else {
            try connection.run("DELETE FROM category_overrides WHERE face_key = ?", [key.storageString])
        }
    }

    /// Moves user metadata from an old key to a new key (for example when a font file at the
    /// same path is updated to a new version).
    func migrateMetadata(from old: FaceKey, to new: FaceKey) throws {
        guard old != new else { return }
        try connection.transaction {
            try connection.run("UPDATE OR IGNORE tag_assignments SET face_key = ? WHERE face_key = ?", [new.storageString, old.storageString])
            try connection.run("UPDATE OR IGNORE favorites SET face_key = ? WHERE face_key = ?", [new.storageString, old.storageString])
            try connection.run("UPDATE OR IGNORE usage SET face_key = ? WHERE face_key = ?", [new.storageString, old.storageString])
            try connection.run("UPDATE OR IGNORE category_overrides SET face_key = ? WHERE face_key = ?", [new.storageString, old.storageString])
        }
    }

    // MARK: Key-value JSON documents

    func value<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = try? connection.query("SELECT value FROM kv WHERE key = ?", [key]).first?.data("value") else { return nil }
        return try? AtomicFile.decoder.decode(type, from: data)
    }

    func setValue<T: Encodable>(_ value: T, forKey key: String) throws {
        let data = try AtomicFile.encoder.encode(value)
        try connection.run("INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)", [key, data])
    }

    func removeValue(forKey key: String) throws {
        try connection.run("DELETE FROM kv WHERE key = ?", [key])
    }
}

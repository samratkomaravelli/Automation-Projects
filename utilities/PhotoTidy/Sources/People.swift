import Foundation
import SQLite3

struct Person: Identifiable, Hashable {
    let id: String          // Photos' person UUID
    let name: String?       // nil if you haven't named them
    var photos: Int
    // Key face, for the picture: asset UUID and face position (0-1, origin bottom-left).
    let faceAsset: String?
    let centerX: Double, centerY: Double, size: Double
}

/// People from the Photos library: everyone you've named or confirmed in Photos › People.
/// PhotoKit has no public People API, so this reads a snapshot (an instant APFS clone) of the
/// library database. Photos itself is never touched. Needs Full Disk Access on some Macs.
struct PeopleIndex {
    var peopleByAsset: [String: Set<String>] = [:]   // asset UUID -> person ids
    var people: [Person] = []                        // most photos first
    var byId: [String: Person] = [:]

    var namedCount: Int { people.filter { $0.name != nil }.count }

    enum LoadError: Error { case noAccess, unreadable(String) }

    static var libraryDB: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures/Photos Library.photoslibrary/database/Photos.sqlite")
    }

    static func load() throws -> PeopleIndex {
        let fm = FileManager.default
        let src = libraryDB
        guard fm.isReadableFile(atPath: src.path) else { throw LoadError.noAccess }

        let tmp = fm.temporaryDirectory.appendingPathComponent("phototidy-people-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let db = tmp.appendingPathComponent("Photos.sqlite")
        do {
            try fm.copyItem(at: src, to: db)
            for ext in ["-wal", "-shm"] {
                let side = URL(fileURLWithPath: src.path + ext)
                if fm.fileExists(atPath: side.path) { try? fm.copyItem(at: side, to: URL(fileURLWithPath: db.path + ext)) }
            }
        } catch {
            throw LoadError.noAccess
        }

        var handle: OpaquePointer?
        guard sqlite3_open_v2(db.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let h = handle else {
            throw LoadError.unreadable("Couldn't open the Photos database copy")
        }
        defer { sqlite3_close(h) }

        // Column names differ between macOS versions.
        let faceCols = columns(h, "ZDETECTEDFACE")
        let assetCol = faceCols.contains("ZASSETFORFACE") ? "ZASSETFORFACE" : "ZASSET"
        let personCol = faceCols.contains("ZPERSONFORFACE") ? "ZPERSONFORFACE" : "ZPERSON"
        guard faceCols.contains(assetCol), faceCols.contains(personCol) else {
            throw LoadError.unreadable("This version of Photos stores people differently")
        }

        let named = "COALESCE(NULLIF(p.ZFULLNAME, ''), NULLIF(p.ZDISPLAYNAME, ''))"
        let include = "(\(named) IS NOT NULL OR p.ZVERIFIEDTYPE > 0) AND p.ZTYPE >= 0"
        let hasKeyFace = columns(h, "ZPERSON").contains("ZKEYFACE")
        let bestFace = "(SELECT f2.Z_PK FROM ZDETECTEDFACE f2 WHERE f2.\(personCol) = p.Z_PK AND COALESCE(f2.ZHIDDEN, 0) = 0 ORDER BY f2.ZQUALITY DESC LIMIT 1)"
        let faceRef = hasKeyFace ? "COALESCE(p.ZKEYFACE, \(bestFace))" : bestFace

        var out = PeopleIndex()
        var list: [String: Person] = [:]
        try query(h, """
            SELECT p.ZPERSONUUID, \(named), a.ZUUID, f.ZCENTERX, f.ZCENTERY, f.ZSIZE
            FROM ZPERSON p
            LEFT JOIN ZDETECTEDFACE f ON f.Z_PK = \(faceRef)
            LEFT JOIN ZASSET a ON a.Z_PK = f.\(assetCol)
            WHERE \(include) AND p.ZPERSONUUID IS NOT NULL
            """) { row in
            guard let id = row.text(0) else { return }
            list[id] = Person(id: id, name: row.text(1), photos: 0, faceAsset: row.text(2),
                              centerX: row.double(3), centerY: row.double(4), size: row.double(5))
        }
        try query(h, """
            SELECT a.ZUUID, p.ZPERSONUUID
            FROM ZDETECTEDFACE f
            JOIN ZASSET a ON a.Z_PK = f.\(assetCol)
            JOIN ZPERSON p ON p.Z_PK = f.\(personCol)
            WHERE \(include) AND COALESCE(f.ZHIDDEN, 0) = 0
            """) { row in
            guard let u = row.text(0), let pid = row.text(1) else { return }
            out.peopleByAsset[u, default: []].insert(pid)
        }
        var tally: [String: Int] = [:]
        for ids in out.peopleByAsset.values { for i in ids { tally[i, default: 0] += 1 } }
        for (id, var p) in list { p.photos = tally[id] ?? 0; list[id] = p }
        out.people = list.values.filter { $0.photos > 0 }
            .sorted { ($0.name != nil ? 1 : 0, $0.photos) > ($1.name != nil ? 1 : 0, $1.photos) }
        out.byId = Dictionary(uniqueKeysWithValues: out.people.map { ($0.id, $0) })
        return out
    }

    struct Row {
        let stmt: OpaquePointer?
        func text(_ i: Int32) -> String? { sqlite3_column_text(stmt, i).map { String(cString: $0) } }
        func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
    }

    private static func query(_ h: OpaquePointer, _ sql: String, _ each: (Row) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LoadError.unreadable(String(cString: sqlite3_errmsg(h)))
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW { each(Row(stmt: stmt)) }
    }

    private static func columns(_ h: OpaquePointer, _ table: String) -> Set<String> {
        var stmt: OpaquePointer?
        var out = Set<String>()
        guard sqlite3_prepare_v2(h, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK else { return out }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) { out.insert(String(cString: c)) }
        }
        return out
    }
}

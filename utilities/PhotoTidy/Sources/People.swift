import Foundation
import SQLite3

/// Named people from the Photos library. PhotoKit has no public People API, so this reads
/// a snapshot (an instant APFS clone) of the library database, read-only. Photos itself is
/// never touched. Needs Full Disk Access on some Macs.
struct PeopleIndex {
    var namesByAsset: [String: Set<String>] = [:]   // asset UUID -> names
    var counts: [(name: String, photos: Int)] = []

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

        let sql = """
        SELECT a.ZUUID, COALESCE(NULLIF(p.ZFULLNAME, ''), p.ZDISPLAYNAME)
        FROM ZDETECTEDFACE f
        JOIN ZASSET a ON a.Z_PK = f.\(assetCol)
        JOIN ZPERSON p ON p.Z_PK = f.\(personCol)
        WHERE COALESCE(NULLIF(p.ZFULLNAME, ''), p.ZDISPLAYNAME, '') <> ''
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(h, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LoadError.unreadable(String(cString: sqlite3_errmsg(h)))
        }
        defer { sqlite3_finalize(stmt) }

        var out = PeopleIndex()
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let u = sqlite3_column_text(stmt, 0), let n = sqlite3_column_text(stmt, 1) else { continue }
            out.namesByAsset[String(cString: u), default: []].insert(String(cString: n))
        }
        var tally: [String: Int] = [:]
        for names in out.namesByAsset.values { for n in names { tally[n, default: 0] += 1 } }
        out.counts = tally.map { ($0.key, $0.value) }.sorted { $0.photos > $1.photos }
        return out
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

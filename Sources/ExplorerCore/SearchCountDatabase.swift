import Foundation
import SQLite3

/// One row per folder and search rules. The in-memory index is the live copy.
final class SearchCountDatabase {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "dev.framay.explorer.search-counts")

    init?(url: URL) {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            return nil
        }
        db = handle
        sqlite3_busy_timeout(handle, 1000)
        guard execute("PRAGMA journal_mode=WAL"),
              execute("PRAGMA synchronous=NORMAL"),
              execute(
                """
                CREATE TABLE IF NOT EXISTS search_count (
                    path TEXT NOT NULL,
                    rules TEXT NOT NULL,
                    file_count INTEGER NOT NULL,
                    computed_at REAL NOT NULL,
                    PRIMARY KEY (path, rules)
                )
                """
              )
        else {
            sqlite3_close(handle)
            db = nil
            return nil
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    func loadAll() -> [SearchCountKey: SearchCountRecord] {
        queue.sync {
            var rows: [SearchCountKey: SearchCountRecord] = [:]
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "SELECT path, rules, file_count, computed_at FROM search_count",
                -1,
                &statement,
                nil
            ) == SQLITE_OK, let statement else { return rows }
            defer { sqlite3_finalize(statement) }
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let pathC = sqlite3_column_text(statement, 0),
                      let rulesC = sqlite3_column_text(statement, 1) else { continue }
                let key = SearchCountKey(path: String(cString: pathC), rules: String(cString: rulesC))
                let count = Int(sqlite3_column_int64(statement, 2))
                let stamp = Date(timeIntervalSince1970: sqlite3_column_double(statement, 3))
                rows[key] = SearchCountRecord(count: count, computedAt: stamp)
            }
            return rows
        }
    }

    func save(_ rows: [(key: SearchCountKey, record: SearchCountRecord)]) {
        guard !rows.isEmpty else { return }
        queue.sync {
            guard execute("BEGIN") else { return }
            var statement: OpaquePointer?
            let sql = """
                INSERT INTO search_count (path, rules, file_count, computed_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(path, rules) DO UPDATE SET
                    file_count = excluded.file_count,
                    computed_at = excluded.computed_at
                """
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                _ = execute("ROLLBACK")
                return
            }
            defer { sqlite3_finalize(statement) }
            for row in rows {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                bind(statement, index: 1, text: row.key.path)
                bind(statement, index: 2, text: row.key.rules)
                sqlite3_bind_int64(statement, 3, Int64(row.record.count))
                sqlite3_bind_double(statement, 4, row.record.computedAt.timeIntervalSince1970)
                if sqlite3_step(statement) != SQLITE_DONE {
                    _ = execute("ROLLBACK")
                    return
                }
            }
            _ = execute("COMMIT")
        }
    }

    private func execute(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func bind(_ statement: OpaquePointer, index: Int32, text: String) {
        _ = text.withCString { pointer in
            sqlite3_bind_text(statement, index, pointer, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
    }
}

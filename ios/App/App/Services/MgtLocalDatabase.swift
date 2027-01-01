import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Direct SQLite3 access to `Application Support/mgtakip-mobile.db` — the exact
/// database file created by the Capacitor build (`kv` and `samples` tables) so
/// upgrading via SideInstaller preserves all history and settings seamlessly.
final class MgtLocalDatabase: @unchecked Sendable {
    static let shared = MgtLocalDatabase()

    private let queue = DispatchQueue(label: "com.mgtakip.native.sqlite")
    private var db: OpaquePointer?

    private init() {
        queue.sync {
            open()
        }
    }

    deinit {
        queue.sync {
            if let db {
                sqlite3_close(db)
                self.db = nil
            }
        }
    }

    private func open() {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        var url = support.appendingPathComponent("mgtakip-mobile.db")
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        sqlite3_exec(db, "PRAGMA journal_mode=WAL;", nil, nil, nil)
        sqlite3_exec(db, "PRAGMA busy_timeout=5000;", nil, nil, nil)
        sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value TEXT NOT NULL);", nil, nil, nil)
        sqlite3_exec(
            db,
            """
            CREATE TABLE IF NOT EXISTS samples (
              vin TEXT NOT NULL,
              ts INTEGER NOT NULL,
              json TEXT NOT NULL,
              PRIMARY KEY (vin, ts)
            );
            """,
            nil,
            nil,
            nil
        )
        sqlite3_exec(db, "CREATE INDEX IF NOT EXISTS idx_samples_vin_ts ON samples (vin, ts);", nil, nil, nil)
    }

    func getKv(_ key: String) -> String? {
        queue.sync {
            guard let db else { return nil }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT value FROM kv WHERE key = ?", -1, &stmt, nil) == SQLITE_OK else {
                return nil
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            if sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) {
                return String(cString: ptr)
            }
            return nil
        }
    }

    func setKv(_ key: String, value: String) {
        queue.sync {
            guard let db else { return }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)", -1, &stmt, nil) == SQLITE_OK else {
                return
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_step(stmt)
        }
    }

    func removeKv(_ key: String) {
        queue.sync {
            guard let db else { return }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM kv WHERE key = ?", -1, &stmt, nil) == SQLITE_OK else {
                return
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_step(stmt)
        }
    }

    func loadSamplesJson() -> [String] {
        queue.sync {
            guard let db else { return [] }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT json FROM samples ORDER BY vin ASC, ts ASC", -1, &stmt, nil) == SQLITE_OK else {
                return []
            }
            defer { sqlite3_finalize(stmt) }
            var rows: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_text(stmt, 0) {
                    rows.append(String(cString: ptr))
                }
            }
            return rows
        }
    }

    func upsertSamples(_ rows: [(vin: String, ts: Int64, json: String)], replacing oldTimes: [Int64] = []) {
        guard !rows.isEmpty else { return }
        queue.sync {
            guard let db else { return }
            sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil)
            var stmt: OpaquePointer?
            if !oldTimes.isEmpty, let vin = rows.first?.vin {
                var remove: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM samples WHERE vin=? AND ts=?", -1, &remove, nil) == SQLITE_OK {
                    sqlite3_bind_text(remove, 1, vin, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    for ts in oldTimes {
                        sqlite3_reset(remove)
                        sqlite3_bind_int64(remove, 2, ts)
                        sqlite3_step(remove)
                    }
                    sqlite3_finalize(remove)
                }
            }
            if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO samples (vin, ts, json) VALUES (?, ?, ?)", -1, &stmt, nil) == SQLITE_OK {
                for row in rows {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, row.vin, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    sqlite3_bind_int64(stmt, 2, row.ts)
                    sqlite3_bind_text(stmt, 3, row.json, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            }
            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        }
    }

    func clearSamples(vin: String? = nil) {
        queue.sync {
            guard let db else { return }
            if let vin {
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM samples WHERE vin = ?", -1, &stmt, nil) == SQLITE_OK {
                    sqlite3_bind_text(stmt, 1, vin, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    sqlite3_step(stmt)
                    sqlite3_finalize(stmt)
                }
            } else {
                sqlite3_exec(db, "DELETE FROM samples;", nil, nil, nil)
            }
        }
    }

    func pruneSamples(olderThanTs cutoffMs: Int64) {
        queue.sync {
            guard let db else { return }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM samples WHERE ts < ?", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, cutoffMs)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    func clearAll() {
        queue.sync {
            guard let db else { return }
            sqlite3_exec(db, "DELETE FROM kv;", nil, nil, nil)
            sqlite3_exec(db, "DELETE FROM samples;", nil, nil, nil)
        }
    }

    func databaseFileSizeBytes() -> Int64 {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false))
            ?? fm.temporaryDirectory
        let base = support.appendingPathComponent("mgtakip-mobile.db").path
        var total: Int64 = 0
        for path in [base, "\(base)-wal", "\(base)-shm"] {
            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }
}

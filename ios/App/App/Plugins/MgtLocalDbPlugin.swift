import Foundation
import SQLite3
import Capacitor

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

@objc(MgtLocalDbPlugin)
public class MgtLocalDbPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MgtLocalDbPlugin"
    public let jsName = "MgtLocalDb"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "execute", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "query", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "batch", returnType: CAPPluginReturnPromise),
    ]

    private let dbQueue = DispatchQueue(label: "com.mgtakip.localdb.queue")
    private var db: OpaquePointer?

    override public func load() {
        dbQueue.sync {
            openDatabase()
        }
    }

    deinit {
        dbQueue.sync {
            if let db {
                sqlite3_close(db)
                self.db = nil
            }
        }
    }

    private func openDatabase() {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        var dbUrl = support.appendingPathComponent("mgtakip-mobile.db")
        if sqlite3_open(dbUrl.path, &db) == SQLITE_OK {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dbUrl.setResourceValues(values)
            sqlite3_exec(db, "PRAGMA journal_mode=WAL;", nil, nil, nil)
            sqlite3_exec(db, "PRAGMA busy_timeout=5000;", nil, nil, nil)
        }
    }

    private func bind(statement: OpaquePointer?, params: [Any]) {
        for (idx, value) in params.enumerated() {
            let pos = Int32(idx + 1)
            if value is NSNull {
                sqlite3_bind_null(statement, pos)
            } else if let n = value as? NSNumber {
                if CFGetTypeID(n) == CFBooleanGetTypeID() {
                    sqlite3_bind_int64(statement, pos, n.boolValue ? 1 : 0)
                } else {
                    let objCType = String(cString: n.objCType)
                    if objCType == "f" || objCType == "d" {
                        sqlite3_bind_double(statement, pos, n.doubleValue)
                    } else {
                        sqlite3_bind_int64(statement, pos, n.int64Value)
                    }
                }
            } else if let s = value as? String {
                sqlite3_bind_text(statement, pos, s, -1, SQLITE_TRANSIENT)
            } else {
                sqlite3_bind_text(statement, pos, String(describing: value), -1, SQLITE_TRANSIENT)
            }
        }
    }

    private func lastErrorMessage() -> String {
        guard let db, let cStr = sqlite3_errmsg(db) else { return "SQLite hatası" }
        return String(cString: cStr)
    }

    @objc func execute(_ call: CAPPluginCall) {
        guard let sql = call.getString("sql"), !sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            call.reject("SQL gerekli.")
            return
        }
        let params = call.getArray("params") ?? []
        dbQueue.async { [weak self] in
            guard let self, let db = self.db else {
                call.reject("Veritabanı hazır değil.")
                return
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                call.reject(self.lastErrorMessage())
                return
            }
            defer { sqlite3_finalize(stmt) }
            self.bind(statement: stmt, params: params)
            let rc = sqlite3_step(stmt)
            if rc != SQLITE_DONE && rc != SQLITE_ROW {
                call.reject(self.lastErrorMessage())
                return
            }
            call.resolve()
        }
    }

    @objc func query(_ call: CAPPluginCall) {
        guard let sql = call.getString("sql"), !sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            call.reject("SQL gerekli.")
            return
        }
        let params = call.getArray("params") ?? []
        dbQueue.async { [weak self] in
            guard let self, let db = self.db else {
                call.reject("Veritabanı hazır değil.")
                return
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                call.reject(self.lastErrorMessage())
                return
            }
            defer { sqlite3_finalize(stmt) }
            self.bind(statement: stmt, params: params)

            var rows: [[String: Any]] = []
            let colCount = sqlite3_column_count(stmt)
            while sqlite3_step(stmt) == SQLITE_ROW {
                var row: [String: Any] = [:]
                for i in 0..<colCount {
                    guard let namePtr = sqlite3_column_name(stmt, i) else { continue }
                    let name = String(cString: namePtr)
                    switch sqlite3_column_type(stmt, i) {
                    case SQLITE_NULL:
                        row[name] = NSNull()
                    case SQLITE_INTEGER:
                        row[name] = sqlite3_column_int64(stmt, i)
                    case SQLITE_FLOAT:
                        row[name] = sqlite3_column_double(stmt, i)
                    case SQLITE_BLOB:
                        if let blob = sqlite3_column_blob(stmt, i) {
                            let size = Int(sqlite3_column_bytes(stmt, i))
                            row[name] = Data(bytes: blob, count: size).base64EncodedString()
                        } else {
                            row[name] = ""
                        }
                    default:
                        if let text = sqlite3_column_text(stmt, i) {
                            row[name] = String(cString: text)
                        } else {
                            row[name] = ""
                        }
                    }
                }
                rows.append(row)
            }
            call.resolve(["rows": rows])
        }
    }

    @objc func batch(_ call: CAPPluginCall) {
        guard let statements = call.getArray("statements") else {
            call.reject("statements gerekli.")
            return
        }
        dbQueue.async { [weak self] in
            guard let self, let db = self.db else {
                call.reject("Veritabanı hazır değil.")
                return
            }
            sqlite3_exec(db, "BEGIN IMMEDIATE TRANSACTION;", nil, nil, nil)
            var failedError: String?
            for item in statements {
                let sql: String?
                let params: [Any]
                if let dict = item as? JSObject {
                    sql = dict["sql"] as? String
                    params = (dict["params"] as? JSArray) ?? (dict["params"] as? [Any]) ?? []
                } else if let dict = item as? [String: Any] {
                    sql = dict["sql"] as? String
                    params = (dict["params"] as? [Any]) ?? []
                } else {
                    continue
                }
                guard let sql,
                      !sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
                    failedError = self.lastErrorMessage()
                    break
                }
                self.bind(statement: stmt, params: params)
                let rc = sqlite3_step(stmt)
                sqlite3_finalize(stmt)
                if rc != SQLITE_DONE && rc != SQLITE_ROW {
                    failedError = self.lastErrorMessage()
                    break
                }
            }
            if let err = failedError {
                sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                call.reject(err)
            } else {
                sqlite3_exec(db, "COMMIT;", nil, nil, nil)
                call.resolve()
            }
        }
    }
}

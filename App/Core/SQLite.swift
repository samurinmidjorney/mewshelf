import Foundation
import SQLite3

struct SQLiteError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Тонкая обёртка над системным SQLite.
final class SQLite {
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let error = lastError
            sqlite3_close(db)
            db = nil
            throw error
        }
        // Чистка базы после закрытия папки может занять несколько секунд: запись её дождётся.
        sqlite3_busy_timeout(db, 10000)
    }

    isolated deinit { sqlite3_close(db) }

    private var lastError: SQLiteError {
        SQLiteError(message: db.map { String(cString: sqlite3_errmsg($0)) } ?? tr("База не открылась"))
    }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw lastError }
    }

    func run(_ sql: String, _ args: Any?...) throws {
        _ = try rows(sql, args) { _ in }
    }

    func query<T>(_ sql: String, _ args: Any?..., map: (Row) -> T) throws -> [T] {
        try rows(sql, args, map: map)
    }

    func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try body()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    private func rows<T>(_ sql: String, _ args: [Any?], map: (Row) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw lastError }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in args.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as String: sqlite3_bind_text(statement, index, value, -1, Self.transient)
            case let value as Bool: sqlite3_bind_int64(statement, index, value ? 1 : 0)
            case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
            case let value as Double: sqlite3_bind_double(statement, index, value)
            case let value as Data: _ = value.withUnsafeBytes { sqlite3_bind_blob64(statement, index, $0.baseAddress, sqlite3_uint64(value.count), Self.transient) }
            case let value as Date: sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
            case nil: sqlite3_bind_null(statement, index)
            default: throw SQLiteError(message: tr("Неизвестный тип значения в запросе"))
            }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(map(Row(statement: statement)))
            case SQLITE_DONE: return result
            default: throw lastError
            }
        }
    }

    struct Row {
        fileprivate let statement: OpaquePointer?

        func string(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
        func double(_ i: Int32) -> Double? {
            sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : sqlite3_column_double(statement, i)
        }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
        func data(_ i: Int32) -> Data { sqlite3_column_blob(statement, i).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, i))) } ?? Data() }
        func date(_ i: Int32) -> Date? { double(i).map(Date.init(timeIntervalSince1970:)) }
    }
}

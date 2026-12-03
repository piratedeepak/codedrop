import Foundation
import SQLite3

/// One row from Messages' `message` table.
public struct ChatMessage: Sendable {
    public let rowID: Int64
    public let text: String?
    public let sender: String?
    public let date: Date
    public let isFromMe: Bool

    public init(rowID: Int64, text: String?, sender: String?, date: Date, isFromMe: Bool) {
        self.rowID = rowID
        self.text = text
        self.sender = sender
        self.date = date
        self.isFromMe = isFromMe
    }
}

public enum ChatDatabaseError: Error, CustomStringConvertible {
    case cannotOpen(String)
    case query(String)

    public var description: String {
        switch self {
        case .cannotOpen(let detail):
            return "cannot open Messages database (\(detail)). Grant Full Disk Access to the app running codedrop "
                + "in System Settings → Privacy & Security → Full Disk Access."
        case .query(let detail):
            return "Messages database query failed: \(detail)"
        }
    }
}

/// Read-only access to `~/Library/Messages/chat.db`.
public final class ChatDatabase {
    public static var defaultPath: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
    }

    private var db: OpaquePointer?

    public init(path: String = ChatDatabase.defaultPath) throws {
        let uri = "file:\(path)?mode=ro"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(db)
            db = nil
            throw ChatDatabaseError.cannotOpen(message)
        }
        sqlite3_busy_timeout(db, 2000)
        // Opening succeeds lazily; touch the schema so a missing permission surfaces here.
        _ = try latestRowID()
    }

    deinit { sqlite3_close(db) }

    public func latestRowID() throws -> Int64 {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT IFNULL(MAX(ROWID), 0) FROM message", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else {
            throw ChatDatabaseError.cannotOpen(String(cString: sqlite3_errmsg(db)))
        }
        return sqlite3_column_int64(statement, 0)
    }

    public func messages(afterRowID rowID: Int64, limit: Int = 200) throws -> [ChatMessage] {
        try query(where: "m.ROWID > ?", bind: { sqlite3_bind_int64($0, 1, rowID) }, limit: limit)
    }

    public func messages(since date: Date, limit: Int = 500) throws -> [ChatMessage] {
        let nanoseconds = Int64(date.timeIntervalSinceReferenceDate * 1_000_000_000)
        return try query(where: "m.date > ?", bind: { sqlite3_bind_int64($0, 1, nanoseconds) }, limit: limit)
    }

    private func query(where clause: String, bind: (OpaquePointer?) -> Int32, limit: Int) throws -> [ChatMessage] {
        let sql = """
            SELECT m.ROWID, m.text, m.attributedBody, m.date, m.is_from_me, h.id
            FROM message m LEFT JOIN handle h ON m.handle_id = h.ROWID
            WHERE \(clause) ORDER BY m.ROWID ASC LIMIT \(limit)
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ChatDatabaseError.query(String(cString: sqlite3_errmsg(db)))
        }
        _ = bind(statement)

        var rows: [ChatMessage] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var text = sqlite3_column_text(statement, 1).map { String(cString: $0) }
            if text?.isEmpty ?? true, let blob = sqlite3_column_blob(statement, 2) {
                let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 2)))
                text = AttributedBodyDecoder.plainText(from: data)
            }
            rows.append(ChatMessage(
                rowID: sqlite3_column_int64(statement, 0),
                text: text,
                sender: sqlite3_column_text(statement, 5).map { String(cString: $0) },
                date: Self.date(fromAppleTime: sqlite3_column_int64(statement, 3)),
                isFromMe: sqlite3_column_int(statement, 4) != 0
            ))
        }
        return rows
    }

    /// Messages stores nanoseconds since 2001-01-01 (older databases used seconds).
    static func date(fromAppleTime value: Int64) -> Date {
        let seconds = value > 1_000_000_000_000 ? Double(value) / 1_000_000_000 : Double(value)
        return Date(timeIntervalSinceReferenceDate: seconds)
    }
}

/// Pulls the plain string out of the `attributedBody` column, an NSArchiver typedstream
/// holding an NSAttributedString. Recent macOS versions often leave `text` empty and store
/// the message only here.
public enum AttributedBodyDecoder {
    public static func plainText(from data: Data) -> String? {
        let bytes = [UInt8](data)
        let marker = Array("NSString".utf8)
        guard let markerIndex = find(marker, in: bytes) else { return nil }
        // After the class name: 5 bytes of typedstream bookkeeping, then the length.
        var i = markerIndex + marker.count + 5
        guard i < bytes.count else { return nil }

        let length: Int
        switch bytes[i] {
        case 0x81: // 2-byte little-endian length
            guard i + 2 < bytes.count else { return nil }
            length = Int(bytes[i + 1]) | Int(bytes[i + 2]) << 8
            i += 3
        case 0x82: // 4-byte little-endian length
            guard i + 4 < bytes.count else { return nil }
            length = Int(bytes[i + 1]) | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3]) << 16 | Int(bytes[i + 4]) << 24
            i += 5
        default:
            length = Int(bytes[i])
            i += 1
        }
        guard length > 0, i + length <= bytes.count else { return nil }
        return String(bytes: bytes[i..<(i + length)], encoding: .utf8)
    }

    private static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard needle.count <= haystack.count else { return nil }
        for start in 0...(haystack.count - needle.count) where haystack[start] == needle[0] {
            if Array(haystack[start..<(start + needle.count)]) == needle { return start }
        }
        return nil
    }
}

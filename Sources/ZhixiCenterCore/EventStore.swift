import Foundation
import SQLite3

public enum EventStoreError: Error {
    case open(String)
    case execute(String)
}

public final class EventStore: @unchecked Sendable {
    private let database: OpaquePointer

    public init(path: String) throws {
        var connection: OpaquePointer?
        guard sqlite3_open(path, &connection) == SQLITE_OK, let connection else {
            let message = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let connection { sqlite3_close(connection) }
            throw EventStoreError.open(message)
        }
        database = connection
        try execute("""
            CREATE TABLE IF NOT EXISTS events (
                id TEXT PRIMARY KEY,
                source TEXT NOT NULL,
                source_event_id TEXT NOT NULL,
                category TEXT NOT NULL,
                title TEXT NOT NULL,
                body TEXT NOT NULL,
                url TEXT,
                created_at REAL NOT NULL,
                received_at REAL NOT NULL,
                read_at REAL,
                UNIQUE(source, source_event_id)
            );
            """)
        let columns = try prepare("PRAGMA table_info(events);")
        var hasContext = false
        while sqlite3_step(columns) == SQLITE_ROW { if text(at: 1, in: columns) == "feishu_context" { hasContext = true } }
        sqlite3_finalize(columns)
        if !hasContext { try execute("ALTER TABLE events ADD COLUMN feishu_context TEXT;") }
        try execute("PRAGMA busy_timeout = 3000;")
        try execute("""
            CREATE TABLE IF NOT EXISTS source_state (
                source TEXT PRIMARY KEY,
                initialized INTEGER NOT NULL
            );
            """)
    }

    deinit {
        sqlite3_close(database)
    }

    @discardableResult
    public func insert(_ event: AppEvent) throws -> Bool {
        let sql = """
            INSERT INTO events
            (id, source, source_event_id, category, title, body, url, created_at, received_at, read_at, feishu_context)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(source, source_event_id) DO UPDATE SET
                body = excluded.body, feishu_context = excluded.feishu_context
            WHERE events.feishu_context IS NULL AND excluded.feishu_context IS NOT NULL;
            """
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }

        bind(event.id, at: 1, in: statement)
        bind(event.source.rawValue, at: 2, in: statement)
        bind(event.sourceEventID, at: 3, in: statement)
        bind(event.category, at: 4, in: statement)
        bind(event.title, at: 5, in: statement)
        bind(event.body, at: 6, in: statement)
        bind(event.url?.absoluteString, at: 7, in: statement)
        sqlite3_bind_double(statement, 8, event.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(statement, 9, event.receivedAt.timeIntervalSince1970)
        if let readAt = event.readAt {
            sqlite3_bind_double(statement, 10, readAt.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(statement, 10)
        }

        bind(event.feishuContext, at: 11, in: statement)
        let existed = try contains(source: event.source, eventID: event.sourceEventID)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw EventStoreError.execute(errorMessage)
        }
        return !existed && sqlite3_changes(database) == 1
    }

    private func contains(source: EventSource, eventID: String) throws -> Bool {
        let statement = try prepare("SELECT 1 FROM events WHERE source = ? AND source_event_id = ?;")
        defer { sqlite3_finalize(statement) }
        bind(source.rawValue, at: 1, in: statement); bind(eventID, at: 2, in: statement)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    public func fetchRecent(limit: Int) throws -> [AppEvent] {
        try fetchEvents(limit: limit)
    }

    public func fetchEvents(
        source: EventSource? = nil,
        unreadOnly: Bool = false,
        searchText: String? = nil,
        limit: Int,
        offset: Int = 0
    ) throws -> [AppEvent] {
        var clauses: [String] = []
        if source != nil { clauses.append("source = ?") }
        if unreadOnly { clauses.append("read_at IS NULL") }
        let search = searchText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let search, !search.isEmpty {
            clauses.append("(title LIKE ? OR body LIKE ? OR category LIKE ?)")
        }
        let whereClause = clauses.isEmpty ? "" : " WHERE \(clauses.joined(separator: " AND "))"
        let statement = try prepare("""
            SELECT id, source, source_event_id, category, title, body, url, created_at, received_at, read_at, feishu_context
            FROM events\(whereClause) ORDER BY received_at DESC, id DESC LIMIT ? OFFSET ?;
            """)
        defer { sqlite3_finalize(statement) }

        var index: Int32 = 1
        if let source {
            bind(source.rawValue, at: index, in: statement)
            index += 1
        }
        if let search, !search.isEmpty {
            let pattern = "%\(search)%"
            for _ in 0..<3 {
                bind(pattern, at: index, in: statement)
                index += 1
            }
        }
        sqlite3_bind_int64(statement, index, Int64(max(0, limit)))
        sqlite3_bind_int64(statement, index + 1, Int64(max(0, offset)))

        var events: [AppEvent] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let source = EventSource(rawValue: text(at: 1, in: statement)) else { continue }
            let urlText = optionalText(at: 6, in: statement)
            let readAt = sqlite3_column_type(statement, 9) == SQLITE_NULL
                ? nil
                : Date(timeIntervalSince1970: sqlite3_column_double(statement, 9))
            events.append(AppEvent(
                id: text(at: 0, in: statement),
                source: source,
                sourceEventID: text(at: 2, in: statement),
                category: text(at: 3, in: statement),
                title: text(at: 4, in: statement),
                body: text(at: 5, in: statement),
                url: urlText.flatMap(URL.init(string:)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 7)),
                receivedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 8)),
                readAt: readAt,
                feishuContext: optionalText(at: 10, in: statement)
            ))
        }
        return events
    }

    public func eventCount(
        source: EventSource? = nil,
        unreadOnly: Bool = false,
        searchText: String? = nil
    ) throws -> Int {
        var clauses: [String] = []
        if source != nil { clauses.append("source = ?") }
        if unreadOnly { clauses.append("read_at IS NULL") }
        let search = searchText?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let search, !search.isEmpty {
            clauses.append("(title LIKE ? OR body LIKE ? OR category LIKE ?)")
        }
        let whereClause = clauses.isEmpty ? "" : " WHERE \(clauses.joined(separator: " AND "))"
        let statement = try prepare("SELECT COUNT(*) FROM events\(whereClause);")
        defer { sqlite3_finalize(statement) }
        var index: Int32 = 1
        if let source {
            bind(source.rawValue, at: index, in: statement)
            index += 1
        }
        if let search, !search.isEmpty {
            let pattern = "%\(search)%"
            for _ in 0..<3 {
                bind(pattern, at: index, in: statement)
                index += 1
            }
        }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw EventStoreError.execute(errorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    public func unreadCount() throws -> Int {
        let statement = try prepare("SELECT COUNT(*) FROM events WHERE read_at IS NULL;")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw EventStoreError.execute(errorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    public func markAllRead(source: EventSource? = nil) throws {
        let statement = try prepare("UPDATE events SET read_at = ? WHERE read_at IS NULL" + (source == nil ? ";" : " AND source = ?;"))
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, Date().timeIntervalSince1970)
        if let source { bind(source.rawValue, at: 2, in: statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw EventStoreError.execute(errorMessage)
        }
    }

    public func markRead(id: String, at date: Date = Date()) throws {
        let statement = try prepare("UPDATE events SET read_at = ? WHERE id = ? AND read_at IS NULL;")
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
        bind(id, at: 2, in: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw EventStoreError.execute(errorMessage)
        }
    }

    public func isSourceInitialized(_ source: EventSource) throws -> Bool {
        let statement = try prepare("SELECT initialized FROM source_state WHERE source = ?;")
        defer { sqlite3_finalize(statement) }
        bind(source.rawValue, at: 1, in: statement)
        return sqlite3_step(statement) == SQLITE_ROW && sqlite3_column_int(statement, 0) == 1
    }

    public func setSourceInitialized(_ source: EventSource) throws {
        let statement = try prepare("INSERT OR REPLACE INTO source_state (source, initialized) VALUES (?, 1);")
        defer { sqlite3_finalize(statement) }
        bind(source.rawValue, at: 1, in: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw EventStoreError.execute(errorMessage)
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw EventStoreError.execute(errorMessage)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw EventStoreError.execute(errorMessage)
        }
        return statement
    }

    private func bind(_ value: String?, at index: Int32, in statement: OpaquePointer) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func text(at index: Int32, in statement: OpaquePointer) -> String {
        String(cString: sqlite3_column_text(statement, index))
    }

    private func optionalText(at index: Int32, in statement: OpaquePointer) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        return text(at: index, in: statement)
    }

    private var errorMessage: String {
        String(cString: sqlite3_errmsg(database))
    }
}

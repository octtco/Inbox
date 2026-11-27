import XCTest
import SQLite3
@testable import ZhixiCenterCore

final class EventStoreTests: XCTestCase {
    func testDuplicateSourceEventIsInsertedOnlyOnce() throws {
        let store = try EventStore(path: ":memory:")
        let event = AppEvent(
            source: .feishu,
            sourceEventID: "om_123",
            category: "私信",
            title: "张三",
            body: "测试消息",
            url: URL(string: "https://example.com/message/123"),
            createdAt: Date(timeIntervalSince1970: 100),
            receivedAt: Date(timeIntervalSince1970: 101)
        )

        XCTAssertTrue(try store.insert(event))
        XCTAssertFalse(try store.insert(event))
        XCTAssertEqual(try store.fetchRecent(limit: 10), [event])
        XCTAssertEqual(try store.unreadCount(), 1)
    }

    func testMarkAllReadClearsUnreadCount() throws {
        let store = try EventStore(path: ":memory:")
        let event = AppEvent(
            source: .codex,
            sourceEventID: "session-1:turn-1",
            category: "本轮结束",
            title: "Codex 本轮已结束",
            body: "等待查看",
            url: nil,
            createdAt: Date(timeIntervalSince1970: 200)
        )
        try store.insert(event)

        try store.markAllRead()

        XCTAssertEqual(try store.unreadCount(), 0)
        XCTAssertNotNil(try store.fetchRecent(limit: 1).first?.readAt)
    }

    func testSourceReadDoesNotTouchOtherSourcesOrExistingReadDates() throws {
        let store = try EventStore(path: ":memory:")
        let original = Date(timeIntervalSince1970: 50)
        for index in 0..<125 {
            try store.insert(makeEvent(id: "feishu-\(index)", source: .feishu, title: "飞书", body: "消息", time: Double(index + 100)))
        }
        try store.insert(makeEvent(id: "read", source: .feishu, title: "旧消息", body: "消息", time: 10, readAt: original))
        try store.insert(makeEvent(id: "codex", source: .codex, title: "Codex", body: "消息", time: 20))
        try store.insert(makeEvent(id: "files", source: .gotYourFiles, title: "A 面", body: "消息", time: 30))
        try store.markAllRead(source: .feishu)
        XCTAssertEqual(try store.eventCount(source: .feishu, unreadOnly: true), 0)
        XCTAssertEqual(try store.eventCount(source: .codex, unreadOnly: true), 1)
        XCTAssertEqual(try store.eventCount(source: .gotYourFiles, unreadOnly: true), 1)
        XCTAssertEqual(try store.fetchEvents(source: .feishu, limit: 200).first { $0.id == "read" }?.readAt, original)
    }

    func testSourceInitializationStateIsPersisted() throws {
        let store = try EventStore(path: ":memory:")

        XCTAssertFalse(try store.isSourceInitialized(.feishu))
        try store.setSourceInitialized(.feishu)
        XCTAssertTrue(try store.isSourceInitialized(.feishu))
    }

    func testFetchEventsSupportsUnreadSourceSearchAndPagination() throws {
        let store = try EventStore(path: ":memory:")
        let oldRead = makeEvent(
            id: "old-read",
            source: .feishu,
            title: "项目进展",
            body: "昨天的消息",
            time: 100,
            readAt: Date(timeIntervalSince1970: 101)
        )
        let codex = makeEvent(
            id: "codex",
            source: .codex,
            title: "Codex 本轮已结束",
            body: "等待查看",
            time: 200
        )
        let newest = makeEvent(
            id: "newest",
            source: .feishu,
            title: "发布提醒",
            body: "新版本等待确认",
            time: 300
        )
        try [oldRead, codex, newest].forEach { try store.insert($0) }

        XCTAssertEqual(
            try store.fetchEvents(unreadOnly: true, limit: 10),
            [newest, codex]
        )
        XCTAssertEqual(
            try store.fetchEvents(source: .feishu, searchText: "版本", limit: 10),
            [newest]
        )
        XCTAssertEqual(
            try store.fetchEvents(limit: 1, offset: 1),
            [codex]
        )
        XCTAssertEqual(try store.eventCount(source: .feishu), 2)
        XCTAssertEqual(try store.eventCount(unreadOnly: true), 2)
        XCTAssertEqual(try store.eventCount(source: .feishu, searchText: "版本"), 1)
    }

    func testMarkReadUpdatesOnlyRequestedEvent() throws {
        let store = try EventStore(path: ":memory:")
        let first = makeEvent(id: "first", source: .feishu, title: "第一条", body: "消息", time: 100)
        let second = makeEvent(id: "second", source: .codex, title: "第二条", body: "消息", time: 200)
        try store.insert(first)
        try store.insert(second)
        let readAt = Date(timeIntervalSince1970: 500)

        try store.markRead(id: first.id, at: readAt)

        XCTAssertEqual(try store.unreadCount(), 1)
        XCTAssertEqual(try store.fetchEvents(source: .feishu, limit: 1).first?.readAt, readAt)
        XCTAssertNil(try store.fetchEvents(source: .codex, limit: 1).first?.readAt)
    }

    func testMarkReadKeepsSelectedEventInCurrentList() {
        let event = makeEvent(id: "selected", source: .feishu, title: "待查看", body: "消息", time: 100)
        let other = makeEvent(id: "other", source: .codex, title: "另一条", body: "消息", time: 200)
        let readAt = Date(timeIntervalSince1970: 500)

        let events = EventListUpdater.markRead(id: event.id, at: readAt, in: [event, other])

        XCTAssertEqual(events.map(\.id), [event.id, other.id])
        XCTAssertEqual(events[0].readAt, readAt)
        XCTAssertEqual(events[0].title, event.title)
        XCTAssertNil(events[1].readAt)
    }

    private func makeEvent(
        id: String,
        source: EventSource,
        title: String,
        body: String,
        time: TimeInterval,
        readAt: Date? = nil
    ) -> AppEvent {
        let date = Date(timeIntervalSince1970: time)
        return AppEvent(
            id: id,
            source: source,
            sourceEventID: id,
            category: "测试",
            title: title,
            body: body,
            url: nil,
            createdAt: date,
            receivedAt: date,
            readAt: readAt
        )
    }
    func testMigratesOldDatabaseAndEnrichesWithoutNewNotificationOrReadReset() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        let sql = "CREATE TABLE events (id TEXT PRIMARY KEY,source TEXT NOT NULL,source_event_id TEXT NOT NULL,category TEXT NOT NULL,title TEXT NOT NULL,body TEXT NOT NULL,url TEXT,created_at REAL NOT NULL,received_at REAL NOT NULL,read_at REAL,UNIQUE(source,source_event_id));"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        let store = try EventStore(path: path)
        let old = AppEvent(source: .feishu, sourceEventID: "m1", category: "私信", title: "同事", body: "截断", url: nil, createdAt: Date(timeIntervalSince1970: 100), receivedAt: Date(timeIntervalSince1970: 102), readAt: Date(timeIntervalSince1970: 101))
        XCTAssertTrue(try store.insert(old))
        let complete = AppEvent(source: .feishu, sourceEventID: "m1", category: "私信", title: "同事", body: "完整正文", url: nil, createdAt: old.createdAt, feishuContext: "{\"chat_id\":\"oc_1\"}")
        XCTAssertFalse(try store.insert(complete))
        let saved = try XCTUnwrap(store.fetchRecent(limit: 10).first)
        XCTAssertEqual(saved.body, "完整正文"); XCTAssertEqual(saved.feishuContext, complete.feishuContext)
        XCTAssertEqual(saved.readAt, old.readAt); XCTAssertEqual(saved.receivedAt, old.receivedAt)
        XCTAssertEqual(try store.unreadCount(), 0)
    }

}

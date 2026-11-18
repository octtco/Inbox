import XCTest
@testable import ZhixiCenterCore

final class EventIngestorTests: XCTestCase {
    func testFirstBatchBuildsBaselineAndNextBatchIsUnread() throws {
        let store = try EventStore(path: ":memory:")
        let ingestor = EventIngestor(store: store)
        let first = makeEvent(id: "om_1", time: 100)
        let second = makeEvent(id: "om_2", time: 200)

        XCTAssertTrue(try ingestor.ingest([first], source: .feishu).isEmpty)
        XCTAssertEqual(try store.unreadCount(), 0)

        XCTAssertEqual(try ingestor.ingest([second], source: .feishu), [second])
        XCTAssertEqual(try store.unreadCount(), 1)
    }

    private func makeEvent(id: String, time: TimeInterval) -> AppEvent {
        let date = Date(timeIntervalSince1970: time)
        return AppEvent(
            source: .feishu,
            sourceEventID: id,
            category: "私信",
            title: "飞书消息",
            body: id,
            url: nil,
            createdAt: date,
            receivedAt: date
        )
    }
}

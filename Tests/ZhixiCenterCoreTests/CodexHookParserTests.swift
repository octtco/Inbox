import XCTest
@testable import ZhixiCenterCore

final class CodexHookParserTests: XCTestCase {
    func testStopHookBecomesCodexEvent() throws {
        let json = #"{"session_id":"session-1","turn_id":"turn-2","cwd":"/Volumes/PSSD/inbox","last_assistant_message":"已经完成，等待查看。","stop_hook_active":false}"#.data(using: .utf8)!
        let receivedAt = Date(timeIntervalSince1970: 300)

        let event = try CodexHookParser.event(from: json, receivedAt: receivedAt)

        XCTAssertEqual(event.source, .codex)
        XCTAssertEqual(event.sourceEventID, "session-1:turn-2")
        XCTAssertEqual(event.url, URL(string: "codex://threads/session-1"))
        XCTAssertEqual(event.title, "Codex 本轮已结束")
        XCTAssertEqual(event.body, "已经完成，等待查看。")
        XCTAssertEqual(event.createdAt, receivedAt)
    }
}

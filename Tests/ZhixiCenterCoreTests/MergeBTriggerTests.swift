import XCTest
@testable import ZhixiCenterCore

final class MergeBTriggerTests: XCTestCase {
    func testTogglePersistsAndDoesNotReplayDisabledMessages() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state.json")
        let store = try MergeBTriggerStore(file: file)
        XCTAssertTrue(store.isEnabled)
        try store.receive([], through: Date(timeIntervalSince1970: 100))
        try store.setEnabled(false, at: Date(timeIntervalSince1970: 200))
        let reopened = try MergeBTriggerStore(file: file)
        XCTAssertFalse(reopened.isEnabled)
        try reopened.receive([event("disabled")], through: Date(timeIntervalSince1970: 300))
        XCTAssertTrue(reopened.pending.isEmpty)
        try reopened.setEnabled(true, at: Date(timeIntervalSince1970: 400))
        let delayed = AppEvent(source: .feishu, sourceEventID: "delayed", category: "跑流程群", title: "", body: "Yap更新客户端11.8.1", url: nil, createdAt: Date(timeIntervalSince1970: 350))
        try reopened.receive([event("disabled"), delayed, event("enabled")], through: Date())
        XCTAssertEqual(reopened.pending.map(\.messageID), ["enabled"])
        XCTAssertTrue(try MergeBTriggerStore(file: file).isEnabled)
    }

    func testRealMessageVariants() {
        for text in ["Yap更新客户端11.8.1 oaa更新149 @刘一夫", "Yap 客户端更新 v11.8.1，oaa更新149", "Yap 多元管理 更新客户端11.8.1 oaa更新149", "Yap，更新客户端11.8.1", "Yap: 更新客户端：11.8.1"] {
            let request = MergeBRequest.parse(text)
            XCTAssertEqual(request?.codeName, "Yap")
            XCTAssertEqual(request?.version, "11.8.1")
        }
    }

    func testFirstMergePreservesBothVersionsAndFullIdentity() {
        let text = "AquaHawk 首次合b 1.0.1\n客户端v11.8.3\ncom.kuvi.daro\ndisplay name：Pocket Master-Micro Invoices"
        let request = MergeBRequest.parse(text)
        XCTAssertEqual(request?.codeName,"AquaHawk")
        XCTAssertEqual(request?.version,"11.8.3")
        XCTAssertTrue(request?.prompt.contains("1.0.1") == true)
        XCTAssertTrue(request?.prompt.contains("com.kuvi.daro") == true)
        XCTAssertFalse(request?.prompt.contains("plan --json") == true)
        XCTAssertNil(MergeBRequest.parse(text + "\nOtherBird 首次合b 1.0.2"))
    }

    func testAmbiguousAndNonUpdateMessagesDoNotLaunch() {
        for text in ["Yap oaa更新149", "请问 Yap 更新客户端11.8.1了吗", "Yap 更新客户端11.8.1.2", "Yap 客户端v11.7.1 -> v11.6.5", "Yap 更新客户端11.8.1\nBeddy 更新客户端11.8.1", "$(touch /tmp/x) 更新客户端11.8.1"] {
            XCTAssertNil(MergeBRequest.parse(text), text)
        }
    }

    func testBootstrapDeduplicationAndRestart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("triggers.json")
        let store = try MergeBTriggerStore(file: file)
        let old = event("old")
        try store.receive([old], through: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(store.pending.isEmpty)
        try store.receive([old, event("new")], through: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(store.pending.map(\.messageID), ["new"])
        try store.setThread("thread-1", for: "new")
        let reopened = try MergeBTriggerStore(file: file)
        XCTAssertEqual(reopened.pending.first?.threadID, "thread-1")
        try reopened.finish("new", error: nil)
        try reopened.receive([event("new")], through: Date(timeIntervalSince1970: 300))
        XCTAssertTrue(reopened.pending.isEmpty)
    }

    func testOnlyValidatedTargetGroupBatchIsAccepted() throws {
        let payload = #"{"ok":true,"data":{"has_more":false,"messages":[{"chat_id":"wrong","content":"Yap更新客户端11.8.1","create_time":"2026-09-14 15:34","message_id":"om_1"}]}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try MergeBGroupBatch.events(from: payload))
        let good = String(data: payload, encoding: .utf8)!.replacingOccurrences(of: "wrong", with: MergeBGroupBatch.chatID).data(using: .utf8)!
        let events = try MergeBGroupBatch.events(from: good)
        XCTAssertGreaterThan(events[0].createdAt.timeIntervalSince1970, 1_700_000_000)
        let incomplete = String(data: good, encoding: .utf8)!.replacingOccurrences(of: "\"has_more\":false", with: "\"has_more\":true").data(using: .utf8)!
        XCTAssertThrowsError(try MergeBGroupBatch.events(from: incomplete))
        let truncated = String(data: good, encoding: .utf8)!.replacingOccurrences(of: "\"ok\":true", with: "\"meta\":{\"pagination\":{\"complete\":false}},\"ok\":true").data(using: .utf8)!
        XCTAssertThrowsError(try MergeBGroupBatch.events(from: truncated))
    }

    func testGroupParsingKeepsFullBodyToDetectMultipleRequests() throws {
        let content = "Yap 更新客户端11.8.1 " + String(repeating: " ", count: 600) + " Beddy 更新客户端11.8.1"
        let payload: [String: Any] = ["ok": true, "data": ["has_more": false, "messages": [["chat_id": MergeBGroupBatch.chatID, "message_id": "long", "create_time": "2026-09-14 15:34", "content": content]]]]
        let events = try MergeBGroupBatch.events(from: JSONSerialization.data(withJSONObject: payload))
        XCTAssertNil(MergeBRequest.parse(events[0].body))
    }

    private func event(_ id: String) -> AppEvent {
        AppEvent(source: .feishu, sourceEventID: id, category: "跑流程群", title: "群消息", body: "Yap更新客户端11.8.1 oaa更新149", url: nil, createdAt: Date())
    }
}

import XCTest
@testable import ZhixiCenterCore

final class FeishuParserTests: XCTestCase {
    func testSearchResultBecomesFeishuEvent() throws {
        let json = #"{"ok":true,"identity":"user","data":{"has_more":false,"page_token":"","total":1,"messages":[{"chat_id":"oc_1","chat_partner":{"open_id":"ou_2"},"chat_type":"p2p","content":"{\"text\":\"你好 lelele\"}","create_time":"1700000000000","deleted":false,"message_app_link":"https://applink.feishu.cn/client/message/open?messageId=om_1","message_id":"om_1","message_position":1,"msg_type":"text","sender":{"id":"ou_1","id_type":"open_id","name":"张三","sender_type":"user","tenant_key":"t_1"},"updated":false}]}}"#.data(using: .utf8)!

        let events = try FeishuParser.events(from: json, category: "私信")

        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].sourceEventID, "om_1")
        XCTAssertEqual(events[0].title, "张三")
        XCTAssertEqual(events[0].body, "你好 lelele")
        XCTAssertEqual(events[0].url?.absoluteString, "feishu://client/message/open?messageId=om_1")
        XCTAssertEqual(events[0].createdAt, Date(timeIntervalSince1970: 1_700_000_000))
    }
    func testKeepsFullMessageForTaskAnalysis() throws {
        let text = String(repeating: "任务详情", count: 300)
        let content = String(data: try JSONSerialization.data(withJSONObject: ["text": text]), encoding: .utf8)!
        let data = try JSONSerialization.data(withJSONObject: ["data": ["messages": [["content": content, "create_time": "1700000000000", "message_id": "long", "chat_id": "oc_1", "chat_type": "p2p", "sender": ["name": "张三", "id": "ou_1"]]]]])
        let event = try XCTUnwrap(FeishuParser.events(from: data, category: "私信").first)
        XCTAssertEqual(event.body, text)
    }

}

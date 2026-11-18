import XCTest
@testable import ZhixiCenterCore

final class GotYourFilesParserTests: XCTestCase {
    func testInboxMessageBecomesDirectoryChangeEvent() throws {
        let json = #"{"ok":true,"messages":[{"id":"1700000000000-1","ts":1700000000000,"method":"POST","msg":"Beam-合B：有更新；下载地址：https://example.com/download?p=Beam","from":"192.168.201.30"}],"autoDownloadedIds":[]}"#.data(using: .utf8)!

        let events = try GotYourFilesParser.events(fromInbox: json)

        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].source, .gotYourFiles)
        XCTAssertEqual(events[0].sourceEventID, "1700000000000-1")
        XCTAssertEqual(events[0].category, "目录变化")
        XCTAssertEqual(events[0].url?.absoluteString, "https://example.com/download?p=Beam")
        XCTAssertEqual(events[0].createdAt, Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testSSEDecoderKeepsPartialMessageUntilComplete() throws {
        var decoder = SSEDecoder()
        let first = Data("data: {\"type\":\"message\",\"message\":{\"id\":\"1\",\"ts\":1700000000000,\"method\":\"POST\",\"msg\":\"更新\"".utf8)
        let second = Data(",\"from\":\"peer\"}}\n\n".utf8)

        XCTAssertTrue(decoder.append(first).isEmpty)
        let payloads = decoder.append(second)

        XCTAssertEqual(payloads.count, 1)
        XCTAssertEqual(try GotYourFilesParser.event(fromSSEData: payloads[0])?.sourceEventID, "1")
    }
}

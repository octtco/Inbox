import Foundation

public enum GotYourFilesParser {
    private struct Inbox: Decodable {
        let messages: [Message]
    }

    private struct Message: Decodable {
        let id: String
        let ts: Double
        let msg: String
    }

    public static func events(fromInbox data: Data) throws -> [AppEvent] {
        try JSONDecoder().decode(Inbox.self, from: data).messages.map(makeEvent)
    }

    public static func event(fromSSEData data: Data) throws -> AppEvent? {
        struct Payload: Decodable {
            let type: String
            let message: Message?
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        return payload.type == "message" ? payload.message.map(makeEvent) : nil
    }

    private static func makeEvent(from message: Message) -> AppEvent {
        AppEvent(
            source: .gotYourFiles,
            sourceEventID: message.id,
            category: "目录变化",
            title: "A 面目录变化",
            body: String(message.msg.prefix(500)),
            url: firstURL(in: message.msg),
            createdAt: Date(timeIntervalSince1970: message.ts / 1_000)
        )
    }

    private static func firstURL(in text: String) -> URL? {
        let pattern = #"https?://[^\s`\"”]+"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        let value = text[range].trimmingCharacters(in: CharacterSet(charactersIn: "，。；;、"))
        return URL(string: value)
    }
}

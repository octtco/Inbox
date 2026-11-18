import Foundation

public enum FeishuParser {
    private struct Response: Decodable {
        let data: ResultData
    }

    private struct ResultData: Decodable {
        let messages: [Message]
    }

    private struct Message: Decodable {
        struct Sender: Decodable {
            let name: String?
        }

        let content: String
        let createTime: String
        let deleted: Bool?
        let messageAppLink: String?
        let messageID: String
        let sender: Sender?

        enum CodingKeys: String, CodingKey {
            case content, deleted, sender
            case createTime = "create_time"
            case messageAppLink = "message_app_link"
            case messageID = "message_id"
        }
    }

    public static func events(from data: Data, category: String, bodyLimit: Int? = nil) throws -> [AppEvent] {
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let rawMessages = (root?["data"] as? [String: Any])?["messages"] as? [[String: Any]] ?? []
        var contexts: [String: String] = [:]
        for raw in rawMessages {
            if let id = raw["message_id"] as? String, let encoded = try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys]) {
                contexts[id] = String(data: encoded, encoding: .utf8)
            }
        }
        return try JSONDecoder().decode(Response.self, from: data).data.messages.compactMap { message in
            guard message.deleted != true else { return nil }
            let createdAt: Date
            if let milliseconds = Double(message.createTime) {
                createdAt = Date(timeIntervalSince1970: milliseconds / 1_000)
            } else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
                formatter.dateFormat = "yyyy-MM-dd HH:mm"
                createdAt = formatter.date(from: message.createTime) ?? Date(timeIntervalSince1970: 0)
            }
            return AppEvent(
                source: .feishu,
                sourceEventID: message.messageID,
                category: category,
                title: message.sender?.name?.nonEmpty ?? "飞书消息",
                body: String(body(from: message.content).prefix(bodyLimit ?? Int.max)),
                url: message.messageAppLink
                    .flatMap(URL.init(string:))
                    .flatMap { clientURL(from: $0) },
                createdAt: createdAt,
                feishuContext: contexts[message.messageID]
            )
        }
    }

    public static func clientURL(from url: URL) -> URL? {
        if url.scheme == "feishu" { return url }
        guard url.scheme == "https",
              url.host == "applink.feishu.cn",
              url.path.hasPrefix("/client/") else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = "feishu"
        components?.host = "client"
        components?.path = String(url.path.dropFirst("/client".count))
        return components?.url
    }

    private static func body(from content: String) -> String {
        guard let data = content.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = object["text"] as? String else {
            return content
        }
        return text
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

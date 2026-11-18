import Foundation

public enum EventSource: String, Codable, CaseIterable, Sendable {
    case feishu
    case gotYourFiles = "gotyourfiles"
    case codex
}

public struct AppEvent: Equatable, Sendable {
    public let id: String
    public let source: EventSource
    public let sourceEventID: String
    public let category: String
    public let title: String
    public let body: String
    public let url: URL?
    public let createdAt: Date
    public let receivedAt: Date
    public let readAt: Date?
    public let feishuContext: String?

    public init(
        id: String = UUID().uuidString,
        source: EventSource,
        sourceEventID: String,
        category: String,
        title: String,
        body: String,
        url: URL?,
        createdAt: Date,
        receivedAt: Date = Date(),
        readAt: Date? = nil,
        feishuContext: String? = nil
    ) {
        self.id = id
        self.source = source
        self.sourceEventID = sourceEventID
        self.category = category
        self.title = title
        self.body = body
        self.url = url
        self.createdAt = createdAt
        self.receivedAt = receivedAt
        self.readAt = readAt
        self.feishuContext = feishuContext
    }

    public func markedRead(at date: Date) -> AppEvent {
        AppEvent(
            id: id,
            source: source,
            sourceEventID: sourceEventID,
            category: category,
            title: title,
            body: body,
            url: url,
            createdAt: createdAt,
            receivedAt: receivedAt,
            readAt: date,
            feishuContext: feishuContext
        )
    }
}

public enum EventListUpdater {
    public static func markRead(id: String, at date: Date, in events: [AppEvent]) -> [AppEvent] {
        events.map { $0.id == id ? $0.markedRead(at: date) : $0 }
    }
}

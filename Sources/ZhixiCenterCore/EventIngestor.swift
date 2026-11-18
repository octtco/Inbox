import Foundation

public final class EventIngestor: @unchecked Sendable {
    private let store: EventStore

    public init(store: EventStore) {
        self.store = store
    }

    public func ingest(_ events: [AppEvent], source: EventSource) throws -> [AppEvent] {
        if try !store.isSourceInitialized(source) {
            for event in events {
                try store.insert(event.markedRead(at: event.receivedAt))
            }
            try store.setSourceInitialized(source)
            return []
        }

        return try events.filter { try store.insert($0) }
    }
}

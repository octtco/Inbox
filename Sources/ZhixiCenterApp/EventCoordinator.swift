import Foundation
import UserNotifications

final class NotificationSettings {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var isEnabled: Bool {
        get { defaults.object(forKey: "notificationsEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "notificationsEnabled") }
    }
}

final class EventCoordinator {
    var onReload: (() -> Void)?
    var onStatus: ((String, EventSource) -> Void)?

    private let ingestor: EventIngestor

    private let settings: NotificationSettings
    private let notify: (AppEvent) -> Void

    init(store: EventStore, defaults: UserDefaults = .standard,
         notify: @escaping (AppEvent) -> Void = EventCoordinator.sendNotification) {
        ingestor = EventIngestor(store: store)
        settings = NotificationSettings(defaults: defaults)
        self.notify = notify
    }

    func receive(_ events: [AppEvent], source: EventSource) {
        do {
            let newEvents = try ingestor.ingest(events, source: source)
            if settings.isEnabled {
                newEvents.filter { $0.readAt == nil }.forEach(notify)
            }
            onReload?()
        } catch {
            onStatus?("保存失败", source)
        }
    }

    func receiveCodexHook(_ data: Data) {
        do {
            receive([try CodexHookParser.event(from: data)], source: .codex)
        } catch {
            onStatus?("事件无效", .codex)
        }
    }

    private static func sendNotification(for event: AppEvent) {
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = event.body
        content.sound = .default
        content.threadIdentifier = event.source.rawValue
        let request = UNNotificationRequest(identifier: event.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

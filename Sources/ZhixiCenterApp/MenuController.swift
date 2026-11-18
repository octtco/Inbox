import AppKit
import ServiceManagement
import UserNotifications

final class MenuController: NSObject, NSMenuDelegate {
    var onToggleTodo: (() -> Void)?
    var onOpenTodoHistory: (() -> Void)?
    var onTodoSettings: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onOpenApp: (() -> Void)?
    var onReadStateChanged: (() -> Void)?

    private let notificationSettings = NotificationSettings()
    private let store: EventStore
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var displayedEvents: [AppEvent] = []
    private var unreadCount = 0

    init(store: EventStore) {
        self.store = store
        super.init()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.image = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: "知悉中心")
        statusItem.button?.imagePosition = .imageLeading
    }

    func menuWillOpen(_ menu: NSMenu) {
        reload()
    }

    func reload() {
        do {
            displayedEvents = try store.fetchEvents(unreadOnly: true, limit: 20)
            unreadCount = try store.unreadCount()
            statusItem.button?.title = unreadCount > 0 ? " \(unreadCount)" : ""
        } catch {
            displayedEvents = []
            unreadCount = 0
        }

        menu.removeAllItems()
        addAction("打开知悉中心", action: #selector(openApp), keyEquivalent: "o")
        addAction("历史 Todo", action:#selector(openTodoHistory))
        addAction("显示 / 隐藏悬浮待办", action:#selector(toggleTodo))
        addAction("AI 与待办设置…", action:#selector(todoSettings))
        menu.addItem(.separator())

        if displayedEvents.isEmpty {
            let item = NSMenuItem(title: "暂无未读消息", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        } else {
            for (index, event) in displayedEvents.enumerated() {
                let item = NSMenuItem(
                    title: "● \(sourceIcon(event.source)) \(event.title) — \(String(event.body.prefix(70)))",
                    action: #selector(openEvent(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.tag = index
                menu.addItem(item)
            }
            if unreadCount > displayedEvents.count {
                addAction("还有 \(unreadCount - displayedEvents.count) 条未读消息…", action: #selector(openApp))
            }
        }

        menu.addItem(.separator())
        let markAllItem = addAction("全部标为已读", action: #selector(markAllRead))
        markAllItem.isEnabled = unreadCount > 0
        addAction("立即刷新", action: #selector(refresh))

        let notificationItem = addAction("开启通知", action: #selector(toggleNotifications))
        notificationItem.state = notificationSettings.isEnabled ? .on : .off

        let loginItem = NSMenuItem(title: "登录时启动", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(.separator())
        addAction("退出知悉中心", action: #selector(quit))
    }

    @discardableResult
    private func addAction(_ title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        menu.addItem(item)
        return item
    }

    private func sourceIcon(_ source: EventSource) -> String {
        switch source {
        case .feishu: return "飞书"
        case .gotYourFiles: return "A 面"
        case .codex: return "Codex"
        }
    }

    @objc private func openEvent(_ sender: NSMenuItem) {
        guard displayedEvents.indices.contains(sender.tag) else { return }
        let event = displayedEvents[sender.tag]
        try? store.markRead(id: event.id)
        reload()
        onReadStateChanged?()
        EventOpener.open(event)
    }

    @objc private func markAllRead() {
        try? store.markAllRead()
        reload()
        onReadStateChanged?()
    }

    @objc private func openTodoHistory() {onOpenTodoHistory?()}
    @objc private func toggleTodo() {onToggleTodo?()}
    @objc private func todoSettings() {onTodoSettings?()}
    @objc private func openApp() {
        onOpenApp?()
    }

    @objc private func refresh() {
        onRefresh?()
    }

    @objc private func toggleNotifications() {
        notificationSettings.isEnabled.toggle()
        let center = UNUserNotificationCenter.current()
        if notificationSettings.isEnabled {
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        } else {
            center.removeAllPendingNotificationRequests()
        }
        reload()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {}
        reload()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

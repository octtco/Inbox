import AppKit

enum EventOpener {
    static func open(_ event: AppEvent) {
        if event.source == .feishu {
            guard let url = event.url,
                  let clientURL = FeishuParser.clientURL(from: url) else { return }
            NSWorkspace.shared.open(clientURL)
            return
        }
        if let url = event.url {
            NSWorkspace.shared.open(url)
            return
        }
        guard event.source == .codex,
              let url = CodexHookParser.threadURL(from: event.sourceEventID) else { return }
        NSWorkspace.shared.open(url)
    }

    static func canOpen(_ event: AppEvent) -> Bool {
        event.url != nil || (event.source == .codex && CodexHookParser.threadURL(from: event.sourceEventID) != nil)
    }
}

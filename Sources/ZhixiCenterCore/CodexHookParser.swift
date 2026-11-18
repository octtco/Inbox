import Foundation

public enum CodexHookParser {
    private struct StopHook: Decodable {
        let sessionID: String
        let turnID: String
        let cwd: String
        let lastAssistantMessage: String?

        enum CodingKeys: String, CodingKey {
            case cwd
            case sessionID = "session_id"
            case turnID = "turn_id"
            case lastAssistantMessage = "last_assistant_message"
        }
    }

    public static func event(from data: Data, receivedAt: Date = Date()) throws -> AppEvent {
        let hook = try JSONDecoder().decode(StopHook.self, from: data)
        let fallback = URL(fileURLWithPath: hook.cwd).lastPathComponent
        let summary = hook.lastAssistantMessage.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        let sourceEventID = "\(hook.sessionID):\(hook.turnID)"
        return AppEvent(
            source: .codex,
            sourceEventID: sourceEventID,
            category: "本轮结束",
            title: "Codex 本轮已结束",
            body: String(summary.prefix(500)),
            url: threadURL(from: sourceEventID),
            createdAt: receivedAt,
            receivedAt: receivedAt
        )
    }

    public static func threadURL(from sourceEventID: String) -> URL? {
        guard let separator = sourceEventID.firstIndex(of: ":") else { return nil }
        return URL(string: "codex://threads/\(sourceEventID[..<separator])")
    }
}

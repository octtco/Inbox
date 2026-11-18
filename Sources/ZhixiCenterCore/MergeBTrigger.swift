import Foundation

public struct MergeBRequest: Codable, Equatable {
    public let codeName: String
    public let version: String

    public var aVersion: String? = nil
    public var bundleID: String? = nil
    public var displayName: String? = nil
    public var firstMerge: Bool? = nil

    public static func parse(_ text: String) -> MergeBRequest? {
        let range=NSRange(text.startIndex...,in:text)
        func captures(_ pattern: String) -> [String]? {
            let regex=try! NSRegularExpression(pattern:pattern,options:[.caseInsensitive])
            guard let m=regex.firstMatch(in:text,range:range) else{return nil}
            return (1..<m.numberOfRanges).map {Range(m.range(at:$0),in:text).map {String(text[$0])} ?? ""}
        }
        let marker=try! NSRegularExpression(pattern:"更新客户端|客户端更新|首次合[bB]|合[bB]首次")
        guard marker.numberOfMatches(in:text,range:range)==1 else{return nil}
        if let parts=captures(#"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)[ \t]*(?:首次合b|合b首次)[ \t:：]*[vV]?([0-9]+\.[0-9]+(?:\.[0-9]+)?)(?=$|[\s，,。])"#),
           let client=captures(#"(?m)^[ \t]*客户端[ \t:：]*v?([0-9]+\.[0-9]+\.[0-9]+)(?=$|[\s，,。@])"#) {
            var request=MergeBRequest(codeName:parts[0],version:client[0])
            request.aVersion=parts[1];request.firstMerge=true
            request.bundleID=captures(#"(?m)^[ \t]*(?:(?:bundle[ \t]*id)[ \t:：]*)?(com\.[A-Za-z0-9.-]+)[ \t]*$"#)?.first
            request.displayName=captures(#"(?m)^[ \t]*display[ \t]*name[ \t:：]+([^\r\n]+)"#)?.first
            return request
        }
        guard let parts=captures(#"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)(?:[ \t，,:：]+[^\r\n]*?)?[ \t]*(?:更新客户端|客户端更新)[ \t:：]*[vV]?([0-9]+\.[0-9]+\.[0-9]+)(?=$|[\s，,。@])"#) else{return nil}
        return MergeBRequest(codeName:parts[0],version:parts[1])
    }
    public var title: String { "合B · \(codeName) · \(version)" }
    public var prompt: String {
        """
        lelele 已授权知悉中心自动执行此合B任务，使用当前 $merge-b-project（/Users/liuyifu/.codex/skills/merge-b-project/SKILL.md）。
        CodeName=\(codeName)
        A 面版本=\(aVersion ?? "消息未提供，按需只读查询")
        B/客户端版本=\(version)
        Bundle ID=\(bundleID ?? "消息未提供，按需只读查询")
        Display Name=\(displayName ?? "消息未提供，按需只读查询")
        首次合B=\(firstMerge == true ? "是" : "消息未指定，核实既有记录")
        读取Skill及references/workflow.md，排查并说明后连续完成准备、步骤1–15和编译，中途不再例行确认。
        唯一例行人工节点：步骤15和编译后等待lelele检查，返回 [[TODO_RESULT:merge_review]]，明确通过后才能步骤16清理打包。
        不自动提交推送、回写飞书或发送消息；其他资料补充不能当成检查通过。
        """
    }
}

public enum MergeBGroupBatch {
    public static let chatID = "oc_1b34ebf2e85a80abe31dccd36704bc69"

    public static func events(from data: Data) throws -> [AppEvent] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["ok"] as? Bool == true,
              let body = root["data"] as? [String: Any],
              body["has_more"] as? Bool == false,
              let messages = body["messages"] as? [[String: Any]],
              messages.allSatisfy({ $0["chat_id"] as? String == chatID }) else {
            throw NSError(domain: "MergeBGroupBatch", code: 1, userInfo: [NSLocalizedDescriptionKey: "群消息不完整或群身份不匹配，未推进同步位置"])
        }
        if let meta = root["meta"] as? [String: Any],
           let pagination = meta["pagination"] as? [String: Any],
           pagination["complete"] as? Bool == false {
            throw NSError(domain: "MergeBGroupBatch", code: 2, userInfo: [NSLocalizedDescriptionKey: "群消息分页未完成，未推进同步位置"])
        }
        return try FeishuParser.events(from: data, category: "跑流程群", bodyLimit: nil)
    }
}

/// 独立于消息已读状态：首轮建立基线，之后先落盘再启动任务。
public final class MergeBTriggerStore {
    public struct Job: Codable {
        public let messageID: String
        public let request: MergeBRequest
        public var threadID: String?
        public var finished = false
        public var error: String?
    }
    private struct State: Codable {
        // Optional fields keep existing trigger records compatible.
        var enabled: Bool?
        var enabledAfter: Date?
        var checkpoint: Date?
        var seen = Set<String>()
        var jobs: [Job] = []
    }
    private let file: URL
    private var state: State
    public var checkpoint: Date? { state.checkpoint }
    public var isEnabled: Bool { state.enabled ?? true }
    public var jobs: [Job] { state.jobs }
    public var pending: [Job] { state.jobs.filter { !$0.finished } }

    public init(file: URL) throws {
        self.file = file
        state = FileManager.default.fileExists(atPath: file.path)
            ? try JSONDecoder().decode(State.self, from: Data(contentsOf: file)) : State()
    }

    public func receive(_ events: [AppEvent], through date: Date) throws {
        var next = state
        for event in events.sorted(by: { $0.createdAt < $1.createdAt }) {
            guard next.seen.insert(event.sourceEventID).inserted else { continue }
            if isEnabled, state.checkpoint != nil,
               state.enabledAfter.map({ event.createdAt > $0 }) ?? true,
               let request = MergeBRequest.parse(event.body) {
                next.jobs.append(Job(messageID: event.sourceEventID, request: request))
            }
        }
        next.checkpoint = date
        try save(next)
    }

    public func setThread(_ threadID: String, for messageID: String) throws {
        var next = state
        guard let index = next.jobs.firstIndex(where: { $0.messageID == messageID }) else { return }
        next.jobs[index].threadID = threadID
        try save(next)
    }

    public func setEnabled(_ enabled: Bool, at date: Date = Date()) throws {
        guard enabled != isEnabled else { return }
        var next = state
        next.enabled = enabled
        // Exclude delayed messages from the disabled period when polling resumes.
        if enabled { next.enabledAfter = date }
        try save(next)
    }

    public func finish(_ messageID: String, error: String?) throws {
        var next = state
        guard let index = next.jobs.firstIndex(where: { $0.messageID == messageID }) else { return }
        next.jobs[index].finished = true
        next.jobs[index].error = error
        try save(next)
    }

    private func save(_ next: State) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        state = next
    }
}

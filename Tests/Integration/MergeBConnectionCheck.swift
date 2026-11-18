import Foundation

/// 手动运行的真实连接验收：隔离状态，绝不执行合B业务。
@main
struct MergeBConnectionCheck {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("zhixi-connection-\(UUID().uuidString)")
        let store = try MergeBTriggerStore(file: directory.appendingPathComponent("triggers.json"))
        let source = FeishuSource()
        let launcher = CodexTaskLauncher()
        var done = false
        var exitStatus: Int32 = 1
        source.groupCheckpoint = { store.checkpoint }
        source.onGroupError = { error in print("GROUP_FAILED: \(error)"); done = true }
        source.onGroupEvents = { events, date in
            do {
                try store.receive(events, through: date)
                guard store.pending.isEmpty else { fatalError("首轮不应创建任务") }
                print("GROUP_BASELINE_OK: \(events.count) messages, zero jobs")
                launcher.launch(threadID: nil, title: "知悉中心 · 接入验收", prompt: "lelele 授权的连接测试，不是业务任务。未提供 CodeName 和 B 面版本，不要执行合B预检或任何工具。只回复：lelele，知悉中心事件接入验证成功。", onThreadCreated: { id in
                    print("CREATED: \(id)")
                }, completion: { result in
                    switch result {
                    case .failure(let error): print("LAUNCH_FAILED: \(error)"); done = true
                    case .success(let id):
                        print("TURN_COMPLETED: \(id)")
                        launcher.launch(threadID: id, title: "不可重复创建", prompt: "不应发送此消息", onThreadCreated: { _ in
                            fatalError("已有轮次不应再次创建")
                        }, completion: { repeated in
                            if case .success(let sameID) = repeated, sameID == id {
                                print("RESTART_DEDUP_OK: \(id)")
                                exitStatus = 0
                            } else { print("RESTART_DEDUP_FAILED: \(repeated)") }
                            done = true
                        })
                    }
                })
            } catch { print("STORE_FAILED: \(error)"); done = true }
        }
        source.refresh()
        let deadline = Date().addingTimeInterval(180)
        while !done && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        print("ISOLATED_STATE: \(directory.path)")
        exit(exitStatus)
    }
}

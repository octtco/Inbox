import Foundation
import TodoCore

/// The group trigger only registers work. All execution goes through the shared Todo queue.
final class MergeBDispatcher {
    let store: MergeBTriggerStore
    private let todoStore: TodoStore
    var onEvent: ((AppEvent) -> Void)?
    var onStatus: ((String) -> Void)?
    init(file: URL, todoStore: TodoStore) throws {
        store=try MergeBTriggerStore(file:file);self.todoStore=todoStore
        // Adopt saved sessions before generic message analysis can dispatch them again.
        for job in store.jobs where job.finished || job.threadID != nil {try register(job)}
    }
    private func register(_ job: MergeBTriggerStore.Job) throws {
        guard let config=BusinessWorkflows.configuration(for:"merge_b") else {throw TodoError.invalid("缺少合B工作规则")}
        try todoStore.registerExternalTask(key:"merge-b:"+job.messageID,messageID:job.messageID,title:job.request.title,instruction:job.request.prompt,configuration:config,workflow:"merge_b",codeName:job.request.codeName,bundleID:job.request.bundleID,threadID:job.threadID,finished:job.finished,error:job.error)
    }
    func setEnabled(_ enabled: Bool) throws {
        try store.setEnabled(enabled)
        for item in todoStore.items where (item.externalKey?.hasPrefix("merge-b:") == true || item.workflow == "merge_b") && !item.deleted && !item.completed {
            if !enabled, let e=item.execution, [.queued,.running,.waiting].contains(e.status) {try todoStore.pauseExecution(item.id,reason:"合B自动执行已关闭")}
            if enabled, item.execution?.status == .paused, item.execution?.waitingReason == "合B自动执行已关闭" {try todoStore.runExecution(item.id)}
        }
        onStatus?(enabled ? "自动合B已开启" : "自动合B已关闭，继续同步消息")
        if enabled {startNext()}
    }
    func receive(_ events: [AppEvent], through date: Date) throws {
        try store.receive(events,through:date);onStatus?("跑流程群已同步");startNext()
    }
    func startNext() {
        guard store.isEnabled else{return}
        do {
            for job in store.pending {
                try register(job)
                // Finished here means handed off; the durable execution log is in TodoStore.
                try store.finish(job.messageID,error:nil)
            }
        } catch {onStatus?("合B任务入队失败："+error.localizedDescription)}
    }
}

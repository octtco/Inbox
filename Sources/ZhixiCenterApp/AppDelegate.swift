import AppKit
import TodoCore
import TodoFeature
import Foundation
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var todoController: FloatingTodoController?
    private var todoStore: TodoStore?
    private var menuController: MenuController?
    private var mainWindowController: MainWindowController?
    private var coordinator: EventCoordinator?
    private var gotYourFilesSource: GotYourFilesSource?
    private var feishuSource: FeishuSource?
    private var codexServer: CodexHookServer?
    private var mergeBDispatcher: MergeBDispatcher?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let directory = try applicationSupportDirectory()
            let store = try EventStore(path: directory.appendingPathComponent("events.sqlite3").path)
            if try !store.isSourceInitialized(.codex) {
                try store.setSourceInitialized(.codex)
            }

            let todoFile=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("FloatingTodo/tasks.json")
            let todoStore=try TodoStore(file:todoFile); self.todoStore=todoStore
            let todoController=FloatingTodoController(store:todoStore,integrated:true);self.todoController=todoController
            let menuController = MenuController(store: store)
            let mainWindowController = MainWindowController(store:store,todoStore:todoStore,floating:todoController)
            let coordinator = EventCoordinator(store: store)
            self.menuController = menuController
            self.mainWindowController = mainWindowController
            self.coordinator = coordinator
            todoController.onOpenInbox = { [weak mainWindowController] in mainWindowController?.showTodoHistory() }
            menuController.onToggleTodo = { [weak todoController] in todoController?.toggleFloating() }
            menuController.onOpenTodoHistory = { [weak mainWindowController] in mainWindowController?.showTodoHistory() }
            menuController.onTodoSettings = { [weak todoController] in todoController?.showSettings() }

            coordinator.onReload = { [weak menuController, weak mainWindowController] in
                menuController?.reload()
                mainWindowController?.reload()
            }
            coordinator.onStatus = { [weak mainWindowController] status, source in
                mainWindowController?.setStatus(status, for: source)
            }

            let gotYourFilesSource = GotYourFilesSource()
            gotYourFilesSource.onEvents = { [weak coordinator] events in
                coordinator?.receive(events, source: .gotYourFiles)
            }
            gotYourFilesSource.onStatus = { [weak mainWindowController] status in
                mainWindowController?.setStatus(status, for: .gotYourFiles)
            }
            self.gotYourFilesSource = gotYourFilesSource

            let feishuSource = FeishuSource()
            feishuSource.onEvents = { [weak coordinator] events in
                coordinator?.receive(events, source: .feishu)
            }
            feishuSource.onStatus = { [weak mainWindowController] status in
                mainWindowController?.setStatus(status, for: .feishu)
            }
            self.feishuSource = feishuSource
            let dispatcher = try MergeBDispatcher(file: directory.appendingPathComponent("merge-b-triggers.json"), todoStore: todoStore)
            self.mergeBDispatcher = dispatcher
            todoController.allowsExecution = { [weak dispatcher] job in job.workflow != "merge_b" || dispatcher?.store.isEnabled == true }
            mainWindowController.setMergeBEnabled(dispatcher.store.isEnabled)
            mainWindowController.onToggleMergeB = { [weak dispatcher, weak mainWindowController] in
                guard let dispatcher else { return }
                do {
                    try dispatcher.setEnabled(!dispatcher.store.isEnabled)
                    mainWindowController?.setMergeBEnabled(dispatcher.store.isEnabled)
                } catch {
                    mainWindowController?.setStatus("开关保存失败：\(error.localizedDescription)", for: .feishu)
                }
            }
            dispatcher.onEvent = { [weak coordinator] event in
                coordinator?.receive([event], source: .codex)
            }
            dispatcher.onStatus = { [weak mainWindowController] status in
                mainWindowController?.setStatus(status, for: .feishu)
            }
            todoController.onExecutionDeferred = { [weak coordinator] job, reason in
                let title=ExecutionPrivacy.redacted(job.title,sources:job.sources)
                let thread=todoStore.items.first {$0.id==job.taskID}?.execution?.threadURL
                coordinator?.receive([AppEvent(source:.codex,sourceEventID:"todo-waiting:"+job.operationID,category:"任务等待",title:title,body:reason,url:thread,createdAt:Date())],source:.codex)
            }
            todoController.onExecutionResult = { [weak coordinator] job, result in
                let body: String
                switch result {
                case .success(let output): body=ExecutionPrivacy.redacted(output.text,sources:job.sources)
                case .failure(let error): body="需要处理："+ExecutionPrivacy.redacted(error.localizedDescription,sources:job.sources)
                }
                let thread=todoStore.items.first {$0.id==job.taskID}?.execution?.threadURL
                coordinator?.receive([AppEvent(source:.codex,sourceEventID:"todo-execution:"+job.operationID,category:"任务执行",title:job.title,body:body,url:thread,createdAt:Date())],source:.codex)
            }
            feishuSource.groupCheckpoint = { [weak dispatcher] in dispatcher?.store.checkpoint }
            feishuSource.onGroupEvents = { [weak dispatcher, weak coordinator] events, date in
                do {
                    let firstBatch = dispatcher?.store.checkpoint == nil
                    try dispatcher?.receive(events, through: date)
                    coordinator?.receive(firstBatch ? events.map { $0.markedRead(at: date) } : events, source: .feishu)
                } catch {
                    dispatcher?.onStatus?("合B消息保存失败：\(error.localizedDescription)")
                }
            }
            feishuSource.onGroupError = { [weak dispatcher] error in
                dispatcher?.onStatus?("跑流程群同步失败：\(error)")
            }

            let codexServer = CodexHookServer()
            codexServer.onEventData = { [weak coordinator] data in
                coordinator?.receiveCodexHook(data)
            }
            codexServer.onStatus = { [weak mainWindowController] status in
                mainWindowController?.setStatus(status, for: .codex)
            }
            self.codexServer = codexServer

            let refreshSources = { [weak gotYourFilesSource, weak feishuSource] in
                gotYourFilesSource?.refresh()
                feishuSource?.refresh()
            }
            menuController.onRefresh = { [weak todoController] in refreshSources();todoController?.refresh() }
            mainWindowController.onRefresh = { [weak todoController] in refreshSources();todoController?.refresh() }
            menuController.onOpenApp = { [weak mainWindowController] in
                mainWindowController?.show()
            }
            menuController.onReadStateChanged = { [weak mainWindowController] in
                mainWindowController?.reload()
            }
            mainWindowController.onReadStateChanged = { [weak menuController] in
                menuController?.reload()
            }

            try todoController.start()
            configureMainMenu()
            if NotificationSettings().isEnabled {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
            gotYourFilesSource.start()
            feishuSource.start()
            codexServer.start()
            dispatcher.startNext()
            menuController.reload()
            mainWindowController.reload()
            mainWindowController.show()
        } catch {
            let alert = NSAlert()
            alert.messageText = "知悉中心无法启动"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        todoController?.stop()
        gotYourFilesSource?.stop()
        feishuSource?.stop()
        codexServer?.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { mainWindowController?.show() }
        return true
    }

    @objc private func showMainWindow() {
        mainWindowController?.show()
    }

    @objc private func showHistory() {mainWindowController?.showTodoHistory()}
    @objc private func toggleTodo() {todoController?.toggleFloating()}
    private func configureMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于知悉中心", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏知悉中心", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出知悉中心", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editItem=NSMenuItem();let edit=NSMenu(title:"编辑")
        for (title,selector,key) in [("撤销",Selector(("undo:")),"z"),("剪切",#selector(NSText.cut(_:)),"x"),("复制",#selector(NSText.copy(_:)),"c"),("粘贴",#selector(NSText.paste(_:)),"v"),("全选",#selector(NSText.selectAll(_:)),"a")] {edit.addItem(withTitle:title,action:selector,keyEquivalent:key)}
        editItem.submenu=edit;mainMenu.addItem(editItem)
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        let showItem = NSMenuItem(title: "知悉中心", action: #selector(showMainWindow), keyEquivalent: "0")
        showItem.target = self
        windowMenu.addItem(showItem)
        let history=NSMenuItem(title:"历史 Todo",action:#selector(showHistory),keyEquivalent:"1");history.target=self;windowMenu.addItem(history)
        let floating=NSMenuItem(title:"显示 / 隐藏悬浮待办",action:#selector(toggleTodo),keyEquivalent:"2");floating.target=self;windowMenu.addItem(floating)
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = mainMenu
    }

    private func applicationSupportDirectory() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("知悉中心", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

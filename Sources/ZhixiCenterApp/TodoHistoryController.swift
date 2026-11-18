import AppKit
import TodoCore
import TodoFeature

final class TodoHistoryController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let store: TodoStore
    private let floating: FloatingTodoController
    private var items: [TodoItem] = []
    private var selectedID: String?
    private var search = ""
    private let table = NSTableView()
    private let status = NSSegmentedControl(labels:["全部","待办","已完成","已删除"],trackingMode:.selectOne,target:nil,action:nil)
    private let dates = NSPopUpButton()
    private let count = NSTextField(labelWithString:"")
    private let detail = NSTextView()
    private let approveButton = NSButton(title:"采用更新",target:nil,action:nil)
    private let dismissButton = NSButton(title:"忽略建议",target:nil,action:nil)
    private let restoreButton = NSButton(title:"还原",target:nil,action:nil)
    private let runButton = NSButton(title:"执行",target:nil,action:nil)
    private let pauseButton = NSButton(title:"暂停",target:nil,action:nil)
    private let codexButton = NSButton(title:"打开 Codex",target:nil,action:nil)
    private let editButton = NSButton(title:"编辑",target:nil,action:nil)
    private let completeButton = NSButton(title:"标记完成",target:nil,action:nil)
    private let sourceButton = NSButton(title:"查看原文",target:nil,action:nil)
    init(store: TodoStore, floating: FloatingTodoController) { self.store=store;self.floating=floating;super.init(nibName:nil,bundle:nil) }
    required init?(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadView() {
        view=NSView()
        let title=NSTextField(labelWithString:"历史 Todo");title.font = .systemFont(ofSize:20,weight:.semibold)
        status.selectedSegment=0;status.target=self;status.action=#selector(filterChanged)
        dates.target=self;dates.action=#selector(filterChanged);dates.setAccessibilityLabel("记录日期筛选")
        count.textColor = .secondaryLabelColor;count.font = .systemFont(ofSize:12)
        let dateLabel=NSTextField(labelWithString:"记录日期")
        let filters=NSStackView(views:[status,dateLabel,dates]);filters.orientation = .horizontal;filters.spacing=10
        let floatButton=NSButton(title:"显示 / 隐藏悬浮待办",target:self,action:#selector(toggleFloating));floatButton.bezelStyle = .rounded
        let heading=NSStackView(views:[title,NSView(),floatButton]);heading.orientation = .horizontal
        let split=NSSplitViewController();split.splitView.isVertical=true;split.splitView.dividerStyle = .thin
        let list=NSViewController();let scroll=NSScrollView();scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        let column=NSTableColumn(identifier:.init("Todo"));table.addTableColumn(column);table.headerView=nil;table.rowHeight=68;table.dataSource=self;table.delegate=self
        table.setAccessibilityLabel("历史待办列表");scroll.documentView=table;list.view=scroll
        let right=NSViewController();let content=NSView();right.view=content
        let textScroll=NSScrollView();textScroll.hasVerticalScroller=true;textScroll.borderType = .noBorder
        detail.isEditable=false;detail.isSelectable=true;detail.font = .systemFont(ofSize:13);detail.textContainerInset=NSSize(width:16,height:16)
        detail.isVerticallyResizable=true;detail.isHorizontallyResizable=false;detail.autoresizingMask = [.width];detail.textContainer?.widthTracksTextView=true;textScroll.documentView=detail
        let actions=NSStackView(views:[editButton,completeButton,sourceButton]);actions.orientation = .horizontal;actions.spacing=8
        let review=NSStackView(views:[approveButton,dismissButton,restoreButton]);review.orientation = .horizontal;review.spacing=8
        let executionActions=NSStackView(views:[runButton,pauseButton,codexButton]);executionActions.orientation = .horizontal;executionActions.spacing=8
        let controls=NSStackView(views:[review,actions,executionActions]);controls.orientation = .vertical;controls.alignment = .leading;controls.spacing=8
        for b in [editButton,completeButton,sourceButton,approveButton,dismissButton,restoreButton,runButton,pauseButton,codexButton] { b.bezelStyle = .rounded;b.target=self }
        runButton.action=#selector(runSelected);pauseButton.action=#selector(pauseSelected);codexButton.action=#selector(openCodexSelected)
        restoreButton.action=#selector(restoreSelected)
        approveButton.action=#selector(approveSelected);dismissButton.action=#selector(dismissSelected)
        editButton.action=#selector(editSelected);completeButton.action=#selector(toggleCompleted);sourceButton.action=#selector(openSources)
        for v in [textScroll,controls] {content.addSubview(v);v.translatesAutoresizingMaskIntoConstraints=false}
        NSLayoutConstraint.activate([textScroll.leadingAnchor.constraint(equalTo:content.leadingAnchor),textScroll.trailingAnchor.constraint(equalTo:content.trailingAnchor),textScroll.topAnchor.constraint(equalTo:content.topAnchor),textScroll.bottomAnchor.constraint(equalTo:controls.topAnchor,constant:-8),controls.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:16),controls.bottomAnchor.constraint(equalTo:content.bottomAnchor,constant:-12)])
        let leftItem=NSSplitViewItem(viewController:list);leftItem.minimumThickness=220
        let rightItem=NSSplitViewItem(viewController:right);rightItem.minimumThickness=280
        split.addSplitViewItem(leftItem);split.addSplitViewItem(rightItem);addChild(split)
        for v in [heading,filters,count,split.view] {view.addSubview(v);v.translatesAutoresizingMaskIntoConstraints=false}
        NSLayoutConstraint.activate([heading.topAnchor.constraint(equalTo:view.topAnchor,constant:20),heading.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:18),heading.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-18),filters.topAnchor.constraint(equalTo:heading.bottomAnchor,constant:14),filters.leadingAnchor.constraint(equalTo:heading.leadingAnchor),count.topAnchor.constraint(equalTo:filters.bottomAnchor,constant:8),count.leadingAnchor.constraint(equalTo:heading.leadingAnchor),split.view.topAnchor.constraint(equalTo:count.bottomAnchor,constant:12),split.view.leadingAnchor.constraint(equalTo:view.leadingAnchor),split.view.trailingAnchor.constraint(equalTo:view.trailingAnchor),split.view.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        NotificationCenter.default.addObserver(self,selector:#selector(storeChanged),name:.todoStoreDidChange,object:nil)
        reload()
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    func setSearch(_ text:String) {search=text;reload()}
    func reload() {
        guard isViewLoaded else {return}
        let selectedDay=dates.selectedItem?.representedObject as? String
        dates.removeAllItems();dates.addItem(withTitle:"所有日期")
        for day in Set(store.items.map(\.historyDay)).sorted(by:>) {dates.addItem(withTitle:day);dates.lastItem?.representedObject=day}
        if let selectedDay, let item=dates.itemArray.first(where:{$0.representedObject as? String == selectedDay}) {dates.select(item)}
        let filter: TodoHistoryStatus? = status.selectedSegment == 0 ? nil : TodoHistoryStatus.allCases[status.selectedSegment-1]
        items=store.history(status:filter,day:dates.selectedItem?.representedObject as? String,search:search)
        count.stringValue="\(items.count) 项 · 记录日期按删除、完成、创建时间归类；旧记录使用原始日期"
        table.reloadData()
        if let selectedID, let row=items.firstIndex(where:{$0.id==selectedID}) {table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)}
        else {self.selectedID=nil;table.deselectAll(nil)}
        updateDetail()
    }
    @objc private func storeChanged(_ note:Notification) {guard let changed=note.object as? TodoStore, changed === store else{return};DispatchQueue.main.async{[weak self] in self?.reload()}}
    @objc private func filterChanged() {selectedID=nil;reload()}
    @objc private func toggleFloating() {floating.toggleFloating()}
    private var selected:TodoItem? {items.first(where:{$0.id==selectedID})}
    private func updateDetail() {
        [runButton,pauseButton,codexButton].forEach{$0.isHidden=true}
        approveButton.isHidden = true;dismissButton.isHidden = true;restoreButton.isHidden = true
        guard let item=selected else {detail.string=items.isEmpty ? "没有匹配的 Todo" : "选择一项查看详情";[editButton,completeButton,sourceButton].forEach{$0.isEnabled=false};return}
        restoreButton.isHidden = !item.deleted
        func time(_ date:Date?) -> String {guard let date else{return "未记录（旧数据）"};let f=DateFormatter();f.dateFormat="yyyy-MM-dd HH:mm";return f.string(from:date)}
        var parts=[item.title,"状态："+item.historyStatus.rawValue+(item.needsReview ? " · 待确认" : "") ]
        if let suggestion=item.suggestedTitle, item.needsReview {
            parts.append("当前内容：\n" + item.title + "\n\n→ " + (item.pendingProposal.map {"待确认"+$0.reviewTitle+"：\n"} ?? (item.suggestedAction == "cancel" ? "建议取消：\n" : "建议更新：\n")) + suggestion)
        }
        if let previous=item.lastAutoUpdatePreviousTitle {parts.append("最近一次表格自动更新：\n"+previous+"\n→ "+item.title)}
        if item.needsReview && !item.deleted && !item.completed {
            approveButton.isHidden=false;dismissButton.isHidden = item.suggestedAction == nil
            approveButton.title = item.pendingProposal.map {"确认"+$0.reviewTitle} ?? (item.suggestedAction == "cancel" ? "确认取消" : item.suggestedAction == "update" ? "采用更新" : "加入待办")
        }
        if let execution=item.execution {
            runButton.isHidden=item.deleted || item.completed || execution.configuration == nil || execution.status == .running
            pauseButton.isHidden=item.deleted || item.completed || ![.running,.queued].contains(execution.status)
            codexButton.isHidden=execution.threadID == nil
            parts.append("执行状态："+execution.status.title)
            if let configuration=execution.configuration {parts.append("工作目录："+configuration.workingDirectory+"\n执行要求："+configuration.prompt+"\nSkill："+(configuration.skillPath ?? "无")+"\n主任务自动执行："+(configuration.automatic ? "开启" : "关闭"))}
            if let waiting=execution.waitingReason {parts.append("等待条件："+waiting)}
            if let result=execution.lastResult {parts.append("最近执行结果：\n"+result)}
            if let error=execution.lastError {parts.append("需要处理：\n"+error)}
            if !execution.operations.isEmpty {parts.append("操作记录：\n"+execution.operations.map{time($0.createdAt)+" · "+$0.status.rawValue+"\n"+$0.instruction+($0.result.map{"\n结果："+$0} ?? "")+($0.error.map{"\n异常："+$0} ?? "")}.joined(separator:"\n\n"))}
        }
        if let reason=item.reason {parts.append("判断依据：\n"+reason)}
        parts += ["原始日期："+item.originalDay,"安排日期："+item.scheduledDay,"截止日期："+(item.deadline ?? "无"),"创建时间："+time(item.createdAt),"更新时间："+time(item.updatedAt)]
        if item.completed {parts.append("完成时间："+time(item.completedAt))};if item.deleted {parts.append("删除时间："+time(item.deletedAt))}
        if let refs=item.sources, !refs.isEmpty {parts.append("来源：\n"+refs.map{$0.title+"\n"+($0.url ?? "")}.joined(separator:"\n\n"))}
        detail.string=ExecutionPrivacy.redacted(parts.joined(separator:"\n\n"),sources:item.sources ?? []);editButton.isEnabled = !item.deleted;completeButton.isEnabled = !item.deleted;completeButton.title=item.completed ? "恢复为待办" : "标记完成";sourceButton.isEnabled = !(item.sources ?? []).isEmpty
    }
    @objc private func runSelected() {if let item=selected {floating.runExecution(item)}}
    @objc private func pauseSelected() {if let item=selected {floating.pauseExecution(item)}}
    @objc private func openCodexSelected() {if let item=selected {floating.openCodex(item)}}
    @objc private func restoreSelected() {
        guard let item=selected, item.deleted else{return}
        do {try store.restore(item.id);reload()}
        catch {let alert=NSAlert();alert.messageText="还原失败";alert.informativeText=error.localizedDescription;alert.runModal()}
    }
    @objc private func approveSelected() { reviewSelected(approve:true) }
    @objc private func dismissSelected() { reviewSelected(approve:false) }
    private func reviewSelected(approve:Bool) {
        guard let item=selected else{return}
        do { if approve {try store.approve(item.id)} else {try store.dismissSuggestion(item.id)};reload() }
        catch {let alert=NSAlert();alert.messageText="待办保存失败";alert.informativeText=error.localizedDescription;alert.runModal()}
    }
    @objc private func editSelected() {if let item=selected {floating.edit(item,parent:view.window)}}
    @objc private func toggleCompleted() {
        guard let item=selected else{return}
        do {try store.toggle(item.id);if item.completed {try store.roll(to:Day.string())};reload()} catch {let alert=NSAlert();alert.messageText="待办保存失败";alert.informativeText=error.localizedDescription;alert.runModal()}
    }
    @objc private func openSources() {if let item=selected {floating.showSources(item,parent:view.window)}}
    func numberOfRows(in tableView:NSTableView)->Int {items.count}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        let item=items[row],cell=NSTableCellView()
        let title=NSTextField(labelWithString:item.title);title.font = .systemFont(ofSize:13,weight:.medium);title.lineBreakMode = .byTruncatingTail
        let subtitle=NSTextField(labelWithString:item.historyStatus.rawValue+" · "+item.historyDay+(item.needsReview ? " · 待确认" : ""));subtitle.font = .systemFont(ofSize:11);subtitle.textColor = .secondaryLabelColor
        for v in [title,subtitle] {cell.addSubview(v);v.translatesAutoresizingMaskIntoConstraints=false}
        NSLayoutConstraint.activate([title.topAnchor.constraint(equalTo:cell.topAnchor,constant:12),title.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:12),title.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-12),subtitle.topAnchor.constraint(equalTo:title.bottomAnchor,constant:6),subtitle.leadingAnchor.constraint(equalTo:title.leadingAnchor),subtitle.trailingAnchor.constraint(equalTo:title.trailingAnchor)])
        return cell
    }
    func tableViewSelectionDidChange(_ notification:Notification) {selectedID=items.indices.contains(table.selectedRow) ? items[table.selectedRow].id : nil;updateDetail()}
}

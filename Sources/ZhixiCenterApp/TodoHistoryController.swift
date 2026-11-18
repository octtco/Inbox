import AppKit
import TodoCore
import TodoFeature
import TodoUI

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
    private let sections = NSStackView()
    private let detailScroll = NSScrollView()
    private var expandedSections: Set<String> = []
    private let detailTitle = NSTextField(wrappingLabelWithString: "选择一项待办")
    private let detailStatus = NSTextField(labelWithString: "任务详情")
    private let controls = NSStackView()
    private var actionRows: [NSStackView] = []
    private let approveButton = WorkspaceButton(title:"采用更新",target:nil,action:nil)
    private let dismissButton = WorkspaceButton(title:"忽略建议",target:nil,action:nil)
    private let restoreButton = WorkspaceButton(title:"还原",target:nil,action:nil)
    private let runButton = WorkspaceButton(title:"执行",target:nil,action:nil)
    private let pauseButton = WorkspaceButton(title:"暂停",target:nil,action:nil)
    private let codexButton = WorkspaceButton(title:"打开 Codex",target:nil,action:nil)
    private let editButton = WorkspaceButton(title:"编辑",target:nil,action:nil)
    private let completeButton = WorkspaceButton(title:"标记完成",target:nil,action:nil)
    private let sourceButton = WorkspaceButton(title:"查看原文",target:nil,action:nil)
    init(store: TodoStore, floating: FloatingTodoController) { self.store=store;self.floating=floating;super.init(nibName:nil,bundle:nil) }
    required init?(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadView() {
        view = WorkspaceSurface(WorkspaceStyle.surface)
        let title = NSTextField(labelWithString: "任务")
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        status.selectedSegment = 0; status.target = self; status.action = #selector(filterChanged)
        status.segmentStyle = .rounded
        dates.target = self; dates.action = #selector(filterChanged)
        dates.setAccessibilityLabel("记录日期筛选")
        count.textColor = WorkspaceStyle.muted; count.font = .systemFont(ofSize: 11)
        count.lineBreakMode = .byTruncatingTail
        let dateLabel = NSTextField(labelWithString: "记录日期")
        dateLabel.font = .systemFont(ofSize: 11); dateLabel.textColor = WorkspaceStyle.muted
        let filters = NSStackView(views: [status, NSView(), dateLabel, dates])
        filters.orientation = .horizontal; filters.spacing = 10
        dates.widthAnchor.constraint(equalToConstant: 128).isActive = true
        let floatButton = WorkspaceButton(title: "悬浮待办", target: self, action: #selector(toggleFloating))
        floatButton.toolTip = "显示或隐藏桌面的悬浮待办"
        WorkspaceStyle.button(floatButton, symbol: "rectangle.on.rectangle")
        let heading = NSStackView(views: [title, NSView(), floatButton])
        heading.orientation = .horizontal
        let split = NSSplitViewController()
        split.splitView.isVertical = true; split.splitView.dividerStyle = .thin
        let list = NSViewController()
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let column = NSTableColumn(identifier: .init("Todo"))
        table.addTableColumn(column); table.headerView = nil; table.rowHeight = 76
        table.backgroundColor = .clear; table.focusRingType = .none
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.dataSource = self; table.delegate = self
        table.setAccessibilityLabel("历史待办列表")
        scroll.documentView = table; list.view = scroll
        let right = NSViewController()
        let content = WorkspaceSurface(WorkspaceStyle.surface); right.view = content
        detailTitle.identifier = .init("todo-detail-title")
        detailTitle.font = .systemFont(ofSize: 22, weight: .semibold)
        detailTitle.isSelectable = true; detailTitle.maximumNumberOfLines = 3
        detailTitle.lineBreakMode = .byWordWrapping
        detailTitle.cell?.wraps = true; detailTitle.cell?.isScrollable = false
        detailStatus.font = .systemFont(ofSize: 11, weight: .semibold)
        detailStatus.textColor = WorkspaceStyle.accent
        detailScroll.identifier = .init("todo-detail-scroll")
        detailScroll.hasVerticalScroller = true; detailScroll.autohidesScrollers = true
        detailScroll.drawsBackground = false; detailScroll.borderType = .noBorder
        let document = TaskDetailDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        sections.orientation = .vertical; sections.alignment = .leading; sections.spacing = 0
        sections.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(sections); detailScroll.documentView = document
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: detailScroll.contentView.widthAnchor),
            sections.topAnchor.constraint(equalTo: document.topAnchor),
            sections.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            sections.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            sections.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
        let actions = NSStackView(views: [completeButton, editButton, sourceButton])
        let review = NSStackView(views: [approveButton, dismissButton, restoreButton])
        let executionActions = NSStackView(views: [runButton, pauseButton, codexButton])
        actionRows = [review, executionActions, actions]
        controls.orientation = .vertical; controls.alignment = .leading; controls.spacing = 8
        for row in actionRows {
            row.orientation = .horizontal; row.spacing = 8; controls.addArrangedSubview(row)
        }
        for button in [editButton, completeButton, sourceButton, approveButton, dismissButton, restoreButton, runButton, pauseButton, codexButton] {
            WorkspaceStyle.button(button); button.target = self
        }
        runButton.action = #selector(runSelected); pauseButton.action = #selector(pauseSelected)
        codexButton.action = #selector(openCodexSelected); restoreButton.action = #selector(restoreSelected)
        approveButton.action = #selector(approveSelected); dismissButton.action = #selector(dismissSelected)
        editButton.action = #selector(editSelected); completeButton.action = #selector(toggleCompleted)
        sourceButton.action = #selector(openSources)
        for child in [detailStatus, detailTitle, detailScroll, controls] {
            content.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            detailStatus.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
            detailStatus.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            detailStatus.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            detailTitle.topAnchor.constraint(equalTo: detailStatus.bottomAnchor, constant: 10),
            detailTitle.leadingAnchor.constraint(equalTo: detailStatus.leadingAnchor),
            detailTitle.trailingAnchor.constraint(equalTo: detailStatus.trailingAnchor),
            controls.topAnchor.constraint(equalTo: detailTitle.bottomAnchor, constant: 18),
            controls.leadingAnchor.constraint(equalTo: detailStatus.leadingAnchor),
            controls.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24),
            detailScroll.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 24),
            detailScroll.leadingAnchor.constraint(equalTo: detailStatus.leadingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: detailStatus.trailingAnchor),
            detailScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)

        ])
        let leftItem = NSSplitViewItem(viewController: list); leftItem.minimumThickness = 280; leftItem.maximumThickness = 380
        let rightItem = NSSplitViewItem(viewController: right); rightItem.minimumThickness = 360
        split.addSplitViewItem(leftItem); split.addSplitViewItem(rightItem); addChild(split)
        for child in [heading, filters, count, split.view] {
            view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            heading.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            filters.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 14),
            filters.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            filters.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            count.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 10),
            count.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            count.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            split.view.topAnchor.constraint(equalTo: count.bottomAnchor, constant: 12),
            split.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            split.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: .todoStoreDidChange, object: nil)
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
        count.stringValue = "\(items.count) 项记录"
        count.toolTip = "记录日期按删除、完成、创建时间归类；旧记录使用原始日期"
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
        defer { updateActions() }
        guard let item = selected else {
            detailTitle.stringValue = items.isEmpty ? "暂无待办记录" : "选择一项待办"
            detailTitle.toolTip = nil; detailStatus.stringValue = "任务详情"
            clearSections()
            let hint = NSTextField(wrappingLabelWithString: items.isEmpty ? "试试切换状态、日期，或调整搜索关键词。" : "在左侧选择一项，查看安排、执行进度与消息来源。")
            hint.font = .systemFont(ofSize: 13); hint.textColor = WorkspaceStyle.muted
            sections.addArrangedSubview(hint)
            hint.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
            controls.isHidden = true
            return
        }
        controls.isHidden = false
        detailTitle.stringValue = item.title; detailTitle.toolTip = item.title
        detailStatus.stringValue = item.historyStatus.rawValue + (item.needsReview ? " · 待确认" : "") + (item.execution.map { " · " + $0.status.title } ?? "")
        restoreButton.isHidden = !item.deleted
        func time(_ date:Date?) -> String {guard let date else{return "未记录（旧数据）"};let f=DateFormatter();f.dateFormat="yyyy-MM-dd HH:mm";return f.string(from:date)}
        var parts = ["日程安排\n安排日期：" + item.scheduledDay + "\n截止日期：" + (item.deadline ?? "无")]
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
            if let waiting=execution.waitingReason {parts.append("等待条件："+waiting)}
            if let result=execution.lastResult {parts.append("最近执行结果：\n"+result)}
            if let error=execution.lastError {parts.append("需要处理：\n"+error)}
            if let configuration=execution.configuration {parts.append("执行配置\n工作目录："+configuration.workingDirectory+"\n执行要求："+configuration.prompt+"\nSkill："+(configuration.skillPath ?? "无")+"\n主任务自动执行："+(configuration.automatic ? "开启" : "关闭"))}
            if !execution.operations.isEmpty {parts.append("操作记录：\n"+execution.operations.map{time($0.createdAt)+" · "+$0.status.rawValue+"\n"+$0.instruction+($0.result.map{"\n结果："+$0} ?? "")+($0.error.map{"\n异常："+$0} ?? "")}.joined(separator:"\n\n"))}
        }
        if let reason=item.reason {parts.append("判断依据：\n"+reason)}
        parts.append("记录信息\n原始日期：" + item.originalDay + "\n创建时间：" + time(item.createdAt) + "\n更新时间：" + time(item.updatedAt))
        if item.completed {parts.append("完成时间："+time(item.completedAt))};if item.deleted {parts.append("删除时间："+time(item.deletedAt))}
        if let refs=item.sources, !refs.isEmpty {parts.append("来源：\n"+refs.map{$0.title+"\n"+($0.url ?? "")}.joined(separator:"\n\n"))}
        renderSections(parts, item: item);editButton.isEnabled = !item.deleted;completeButton.isEnabled = !item.deleted;completeButton.title=item.completed ? "恢复为待办" : "标记完成";sourceButton.isEnabled = !(item.sources ?? []).isEmpty
    }
    private func clearSections() {
        for child in sections.arrangedSubviews { sections.removeArrangedSubview(child); child.removeFromSuperview() }
    }
    private func renderSections(_ values: [String], item: TodoItem) {
        let offset = detailScroll.contentView.bounds.origin
        clearSections()
        let folded: Set<String> = ["执行配置", "操作记录", "记录信息", "来源"]
        for value in values {
            if value.hasPrefix("日程安排\n") {
                let properties = NSStackView()
                properties.orientation = .horizontal; properties.distribution = .fillEqually
                properties.alignment = .top; properties.spacing = 16
                properties.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
                for (name, value) in [("安排日期", item.scheduledDay), ("截止日期", item.deadline ?? "未设置")] {
                    let nameLabel = NSTextField(labelWithString: name)
                    nameLabel.font = .systemFont(ofSize: 11); nameLabel.textColor = WorkspaceStyle.muted
                    let valueLabel = NSTextField(labelWithString: value)
                    valueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
                    valueLabel.isSelectable = true
                    let column = NSStackView(views: [nameLabel, valueLabel])
                    column.orientation = .vertical; column.alignment = .leading; column.spacing = 7
                    properties.addArrangedSubview(column)
                }
                sections.addArrangedSubview(properties)
                properties.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
                continue
            }
            let safe = ExecutionPrivacy.redacted(value, sources: item.sources ?? [])
            let separator = safe.firstIndex(of: "\n") ?? safe.firstIndex(of: "：")
            let heading = separator.map { String(safe[..<$0]).trimmingCharacters(in: CharacterSet(charactersIn: "：")) } ?? safe
            let body = separator.map { String(safe[safe.index(after: $0)...]) } ?? ""
            // A flat reading surface: only the secondary details need disclosure controls.
            let collapsible = folded.contains(heading)
            let section = TaskDetailSection(title: heading, text: body,
                                            collapsible: collapsible,
                                            expanded: !collapsible || expandedSections.contains(heading)) { [weak self] expanded in
                if expanded { self?.expandedSections.insert(heading) }
                else { self?.expandedSections.remove(heading) }
            }
            sections.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
        }
        view.layoutSubtreeIfNeeded()
        let maximum = max(0, (detailScroll.documentView?.bounds.height ?? 0) - detailScroll.contentView.bounds.height)
        detailScroll.contentView.scroll(to: NSPoint(x: 0, y: min(offset.y, maximum)))
        detailScroll.reflectScrolledClipView(detailScroll.contentView)
    }
    private func updateActions() {
        for row in actionRows { row.isHidden = row.arrangedSubviews.allSatisfy { $0.isHidden } }
        let primary = [approveButton, restoreButton, runButton, completeButton].first { !$0.isHidden && $0.isEnabled }
        for button in [approveButton, restoreButton, runButton, completeButton] {
            WorkspaceStyle.button(button, primary: button === primary)
        }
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
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { WorkspaceRowView() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row], cell = NSTableCellView()
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.textColor = item.completed || item.deleted ? WorkspaceStyle.muted : .labelColor
        title.maximumNumberOfLines = 2; title.lineBreakMode = .byTruncatingTail
        title.cell?.wraps = true; title.cell?.isScrollable = false
        let subtitle = NSTextField(labelWithString: item.historyStatus.rawValue + " · " + item.historyDay + (item.needsReview ? " · 待确认" : ""))
        subtitle.font = .systemFont(ofSize: 11); subtitle.textColor = WorkspaceStyle.muted
        subtitle.lineBreakMode = .byTruncatingTail
        let symbol = item.deleted ? "trash" : item.completed ? "checkmark.circle.fill" : "circle"
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: item.historyStatus.rawValue) ?? NSImage())
        icon.contentTintColor = item.completed ? .systemGreen : WorkspaceStyle.accent
        for child in [icon, title, subtitle] { cell.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 18),
            icon.topAnchor.constraint(equalTo: cell.topAnchor, constant: 14),
            icon.widthAnchor.constraint(equalToConstant: 17), icon.heightAnchor.constraint(equalToConstant: 17),
            title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -18),
            title.bottomAnchor.constraint(lessThanOrEqualTo: subtitle.topAnchor, constant: -5),
            subtitle.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -12),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: title.trailingAnchor)
        ])
        return cell
    }
    func tableViewSelectionDidChange(_ notification:Notification) {selectedID=items.indices.contains(table.selectedRow) ? items[table.selectedRow].id : nil;updateDetail()}
}

private final class TaskDetailDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class TaskDetailSection: NSStackView {
    private let body: NSTextField
    private let disclosure: NSButton
    private let changed: (Bool) -> Void
    private var expanded: Bool
    init(title: String, text: String, collapsible: Bool, expanded: Bool, changed: @escaping (Bool) -> Void) {
        self.expanded = expanded; self.changed = changed
        body = NSTextField(wrappingLabelWithString: text)
        disclosure = NSButton(title: title, target: nil, action: nil)
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 10
        edgeInsets = NSEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        let rule = WorkspaceSurface(WorkspaceStyle.outline)
        addArrangedSubview(rule)
        rule.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
        if collapsible {
            disclosure.identifier = .init("section-toggle-" + title)
            disclosure.isBordered = false; disclosure.font = .systemFont(ofSize: 12, weight: .semibold)
            disclosure.contentTintColor = WorkspaceStyle.muted
            disclosure.imagePosition = .imageLeading; disclosure.target = self; disclosure.action = #selector(toggle)
            disclosure.setAccessibilityLabel(title)
            addArrangedSubview(disclosure)
        } else {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .semibold); label.textColor = WorkspaceStyle.muted
            addArrangedSubview(label)
        }
        body.identifier = .init("section-body-" + title)
        body.attributedStringValue = WorkspaceStyle.readingText(text, size: 13)
        body.isSelectable = true; body.maximumNumberOfLines = 0
        body.setContentCompressionResistancePriority(.required, for: .vertical)
        addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        applyExpansion()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func toggle() { expanded.toggle(); applyExpansion(); changed(expanded) }
    private func applyExpansion() {
        body.isHidden = !expanded
        disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        disclosure.setAccessibilityValue(expanded ? "已展开" : "已折叠")
    }
}

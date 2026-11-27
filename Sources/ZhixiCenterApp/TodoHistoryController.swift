import AppKit
import TodoCore
import TodoFeature
import TodoUI

final class TodoHistoryController: NSViewController, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private let store: TodoStore
    private let floating: FloatingTodoController
    private var items: [TodoItem] = []
    private var selectedID: String?
    private var search = ""
    var onSearchReset: (() -> Void)?
    private let collection = NSCollectionView()
    private let boardLayout = TaskBoardLayout()
    private let taskViewMode = WorkspaceSegmentedControl(labels: ["卡片", "进度"], showsGlass: false)
    private let dateMode = WorkspacePicker(symbol: "calendar.badge.clock")
    private let week = WorkspaceSegmentedControl(labels: Array(repeating: "", count: 7), showsGlass: false, equallySized: true)
    private var weekDays: [String] = []
    private let weekLabel = NSTextField(labelWithString: "")
    private var weekOffset = 0
    private var selectedScheduleDay: String?
    private let statistics = NSStackView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let status = WorkspaceSegmentedControl(labels: ["全部", "待办", "已完成", "已删除", "执行中", "待处理"])
    private let dates = WorkspacePicker(symbol: "calendar")
    private let count = NSTextField(labelWithString:"")
    private let sections = NSStackView()
    private let readingPage = WorkspaceReadingPage()
    private var detailScroll: NSScrollView { readingPage.scrollView }
    private var expandedSections: [String: Set<String>] = [:]
    private let executionSummary = WorkspaceExecutionSummary()
    private let timeline = WorkspaceTaskTimeline()
    private let fullProgress = WorkspaceTaskProgressPanel()
    private let openProgressButton = WorkspaceButton(title: "查看完整进度", target: nil, action: nil)
    private let progressEntry = NSStackView()
    private var boardViews: [NSView] = []
    private var boardNeedsRefresh = false
    private var storeRefreshScheduled = false
    private let detailTags = WorkspaceTagList()
    private let detailTitle = NSTextField(wrappingLabelWithString: "选择一项待办")
    private let detailStatus = NSTextField(labelWithString: "任务详情")
    private let controls = NSStackView()
    private let moreButton = WorkspaceButton(title: "更多", target: nil, action: nil)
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
        view = WorkspaceSurface(WorkspaceStyle.canvas)
        let header = makeHeader()
        status.selectedSegment = 0; status.target = self; status.action = #selector(filterChanged)
        status.setAccessibilityLabel("任务状态筛选")
        dates.target = self; dates.action = #selector(filterChanged)
        dates.setAccessibilityLabel("任务日期筛选")
        dateMode.addItems(withTitles: ["安排日期", "截止日期", "记录日期"])
        dateMode.target = self; dateMode.action = #selector(dateModeChanged)
        dateMode.setAccessibilityLabel("日期筛选方式")
        count.textColor = WorkspaceStyle.muted; count.font = .systemFont(ofSize: 12)
        taskViewMode.target = self; taskViewMode.action = #selector(taskViewModeChanged)
        taskViewMode.setAccessibilityLabel("任务视图")
        let dateRow = NSStackView(views: [dateMode, dates]); dateRow.spacing = 8
        let displayRow = NSStackView(views: [taskViewMode, NSView(), count]); displayRow.spacing = 8
        displayRow.alignment = .centerY
        let filters = NSStackView(views: [status, dateRow, displayRow])
        displayRow.widthAnchor.constraint(equalTo: filters.widthAnchor).isActive = true
        filters.identifier = .init("task-filters")
        filters.orientation = .vertical; filters.alignment = .leading; filters.spacing = 8
        let list = NSViewController(); list.view = WorkspaceSurface(WorkspaceStyle.canvas)
        let scroll = WorkspaceScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        collection.collectionViewLayout = boardLayout
        collection.backgroundColors = [.clear]; collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.register(TaskCardItem.self, forItemWithIdentifier: .init("task-card"))
        collection.register(WorkspaceTaskProgressItem.self, forItemWithIdentifier: .init("task-progress"))
        collection.dataSource = self; collection.delegate = self
        collection.setAccessibilityLabel("任务卡片看板")
        scroll.documentView = collection
        emptyLabel.font = .systemFont(ofSize: 14); emptyLabel.textColor = WorkspaceStyle.muted
        emptyLabel.alignment = .center
        for child in [filters, scroll, emptyLabel] { list.view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            filters.topAnchor.constraint(equalTo: list.view.topAnchor, constant: 8),
            filters.leadingAnchor.constraint(equalTo: list.view.leadingAnchor, constant: 20),
            filters.trailingAnchor.constraint(equalTo: list.view.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: list.view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -48)
        ])
        let right = NSViewController(); right.view = NSView()
        detailTitle.identifier = .init("todo-detail-title")
        detailTitle.font = .systemFont(ofSize: 24, weight: .semibold)
        detailTitle.isSelectable = true; detailTitle.maximumNumberOfLines = 0
        detailTitle.lineBreakMode = .byWordWrapping
        detailTitle.cell?.wraps = true; detailTitle.cell?.isScrollable = false
        detailTitle.setContentCompressionResistancePriority(.required, for: .vertical)
        detailStatus.font = .systemFont(ofSize: 11, weight: .medium); detailStatus.textColor = WorkspaceStyle.muted
        detailScroll.identifier = .init("todo-detail-scroll")
        sections.orientation = .vertical; sections.alignment = .leading; sections.spacing = 8
        readingPage.wantsLayer = true
        executionSummary.identifier = .init("todo-execution-summary")
        executionSummary.onOpenThread = { [weak self] in self?.openCodexSelected() }
        detailTags.identifier = .init("todo-detail-tags")
        readingPage.add(detailStatus); readingPage.add(detailTitle); readingPage.add(detailTags); readingPage.add(executionSummary)
        controls.orientation = .horizontal; controls.spacing = 8
        moreButton.target = self; moreButton.action = #selector(showMore)
        WorkspaceStyle.button(moreButton, symbol: "ellipsis")
        for button in [editButton, completeButton, sourceButton, approveButton, dismissButton, restoreButton, runButton, pauseButton, codexButton] {
            WorkspaceStyle.button(button); button.target = self
        }
        runButton.action = #selector(runSelected); pauseButton.action = #selector(pauseSelected)
        codexButton.action = #selector(openCodexSelected); restoreButton.action = #selector(restoreSelected)
        approveButton.action = #selector(approveSelected); dismissButton.action = #selector(dismissSelected)
        editButton.action = #selector(editSelected); completeButton.action = #selector(toggleCompleted)
        sourceButton.action = #selector(openSources)
        let actionRow = NSView(); actionRow.addSubview(controls); controls.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: actionRow.leadingAnchor),
            controls.topAnchor.constraint(equalTo: actionRow.topAnchor),
            controls.bottomAnchor.constraint(equalTo: actionRow.bottomAnchor),
            controls.trailingAnchor.constraint(lessThanOrEqualTo: actionRow.trailingAnchor)
        ])
        openProgressButton.target = self; openProgressButton.action = #selector(openFullProgress)
        WorkspaceStyle.button(openProgressButton, symbol: "list.bullet.rectangle")
        progressEntry.orientation = .horizontal
        progressEntry.addArrangedSubview(openProgressButton); progressEntry.addArrangedSubview(NSView())
        readingPage.add(actionRow); readingPage.add(progressEntry); readingPage.add(timeline); readingPage.add(sections)
        right.view.addSubview(readingPage); readingPage.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            readingPage.topAnchor.constraint(equalTo: right.view.topAnchor),
            readingPage.leadingAnchor.constraint(equalTo: right.view.leadingAnchor),
            readingPage.trailingAnchor.constraint(equalTo: right.view.trailingAnchor),
            readingPage.bottomAnchor.constraint(equalTo: right.view.bottomAnchor)
        ])
        let split = NSSplitViewController(); split.splitView.isVertical = true; split.splitView.dividerStyle = .thin
        let leftItem = NSSplitViewItem(viewController: list); leftItem.minimumThickness = 450
        let rightItem = NSSplitViewItem(viewController: right); rightItem.minimumThickness = 370; rightItem.maximumThickness = 460
        split.addSplitViewItem(leftItem); split.addSplitViewItem(rightItem); addChild(split)
        boardViews = [header, split.view]
        fullProgress.isHidden = true
        fullProgress.onBack = { [weak self] in self?.closeFullProgress() }
        for child in boardViews + [fullProgress] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor), header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24), header.heightAnchor.constraint(equalToConstant: 118),
            split.view.topAnchor.constraint(equalTo: header.bottomAnchor), split.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: view.trailingAnchor), split.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fullProgress.topAnchor.constraint(equalTo: view.topAnchor), fullProgress.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fullProgress.trailingAnchor.constraint(equalTo: view.trailingAnchor), fullProgress.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: .todoStoreDidChange, object: nil)
        reload()
    }

    private func makeHeader() -> NSView {
        let root = NSView()
        let schedule = WorkspaceGlassSurface(radius: 26)
        schedule.layer?.cornerRadius = 24
        let label = NSTextField(labelWithString: "跟进日程")
        label.font = .systemFont(ofSize: 12, weight: .medium); label.textColor = WorkspaceStyle.muted
        weekLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); weekLabel.textColor = WorkspaceStyle.muted
        week.allowsEmptySelection = true; week.selectedSegment = -1
        week.target = self; week.action = #selector(selectSchedule(_:))
        week.setAccessibilityLabel("跟进日程筛选")
        week.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let previous = WorkspaceButton(title: "", target: self, action: #selector(previousWeek))
        let next = WorkspaceButton(title: "", target: self, action: #selector(nextWeek))
        for (button, symbol, name) in [(previous, "chevron.left", "上一周"), (next, "chevron.right", "下一周")] {
            WorkspaceStyle.button(button, symbol: symbol); button.quiet = true; button.setAccessibilityLabel(name)
            button.widthAnchor.constraint(equalToConstant: 36).isActive = true
        }
        week.setContentHuggingPriority(.init(1), for: .horizontal)
        let all = WorkspaceButton(title: "全部", target: self, action: #selector(clearSchedule))
        WorkspaceStyle.button(all); all.setAccessibilityLabel("清除日程筛选")
        all.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let row = NSStackView(views: [label, weekLabel, previous, week, next, all]); row.spacing = 8; row.distribution = .fill
        schedule.content.addSubview(row); row.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: "我的任务")
        title.font = .systemFont(ofSize: 26, weight: .bold)
        let create = WorkspaceButton(title: "新建任务", target: self, action: #selector(createTask))
        WorkspaceStyle.button(create, primary: true, symbol: "plus")
        let floatingButton = WorkspaceButton(title: "", target: self, action: #selector(toggleFloating))
        WorkspaceStyle.button(floatingButton, symbol: "rectangle.on.rectangle")
        floatingButton.setAccessibilityLabel("悬浮待办"); floatingButton.toolTip = "显示或隐藏悬浮待办"
        statistics.orientation = .horizontal; statistics.distribution = .fillEqually; statistics.spacing = 12
        let hero = NSStackView(views: [title, NSView(), statistics, floatingButton, create]); hero.spacing = 14
        for child in [schedule, hero] { root.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            hero.topAnchor.constraint(equalTo: root.topAnchor, constant: 12), hero.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            hero.trailingAnchor.constraint(equalTo: root.trailingAnchor), hero.heightAnchor.constraint(equalToConstant: 36),
            statistics.widthAnchor.constraint(equalToConstant: 300),
            schedule.topAnchor.constraint(equalTo: hero.bottomAnchor, constant: 14), schedule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            schedule.trailingAnchor.constraint(equalTo: root.trailingAnchor), schedule.heightAnchor.constraint(equalToConstant: 48),
            row.leadingAnchor.constraint(equalTo: schedule.leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: schedule.trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: schedule.centerYAnchor), week.widthAnchor.constraint(greaterThanOrEqualToConstant: 280)
        ])
        return root
    }

    private func renderHeader() {
        weekDays = []
        var labels: [String] = []
        var todayIndex = -1
        var calendar = Calendar(identifier: .iso8601); calendar.timeZone = .current
        let start = calendar.dateInterval(of: .weekOfYear, for: Date())!.start
        let first = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: start)!
        let last = calendar.date(byAdding: .day, value: 6, to: first)!
        let formatter = DateFormatter(); formatter.dateFormat = "M/d"
        weekLabel.stringValue = formatter.string(from: first) + "–" + formatter.string(from: last)
        for offset in 0..<7 {
            let day = calendar.date(byAdding: .day, value: offset, to: first)!
            let id = Day.string(day)
            let names = ["日", "一", "二", "三", "四", "五", "六"]
            weekDays.append(id)
            labels.append(names[calendar.component(.weekday, from: day)-1] + " " + String(calendar.component(.day, from: day)))
            if id == Day.string() { todayIndex = offset }
        }
        week.setLabels(labels, toolTips: weekDays.map { $0 + " 安排的任务" }); week.markedSegment = todayIndex
        week.selectedSegment = weekDays.firstIndex(of: selectedScheduleDay ?? "") ?? -1
        for child in statistics.arrangedSubviews { statistics.removeArrangedSubview(child); child.removeFromSuperview() }
        let active = store.items.filter { !$0.deleted && !$0.completed }
        let counts = [active.count, active.filter { $0.execution?.status == .running }.count,
                      active.filter { $0.needsReview || $0.execution?.status == .needsAttention }.count,
                      store.items.filter { !$0.deleted && $0.completedAt.map { Day.string($0) == Day.string() } == true }.count]
        for (index, title) in ["待办", "执行中", "待处理", "今日完成"].enumerated() {
            let button = WorkspaceButton(title: "\(counts[index]) " + title, target: self, action: #selector(selectStatistic(_:)))
            button.quiet = true; button.font = .systemFont(ofSize: 11, weight: .medium)
            button.tag = index; button.setAccessibilityLabel(title + " " + String(counts[index]))
            statistics.addArrangedSubview(button)
        }
    }
    @objc private func previousWeek() { weekOffset -= 1; renderHeader() }
    @objc private func nextWeek() { weekOffset += 1; renderHeader() }
    @objc private func clearSchedule() { selectedScheduleDay = nil; selectedRecordDay = nil; dates.selectItem(at: 0); reload() }
    @objc private func selectSchedule(_ sender: WorkspaceSegmentedControl) {
        selectedScheduleDay = weekDays.indices.contains(sender.selectedSegment) ? weekDays[sender.selectedSegment] : nil
        selectedRecordDay = nil; dates.selectItem(at: 0); reload()
    }
    @objc private func selectStatistic(_ sender: NSButton) {
        status.selectedSegment = [1, 4, 5, 2][sender.tag]
        selectedScheduleDay = nil
        dateMode.selectItem(at: sender.tag == 3 ? 2 : 0)
        dates.selectItem(at: 0)
        if sender.tag == 3 { selectedRecordDay = Day.string() }
        else { selectedRecordDay = nil }
        reload()
    }
    private var selectedRecordDay: String?
    @objc private func dateModeChanged() { dates.selectItem(at: 0); selectedRecordDay = nil; selectedScheduleDay = nil; reload() }
    @objc private func createTask() {
        let alert = NSAlert(); alert.messageText = "新建任务"; alert.informativeText = "写下需要完成的事，创建后可编辑日期和执行配置。"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 28))
        input.placeholderString = "任务标题"; input.setAccessibilityLabel("任务标题")
        alert.accessoryView = input; alert.addButton(withTitle: "创建"); alert.addButton(withTitle: "取消")
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { [weak self] result in
            guard result == .alertFirstButtonReturn, let self else { return }
            let title = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            do {
                try self.store.add(title, day: Day.string())
                self.status.selectedSegment = 0; self.search = ""; self.onSearchReset?(); self.dates.selectItem(at: 0)
                self.selectedScheduleDay = nil; self.selectedRecordDay = nil
                self.reload(); if let item = self.store.items.last { self.selectTask(item.id) }
            } catch { let errorAlert = NSAlert(error: error); errorAlert.beginSheetModal(for: window) }
        }
        alert.window.initialFirstResponder = input
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    func setSearch(_ text:String) {guard search != text else { return };search=text;reload()}
    func reload() {
        guard isViewLoaded else {return}
        if !fullProgress.isHidden {
            boardNeedsRefresh = true
            fullProgress.update(tasks: store.history())
            return
        }
        boardNeedsRefresh = false
        let selectedDay = selectedRecordDay ?? (dates.selectedItem?.representedObject as? String)
        dates.removeAllItems(); dates.addItem(withTitle: "所有日期")
        let mode = dateMode.indexOfSelectedItem
        let days = Set(store.items.compactMap { mode == 0 ? $0.scheduledDay : mode == 1 ? $0.deadline : $0.historyDay })
        for day in days.sorted(by: >) { dates.addItem(withTitle: day); dates.lastItem?.representedObject = day }
        if let selectedDay, let item = dates.itemArray.first(where: { $0.representedObject as? String == selectedDay }) { dates.select(item) }
        let filter: TodoHistoryStatus? = (1...3).contains(status.selectedSegment) ? TodoHistoryStatus.allCases[status.selectedSegment-1] : nil
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        items = store.history(status: filter).filter { item in
            if status.selectedSegment == 0 && item.deleted { return false }
            if status.selectedSegment == 4 && (item.deleted || item.completed || item.execution?.status != .running) { return false }
            if status.selectedSegment == 5 && (item.deleted || item.completed || !(item.needsReview || item.execution?.status == .needsAttention)) { return false }
            if let day = selectedScheduleDay, item.scheduledDay != day { return false }
            if let day = selectedDay {
                let actual = mode == 0 ? item.scheduledDay : mode == 1 ? item.deadline : item.historyDay
                if actual != day { return false }
            }
            if query.isEmpty { return true }
            var fields: [String] = [item.title, item.codeName ?? "", item.bundleID ?? "", item.reason ?? "", item.suggestedTitle ?? ""]
            fields.append(item.execution?.lastResult ?? "")
            fields.append(item.execution?.lastError ?? "")
            fields.append(contentsOf: (item.sources ?? []).map { $0.title + " " + $0.body })
            return fields.joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
        count.stringValue = "\(items.count) 项任务"
        emptyLabel.stringValue = store.items.isEmpty ? "还没有任务\n点击「新建任务」，记录需要完成的事。" : "没有符合条件的任务\n试试其他状态、日期或关键词。"
        emptyLabel.isHidden = !items.isEmpty
        let previousID = selectedID
        collection.reloadData()
        if selectedID == nil || !items.contains(where: { $0.id == selectedID }) { selectedID = items.first?.id }
        if let selectedID, let index = items.firstIndex(where: { $0.id == selectedID }) {
            collection.selectionIndexPaths = [IndexPath(item: index, section: 0)]
        } else { collection.selectionIndexPaths = [] }
        renderHeader(); updateDetail()
        if selectedID != previousID { detailScroll.contentView.scroll(to: .zero); detailScroll.reflectScrolledClipView(detailScroll.contentView) }
    }
    func selectTask(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        guard selectedID != id else { return }
        let changed = true
        selectedID = id; collection.selectionIndexPaths = [IndexPath(item: index, section: 0)]
        updateDetail()
        if changed {
            detailScroll.contentView.scroll(to: .zero); detailScroll.reflectScrolledClipView(detailScroll.contentView)

        }
    }
    @objc private func storeChanged(_ note: Notification) {
        guard let changed = note.object as? TodoStore, changed === store else { return }
        if Thread.isMainThread { scheduleStoreRefresh() }
        else { DispatchQueue.main.async { [weak self] in self?.scheduleStoreRefresh() } }
    }

    private func scheduleStoreRefresh() {
        guard !storeRefreshScheduled else { return }
        storeRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.storeRefreshScheduled else { return }
            self.storeRefreshScheduled = false
            self.reload()
        }
    }
    @objc private func filterChanged(_ sender: NSControl) {
        if sender === dates { selectedRecordDay = nil; selectedScheduleDay = nil }
        reload()
    }
    @objc private func taskViewModeChanged() {
        let showsProgress = taskViewMode.selectedSegment == 1
        guard showsProgress != boardLayout.showsProgress else { return }
        boardLayout.showsProgress = showsProgress
        collection.setAccessibilityLabel(showsProgress ? "任务进度列表" : "任务卡片看板")
        reload()
        if !collection.selectionIndexPaths.isEmpty {
            collection.scrollToItems(at: collection.selectionIndexPaths, scrollPosition: .nearestVerticalEdge)
        }
    }
    @objc private func openFullProgress() {
        guard let id = selectedID else { return }
        boardViews.forEach { $0.isHidden = true }
        fullProgress.isHidden = false
        fullProgress.show(taskID: id, tasks: store.history())
        view.window?.makeFirstResponder(fullProgress.backButton)
    }
    private func closeFullProgress() {
        fullProgress.isHidden = true
        boardViews.forEach { $0.isHidden = false }
        if boardNeedsRefresh || storeRefreshScheduled {
            storeRefreshScheduled = false
            reload()
        }
        if !openProgressButton.isHiddenOrHasHiddenAncestor { view.window?.makeFirstResponder(openProgressButton) }
    }
    @objc private func toggleFloating() {floating.toggleFloating()}
    private var selected:TodoItem? {items.first(where:{$0.id==selectedID})}
    private func updateDetail() {
        [runButton,pauseButton,codexButton].forEach{$0.isHidden=true}
        approveButton.isHidden = true;dismissButton.isHidden = true;restoreButton.isHidden = true
        defer { updateActions() }
        progressEntry.isHidden = selected == nil
        guard let item = selected else {
            detailTitle.stringValue = items.isEmpty ? "暂无待办记录" : "选择一项待办"
            detailTitle.toolTip = nil; detailStatus.stringValue = "任务详情"
            detailTags.setTags([], primaryFirst: false)
            executionSummary.update(nil); timeline.update(nil)
            clearSections()
            let hint = NSTextField(wrappingLabelWithString: items.isEmpty ? "试试切换状态、日期，或调整搜索关键词。" : "在左侧选择一项，查看安排、执行进度与消息来源。")
            hint.font = .systemFont(ofSize: 13); hint.textColor = WorkspaceStyle.muted
            sections.addArrangedSubview(hint)
            hint.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
            controls.isHidden = true
            return
        }
        controls.isHidden = false
        let presentation = TaskPresentation(title: item.title, workflow: item.workflow, codeName: item.codeName, sourceRequirements: (item.sources ?? []).sorted { $0.createdAt < $1.createdAt }.map(\.body))
        detailTitle.stringValue = presentation.heading; detailTitle.toolTip = item.title
        detailTags.setTags(presentation.tags, primaryFirst: presentation.kind != nil, fullTexts: presentation.fullTags)
        detailStatus.stringValue = item.historyStatus.rawValue + (item.needsReview ? " · 待确认" : "")
        executionSummary.update(item.execution, sources: item.sources ?? [])
        timeline.update(item)
        restoreButton.isHidden = !item.deleted
        func time(_ date:Date?) -> String {guard let date else{return "未记录（旧数据）"};let f=DateFormatter();f.dateFormat="yyyy-MM-dd HH:mm";return f.string(from:date)}
        var parts = ["任务要求\n" + presentation.requirements.map { "•  " + $0 }.joined(separator: "\n"),
                     "日程安排\n安排日期：" + item.scheduledDay + "\n截止日期：" + (item.deadline ?? "无")]
        if presentation.heading != item.title { parts.append("完整原文\n" + item.title) }
        if let code = item.codeName { parts.append("项目资料\n项目：" + code + (item.bundleID.map { "\nBundle ID：" + $0 } ?? "")) }
        if let suggestion=item.suggestedTitle, item.needsReview {
            parts.append("当前内容：\n" + item.title + "\n\n→ " + (item.pendingProposal.map {"待确认"+$0.reviewTitle+"：\n"} ?? (item.suggestedAction == "cancel" ? "建议取消：\n" : "建议更新：\n")) + suggestion)
        }
        if let previous=item.lastAutoUpdatePreviousTitle {parts.append("最近一次表格自动更新：\n"+previous+"\n→ "+item.title)}
        if item.needsReview && !item.deleted && !item.completed {
            approveButton.isHidden=false; dismissButton.isHidden = false
            dismissButton.title = item.pendingProposal == nil && item.suggestedAction == nil ? "不加入" : "忽略建议"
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
        let priority = ["需要处理：", "等待条件：", "最近执行结果：", "当前内容："]
        let requirements = parts.filter { $0.hasPrefix("任务要求\n") || $0.hasPrefix("日程安排\n") || $0.hasPrefix("项目资料\n") }
        let first = parts.filter { value in priority.contains { value.hasPrefix($0) } }
        let rest = parts.filter { value in !requirements.contains(value) && !first.contains(value) }
        let recordPrefixes = ["完整原文\n", "操作记录：", "判断依据：", "记录信息\n", "完成时间：", "删除时间：", "来源：", "最近一次表格自动更新："]
        let records = rest.filter { value in recordPrefixes.contains { value.hasPrefix($0) } }
        let progress = rest.filter { !records.contains($0) }
        renderSections(requirements + first + progress + records, item: item);editButton.isEnabled = !item.deleted;completeButton.isEnabled = !item.deleted;completeButton.title=item.completed ? "恢复为待办" : "标记完成";sourceButton.isEnabled = !(item.sources ?? []).isEmpty
    }
    private func clearSections() {
        for child in sections.arrangedSubviews { sections.removeArrangedSubview(child); child.removeFromSuperview() }
    }
    private func renderSections(_ values: [String], item: TodoItem) {
        let offset = detailScroll.contentView.bounds.origin
        clearSections()
        let folded: Set<String> = ["执行配置", "操作记录", "记录信息", "来源", "完整原文"]
        var addedProgressHeading = false
        var addedRecordsHeading = false
        for value in values {
            if value.hasPrefix("日程安排\n") {
                let heading = NSTextField(labelWithString: "日程安排")
                heading.font = .systemFont(ofSize: 16, weight: .semibold)
                sections.addArrangedSubview(heading)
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
            let safe = value
            let separator = safe.firstIndex(of: "\n") ?? safe.firstIndex(of: "：")
            let heading = separator.map { String(safe[..<$0]).trimmingCharacters(in: CharacterSet(charactersIn: "：")) } ?? safe
            let body = separator.map { String(safe[safe.index(after: $0)...]) } ?? ""
            // A flat reading surface: only the secondary details need disclosure controls.
            let collapsible = folded.contains(heading) || (heading != "任务要求" && body.count > 2000)
            if heading != "任务要求" && heading != "项目资料" {
                let records = ["完整原文", "操作记录", "判断依据", "记录信息", "完成时间", "删除时间", "来源", "最近一次表格自动更新"].contains(heading)
                if (records && !addedRecordsHeading) || (!records && !addedProgressHeading) {
                    let group = NSTextField(labelWithString: records ? "来源与记录" : "执行进展")
                    group.font = .systemFont(ofSize: 16, weight: .semibold)
                    sections.addArrangedSubview(group)
                    if records { addedRecordsHeading = true } else { addedProgressHeading = true }
                }
            }
            let preview = body.count > 2000 && !folded.contains(heading) ? String(ExecutionPrivacy.redacted(body, sources: item.sources ?? []).prefix(180)) + "…" : nil
            let section = TaskDetailSection(title: heading, text: { ExecutionPrivacy.redacted(body, sources: item.sources ?? []) }, preview: preview,
                                            collapsible: collapsible,
                                            expanded: !collapsible || expandedSections[item.id, default: []].contains(heading)) { [weak self] expanded in
                if expanded { self?.expandedSections[item.id, default: []].insert(heading) }
                else { self?.expandedSections[item.id, default: []].remove(heading) }
            }
            sections.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
        }
        // AppKit lays out the reading column in the next normal layout pass.
        // Avoid forcing layout of the entire collection while selecting a task.
        detailScroll.contentView.scroll(to: offset)

    }
    private func updateActions() {
        let all = [approveButton, dismissButton, restoreButton, runButton, pauseButton, codexButton, editButton, completeButton, sourceButton]
        let primary = [approveButton, restoreButton, pauseButton, runButton, completeButton].first { !$0.isHidden && $0.isEnabled }
        for child in controls.arrangedSubviews { controls.removeArrangedSubview(child); child.removeFromSuperview() }
        if let primary { WorkspaceStyle.button(primary, primary: true); controls.addArrangedSubview(primary) }
        let menu = NSMenu(); menu.autoenablesItems = false
        for button in all where button !== primary && !button.isHidden {
            let item = NSMenuItem(title: button.title, action: #selector(performMore(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = button; item.isEnabled = button.isEnabled
            menu.addItem(item)
        }
        moreButton.menu = menu; controls.addArrangedSubview(moreButton)
    }
    @objc private func showMore() {
        moreButton.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: moreButton.bounds.height + 4), in: moreButton)
    }
    @objc private func performMore(_ sender: NSMenuItem) {
        guard let button = sender.representedObject as? NSButton, button.isEnabled, let action = button.action else { return }
        NSApp.sendAction(action, to: button.target, from: button)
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
        do {
            if approve { try store.approve(item.id) }
            else if item.pendingProposal == nil && item.suggestedAction == nil { try store.remove(item.id) }
            else { try store.dismissSuggestion(item.id) }
            reload()
        }
        catch {let alert=NSAlert();alert.messageText="待办保存失败";alert.informativeText=error.localizedDescription;alert.runModal()}
    }
    @objc private func editSelected() {if let item=selected {floating.edit(item,parent:view.window)}}
    @objc private func toggleCompleted() {
        guard let item=selected else{return}
        do {try store.toggle(item.id);if item.completed {try store.roll(to:Day.string())};reload()} catch {let alert=NSAlert();alert.messageText="待办保存失败";alert.informativeText=error.localizedDescription;alert.runModal()}
    }
    @objc private func openSources() {if let item=selected {floating.showSources(item,parent:view.window)}}
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        if boardLayout.showsProgress {
            let row = collectionView.makeItem(withIdentifier: .init("task-progress"), for: indexPath) as! WorkspaceTaskProgressItem
            row.configure(items[indexPath.item]); return row
        }
        let card = collectionView.makeItem(withIdentifier: .init("task-card"), for: indexPath) as! TaskCardItem
        card.configure(items[indexPath.item]); return card
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let path = indexPaths.first, items.indices.contains(path.item) { selectTask(items[path.item].id) }
    }
}

private final class TaskBoardLayout: NSCollectionViewLayout {
    var showsProgress = false { didSet { invalidateLayout() } }
    private var attributes: [NSCollectionViewLayoutAttributes] = []
    private var size = NSSize.zero
    override func prepare() {
        guard let collectionView else { return }
        let width = max(240, collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width)
        let available = width - 32
        let columns = showsProgress ? 1 : max(1, min(3, Int((available + 14) / 224)))
        let rowHeight: CGFloat = showsProgress ? 84 : 188
        let rowStride: CGFloat = showsProgress ? 92 : 202
        let cardWidth = floor((available - CGFloat(columns - 1) * 14) / CGFloat(columns))
        let count = collectionView.numberOfItems(inSection: 0)
        attributes = (0..<count).map { index in
            let item = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: index, section: 0))
            item.frame = NSRect(x: 20 + CGFloat(index % columns) * (cardWidth + 14), y: 4 + CGFloat(index / columns) * rowStride, width: cardWidth, height: rowHeight)
            return item
        }
        size = NSSize(width: width, height: max(collectionView.enclosingScrollView?.contentView.bounds.height ?? 0, CGFloat((count + columns - 1) / columns) * rowStride + 20))
    }
    override var collectionViewContentSize: NSSize { size }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] { attributes.filter { $0.frame.intersects(rect) } }
    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? { attributes.indices.contains(indexPath.item) ? attributes[indexPath.item] : nil }
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { newBounds.width != size.width }
}

private final class TaskCardItem: NSCollectionViewItem {
    private let tags = WorkspaceTagList(maximumLines: 3)
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    override var isSelected: Bool { didSet { updateColor() } }
    override func loadView() {
        view = TaskCardSurface()
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.maximumNumberOfLines = 1; titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.wraps = true; titleLabel.cell?.isScrollable = false
        date.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.font = .systemFont(ofSize: 11, weight: .medium)
        let arrow = NSImageView(image: NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil) ?? NSImage())
        for child in [tags, titleLabel, date, statusLabel, arrow] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            arrow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14), arrow.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            arrow.widthAnchor.constraint(equalToConstant: 13), arrow.heightAnchor.constraint(equalToConstant: 13),
            tags.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            tags.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            tags.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            titleLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 14), titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: arrow.leadingAnchor, constant: -8),
            tags.bottomAnchor.constraint(lessThanOrEqualTo: date.topAnchor, constant: -10),
            date.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor), date.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            date.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor), statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            statusLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14)
        ])
        updateColor()
    }
    func configure(_ item: TodoItem) {
        _ = view
        let presentation = TaskPresentation(title: item.title, workflow: item.workflow, codeName: item.codeName, sourceRequirements: (item.sources ?? []).sorted { $0.createdAt < $1.createdAt }.map(\.body))
        titleLabel.stringValue = presentation.heading
        tags.identifier = .init("todo-card-tags")
        titleLabel.toolTip = item.title
        tags.setTags(presentation.tags, primaryFirst: presentation.kind != nil, fullTexts: presentation.fullTags)
        date.stringValue = item.deadline.map { "截止  " + $0 } ?? "安排  " + item.scheduledDay
        let execution = item.execution.map { ExecutionPresentation($0, sources: item.sources ?? []) }
        statusLabel.toolTip = item.deleted ? "任务已移至回收站" : item.needsReview ? "有新的建议需要确认" : execution?.detail ?? "等待跟进"
        statusLabel.stringValue = "● " + (item.deleted ? "已删除" : item.completed ? "已完成" : item.needsReview ? "待确认" : execution?.title ?? "待办")
        view.toolTip = item.title; view.setAccessibilityLabel(item.title + "，" + statusLabel.stringValue)
        updateColor()
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        (view as? TaskCardSurface)?.clearHover()
    }
    private func updateColor() {
        guard isViewLoaded else { return }
        (view as? TaskCardSurface)?.selected = isSelected
        titleLabel.textColor = .labelColor
        for label in [date, statusLabel] { label.textColor = WorkspaceStyle.muted }
    }
}

private final class TaskCardSurface: NSView {
    var selected = false { didSet { needsDisplay = true } }
    private var hovering = false
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = 22
        layer?.backgroundColor = (selected ? WorkspaceStyle.selection : WorkspaceStyle.surface).cgColor
        layer?.borderWidth = selected ? 1.5 : hovering ? 1 : 0.5
        layer?.borderColor = (selected || hovering ? WorkspaceStyle.accent.withAlphaComponent(0.6) : WorkspaceStyle.outline.withAlphaComponent(0.5)).cgColor
        layer?.shadowColor = NSColor.black.cgColor; layer?.shadowOpacity = 0.035
        layer?.shadowRadius = 8; layer?.shadowOffset = NSSize(width: 0, height: -3)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        syncHover()
    }
    func clearHover() { hovering = false; needsDisplay = true }
    @objc private func syncHover() {
        guard let window, window.isKeyWindow, window.isVisible, !isHiddenOrHasHiddenAncestor else { clearHover(); return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        hovering = visibleRect.contains(point); needsDisplay = true
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        clearHover()
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(syncHover), name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowResigned), name: NSWindow.didResignKeyNotification, object: window)
            syncHover()
        }
    }
    @objc private func windowResigned() { clearHover() }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

private final class TaskDetailSection: NSStackView {
    private let body: NSTextField
    private let disclosure: NSButton
    private let summary = NSTextField(wrappingLabelWithString: "")
    private let changed: (Bool) -> Void
    private var expanded: Bool
    private var textProvider: (() -> String)?
    init(title: String, text: @escaping () -> String, preview: String? = nil, collapsible: Bool, expanded: Bool, changed: @escaping (Bool) -> Void) {
        self.expanded = expanded; self.changed = changed; self.textProvider = text
        body = NSTextField(wrappingLabelWithString: "")
        disclosure = WorkspaceButton(title: title, target: nil, action: nil)
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 10
        edgeInsets = NSEdgeInsets(top: 14, left: 0, bottom: 14, right: 0)
        let rule = WorkspaceSurface(WorkspaceStyle.outline.withAlphaComponent(0.4))
        addArrangedSubview(rule); rule.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        rule.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        if collapsible {
            (disclosure as? WorkspaceButton)?.quiet = true
            disclosure.alignment = .left
            disclosure.identifier = .init("section-toggle-" + title)
            disclosure.isBordered = false; disclosure.font = .systemFont(ofSize: 12, weight: .semibold)
            disclosure.contentTintColor = WorkspaceStyle.muted
            disclosure.imagePosition = .imageLeading; disclosure.target = self; disclosure.action = #selector(toggle)
            disclosure.setAccessibilityLabel(title)
            addArrangedSubview(disclosure)
        } else {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: title == "任务要求" || title == "项目资料" ? 16 : 13, weight: .semibold); label.textColor = .labelColor
            addArrangedSubview(label)
        }
        if let preview {
            summary.stringValue = preview; summary.font = .systemFont(ofSize: 13)
            summary.textColor = WorkspaceStyle.muted; summary.maximumNumberOfLines = 3
            addArrangedSubview(summary); summary.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        body.identifier = .init("section-body-" + title)
        body.allowsEditingTextAttributes = true
        body.isSelectable = true; body.maximumNumberOfLines = 0
        body.setContentCompressionResistancePriority(.required, for: .vertical)
        addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        applyExpansion()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func toggle() { expanded.toggle(); applyExpansion(); changed(expanded) }
    private func applyExpansion() {
        if expanded, let provider = textProvider {
            body.attributedStringValue = WorkspaceStyle.readingText(provider(), size: 14)
            textProvider = nil
        }
        summary.isHidden = expanded
        body.isHidden = !expanded
        disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        disclosure.setAccessibilityValue(expanded ? "已展开" : "已折叠")
    }
}

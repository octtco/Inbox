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
    var onOpenProgress: ((String) -> Void)?
    private let collection = NSCollectionView()
    private let boardLayout = TaskBoardLayout()
    private let dateMode = WorkspacePicker(symbol: "calendar.badge.clock")
    private let week = WorkspaceSegmentedControl(labels: Array(repeating: "", count: 7), showsGlass: false, equallySized: true)
    private var weekDays: [String] = []
    private let weekLabel = NSTextField(labelWithString: "")
    private var weekOffset = 0
    private var selectedScheduleDay: String?
    private let statistics = NSStackView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let status = WorkspaceSegmentedControl(labels: ["全部", "待办", "已完成", "已删除", "执行中", "待处理"], showsGlass: false)
    private let dates = WorkspacePicker(symbol: "calendar")
    private let count = NSTextField(labelWithString:"")
    private let sections = NSStackView()
    private let readingPage = WorkspaceReadingPage()
    private var detailScroll: NSScrollView { readingPage.scrollView }
    private var expandedSections: [String: Set<String>] = [:]
    private let executionSummary = WorkspaceExecutionSummary()
    private let openProgressButton = WorkspaceButton(title: "查看完整进度", target: nil, action: nil)
    private let progressEntry = NSStackView()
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
        count.textColor = TankobonPalette.inkSoft; count.font = TankobonPalette.serifFont(size: 11.5, bold: false)
        dateMode.isHidden = true; dates.isHidden = true
        let filters = NSStackView(views: [status, NSView(), count])
        filters.identifier = .init("task-filters")
        filters.orientation = .horizontal; filters.alignment = .centerY; filters.spacing = 8
        let list = NSViewController(); list.view = WorkspaceSurface(WorkspaceStyle.canvas)
        let scroll = WorkspaceScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        boardLayout.isWideItem = { [weak self] idx in
            guard let self, self.items.indices.contains(idx) else { return false }
            return self.items[idx].execution?.status == .running
        }
        collection.collectionViewLayout = boardLayout
        collection.backgroundColors = [.clear]; collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.register(TaskCardItem.self, forItemWithIdentifier: .init("task-card"))
        collection.dataSource = self; collection.delegate = self
        collection.setAccessibilityLabel("任务卡片看板")
        scroll.documentView = collection
        emptyLabel.font = .systemFont(ofSize: 14); emptyLabel.textColor = WorkspaceStyle.muted
        emptyLabel.alignment = .center
        for child in [filters, scroll, emptyLabel] { list.view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            filters.topAnchor.constraint(equalTo: list.view.topAnchor, constant: 10),
            filters.leadingAnchor.constraint(equalTo: list.view.leadingAnchor, constant: 18),
            filters.trailingAnchor.constraint(equalTo: list.view.trailingAnchor, constant: -18),
            scroll.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: list.view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: list.view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: list.view.bottomAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -48)
        ])
        let right = NSViewController(); right.view = WorkspaceSurface(TankobonPalette.surface)
        let detailDivider = MangaInkRule()
        let detailHeaderBox = MangaDetailHeaderBox()
        detailTitle.identifier = .init("todo-detail-title")
        detailTitle.font = TankobonPalette.serifFont(size: 20, bold: true)
        detailTitle.textColor = TankobonPalette.ink
        detailTitle.isSelectable = true; detailTitle.maximumNumberOfLines = 0
        detailTitle.lineBreakMode = .byWordWrapping
        detailTitle.cell?.wraps = true; detailTitle.cell?.isScrollable = false
        detailTitle.setContentCompressionResistancePriority(.required, for: .vertical)
        detailTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailStatus.font = TankobonPalette.serifFont(size: 11, bold: true)
        detailStatus.textColor = TankobonPalette.inkSoft
        detailStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailScroll.identifier = .init("todo-detail-scroll")
        sections.orientation = .vertical; sections.alignment = .leading; sections.spacing = 12
        readingPage.wantsLayer = true
        executionSummary.identifier = .init("todo-execution-summary")
        executionSummary.onOpenThread = { [weak self] in self?.openCodexSelected() }
        detailTags.identifier = .init("todo-detail-tags")
        let headerStack = NSStackView(views: [detailStatus, detailTitle, detailTags])
        headerStack.orientation = .vertical; headerStack.alignment = .leading; headerStack.spacing = 8
        detailHeaderBox.addSubview(headerStack); headerStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: detailHeaderBox.topAnchor, constant: 13),
            headerStack.leadingAnchor.constraint(equalTo: detailHeaderBox.leadingAnchor, constant: 18),
            headerStack.trailingAnchor.constraint(equalTo: detailHeaderBox.trailingAnchor, constant: -14),
            headerStack.bottomAnchor.constraint(equalTo: detailHeaderBox.bottomAnchor, constant: -13),
            detailTitle.widthAnchor.constraint(equalTo: headerStack.widthAnchor),
        ])
        readingPage.add(detailHeaderBox)
        executionSummary.isHidden = true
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
        openProgressButton.title = "查看完整进度 ↗"
        WorkspaceStyle.button(openProgressButton)
        progressEntry.isHidden = true
        readingPage.add(actionRow); readingPage.add(sections)
        right.view.addSubview(detailDivider); right.view.addSubview(readingPage)
        detailDivider.translatesAutoresizingMaskIntoConstraints = false
        readingPage.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            detailDivider.topAnchor.constraint(equalTo: right.view.topAnchor),
            detailDivider.leadingAnchor.constraint(equalTo: right.view.leadingAnchor),
            detailDivider.bottomAnchor.constraint(equalTo: right.view.bottomAnchor),
            detailDivider.widthAnchor.constraint(equalToConstant: 2),
            readingPage.topAnchor.constraint(equalTo: right.view.topAnchor),
            readingPage.leadingAnchor.constraint(equalTo: detailDivider.trailingAnchor),
            readingPage.trailingAnchor.constraint(equalTo: right.view.trailingAnchor),
            readingPage.bottomAnchor.constraint(equalTo: right.view.bottomAnchor)
        ])
        let split = NSSplitViewController(); split.splitView.isVertical = true; split.splitView.dividerStyle = .thin
        let leftItem = NSSplitViewItem(viewController: list); leftItem.minimumThickness = 460
        leftItem.holdingPriority = .defaultLow
        let rightItem = NSSplitViewItem(viewController: right); rightItem.minimumThickness = 410; rightItem.maximumThickness = 460
        rightItem.holdingPriority = .defaultHigh
        split.addSplitViewItem(leftItem); split.addSplitViewItem(rightItem); addChild(split)
        for child in [header, split.view] {
            view.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor), header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor), header.heightAnchor.constraint(equalToConstant: 96),
            split.view.topAnchor.constraint(equalTo: header.bottomAnchor), split.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: view.trailingAnchor), split.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: .todoStoreDidChange, object: nil)
        reload()
    }

    private func makeHeader() -> NSView {
        let root = WorkspaceSurface(TankobonPalette.paper)
        let masthead = WorkspaceSurface(TankobonPalette.surface)
        let mastheadRule = MangaInkRule()
        let schedule = WorkspaceSurface(TankobonPalette.paper)
        let scheduleRule = MangaInkRule()

        let label = NSTextField(labelWithString: "跟进日程")
        label.font = TankobonPalette.serifFont(size: 11.5, bold: true); label.textColor = TankobonPalette.inkSoft
        weekLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); weekLabel.textColor = TankobonPalette.inkSoft
        week.allowsEmptySelection = true; week.selectedSegment = -1
        week.target = self; week.action = #selector(selectSchedule(_:))
        week.setAccessibilityLabel("跟进日程筛选")
        week.heightAnchor.constraint(equalToConstant: 26).isActive = true
        let previous = WorkspaceButton(title: "", target: self, action: #selector(previousWeek))
        let next = WorkspaceButton(title: "", target: self, action: #selector(nextWeek))
        for (button, symbol, name) in [(previous, "chevron.left", "上一周"), (next, "chevron.right", "下一周")] {
            WorkspaceStyle.button(button, symbol: symbol); button.quiet = true; button.setAccessibilityLabel(name)
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        }
        week.setContentHuggingPriority(.init(1), for: .horizontal)
        let all = WorkspaceButton(title: "全部", target: self, action: #selector(clearSchedule(_:)))
        WorkspaceStyle.button(all); all.setAccessibilityLabel("清除日程筛选")
        all.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let row = NSStackView(views: [label, weekLabel, previous, week, next, all]); row.spacing = 6; row.distribution = .fill
        schedule.addSubview(row); row.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "我的任务")
        title.font = TankobonPalette.serifFont(size: 24, bold: true)
        title.textColor = TankobonPalette.ink
        let create = WorkspaceButton(title: "新建任务", target: self, action: #selector(createTask(_:)))
        WorkspaceStyle.button(create, primary: true, symbol: "plus")
        let floatingButton = WorkspaceButton(title: "", target: self, action: #selector(toggleFloating))
        WorkspaceStyle.button(floatingButton, symbol: "rectangle.on.rectangle")
        floatingButton.setAccessibilityLabel("悬浮待办"); floatingButton.toolTip = "显示或隐藏悬浮待办"
        statistics.orientation = .horizontal; statistics.distribution = .fillEqually; statistics.spacing = 6
        let hero = NSStackView(views: [title, NSView(), statistics, floatingButton, create]); hero.spacing = 10
        for child in [masthead, mastheadRule, schedule, scheduleRule] { root.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        masthead.addSubview(hero); hero.translatesAutoresizingMaskIntoConstraints = false
        hero.alignment = .centerY
        NSLayoutConstraint.activate([
            masthead.topAnchor.constraint(equalTo: root.topAnchor),
            masthead.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            masthead.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            masthead.heightAnchor.constraint(equalToConstant: 54),
            hero.centerYAnchor.constraint(equalTo: masthead.centerYAnchor),
            hero.leadingAnchor.constraint(equalTo: masthead.leadingAnchor, constant: 18),
            hero.trailingAnchor.constraint(equalTo: masthead.trailingAnchor, constant: -18),
            hero.heightAnchor.constraint(equalToConstant: 32),
            statistics.widthAnchor.constraint(equalToConstant: 360),
            mastheadRule.topAnchor.constraint(equalTo: masthead.bottomAnchor),
            mastheadRule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            mastheadRule.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            mastheadRule.heightAnchor.constraint(equalToConstant: 1.5),
            schedule.topAnchor.constraint(equalTo: mastheadRule.bottomAnchor),
            schedule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            schedule.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            schedule.heightAnchor.constraint(equalToConstant: 39),
            row.leadingAnchor.constraint(equalTo: schedule.leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: schedule.trailingAnchor, constant: -18),
            row.centerYAnchor.constraint(equalTo: schedule.centerYAnchor),
            week.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            scheduleRule.topAnchor.constraint(equalTo: schedule.bottomAnchor),
            scheduleRule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scheduleRule.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scheduleRule.heightAnchor.constraint(equalToConstant: 1.5),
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
            button.quiet = false; button.font = .systemFont(ofSize: 11, weight: .semibold)
            button.tag = index; button.setAccessibilityLabel(title + " " + String(counts[index]))
            statistics.addArrangedSubview(button)
        }
    }
    @objc private func previousWeek() { weekOffset -= 1; renderHeader() }
    @objc private func nextWeek() { weekOffset += 1; renderHeader() }
    @objc private func clearSchedule(_ sender: NSButton) {
        SakugaFX.shared.buttonSecondary(on: sender)
        selectedScheduleDay = nil; selectedRecordDay = nil; dates.selectItem(at: 0); reload()
    }
    @objc private func selectSchedule(_ sender: WorkspaceSegmentedControl) {
        SakugaFX.shared.stamp(on: sender)
        selectedScheduleDay = weekDays.indices.contains(sender.selectedSegment) ? weekDays[sender.selectedSegment] : nil
        selectedRecordDay = nil; dates.selectItem(at: 0); reload()
    }
    @objc private func selectStatistic(_ sender: NSButton) {
        SakugaFX.shared.tabLand(on: sender, direction: 1)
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
    @objc private func createTask(_ sender: NSButton) {
        SakugaFX.shared.buttonImpact(on: sender)
        guard let window = view.window else { return }
        presentCreateTask(in: window) { [weak self] id in
            guard let self else { return }
            self.status.selectedSegment = 0
            self.search = ""
            self.onSearchReset?()
            self.dates.selectItem(at: 0)
            self.selectedScheduleDay = nil
            self.selectedRecordDay = nil
            self.reload()
            self.selectTask(id)
        }
    }

    func presentCreateTask(in window: NSWindow, onCreated: @escaping (String) -> Void) {
        MangaModal.present(in: window, title: "新建任务", message: "写下需要完成的事，创建后可编辑日期和执行配置。",
                           placeholder: "任务标题",
                           makeButton: { title, primary in
                               let b = WorkspaceButton(title: title, target: nil, action: nil)
                               WorkspaceStyle.button(b, primary: primary)
                               return b
                           }) { [weak self] title in
            guard let self else { return }
            do {
                try self.store.add(title, day: Day.string())
                if let task = self.store.items.first(where: { $0.title == title }) ?? self.store.items.last { onCreated(task.id) }
            } catch { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    func setSearch(_ text:String) {guard search != text else { return };search=text;reload()}
    func reload() {
        guard isViewLoaded else {return}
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
            return TaskPresentation.matches(item, query: query)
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
        if sender === status { SakugaFX.shared.tabLand(on: sender, direction: 1) }
        if sender === dates { selectedRecordDay = nil; selectedScheduleDay = nil }
        reload()
    }
    @objc private func openFullProgress() {
        SakugaFX.shared.forward(on: openProgressButton)
        if let selectedID { onOpenProgress?(selectedID) }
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
            executionSummary.update(nil)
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
        let requirements = parts.filter { $0.hasPrefix("日程安排\n") } + parts.filter { $0.hasPrefix("任务要求\n") || $0.hasPrefix("项目资料\n") }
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
                let properties = NSStackView()
                properties.orientation = .horizontal; properties.distribution = .fillEqually
                properties.alignment = .top; properties.spacing = 10
                for (name, value) in [("安排日期", item.scheduledDay), ("截止日期", item.deadline ?? "未设置")] {
                    let cell = MangaMetaCellBox()
                    let nameLabel = NSTextField(labelWithString: name)
                    nameLabel.font = .systemFont(ofSize: 10.5, weight: .medium); nameLabel.textColor = TankobonPalette.inkSoft
                    let valueLabel = NSTextField(labelWithString: value)
                    valueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .bold)
                    valueLabel.textColor = TankobonPalette.ink
                    valueLabel.isSelectable = true
                    let column = NSStackView(views: [nameLabel, valueLabel])
                    column.orientation = .vertical; column.alignment = .leading; column.spacing = 4
                    cell.addSubview(column); column.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        column.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
                        column.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 11),
                        column.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -11),
                        column.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -8),
                    ])
                    properties.addArrangedSubview(cell)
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
                if records { addedRecordsHeading = true } else { addedProgressHeading = true }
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
        var desired: [NSView] = []
        if let primary { WorkspaceStyle.button(primary, primary: true); desired.append(primary) }
        if !progressEntry.isHidden || selected != nil { desired.append(openProgressButton) }
        desired.append(moreButton)
        // Only rebuild when the set of buttons actually changes, so a button that was just clicked keeps bouncing.
        if controls.arrangedSubviews.map(ObjectIdentifier.init) != desired.map(ObjectIdentifier.init) {
            for child in controls.arrangedSubviews { controls.removeArrangedSubview(child); child.removeFromSuperview() }
            for view in desired { controls.addArrangedSubview(view) }
        }
        let menu = NSMenu(); menu.autoenablesItems = false
        for button in all where button !== primary && !button.isHidden {
            let item = NSMenuItem(title: button.title, action: #selector(performMore(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = button; item.isEnabled = button.isEnabled
            menu.addItem(item)
        }
        moreButton.menu = menu
    }
    @objc private func showMore() {
        guard let menu = moreButton.menu, !menu.items.isEmpty else { return }
        SakugaFX.shared.menuPop(on: moreButton)
        let list = NSStackView()
        list.orientation = .vertical; list.spacing = 0; list.alignment = .leading
        for (i, item) in menu.items.enumerated() {
            let row = MangaMenuButton(title: item.title, target: self, action: #selector(performMoreRow(_:)))
            row.tag = i
            row.isEnabled = item.isEnabled
            row.showsDivider = i < menu.items.count - 1
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        list.widthAnchor.constraint(greaterThanOrEqualToConstant: 172).isActive = true
        MangaFloatingPanel.show(list, anchoredTo: moreButton, edge: .below)
    }
    @objc private func performMoreRow(_ sender: NSButton) {
        MangaFloatingPanel.closeCurrent()
        guard let item = moreButton.menu?.items[safe: sender.tag] else { return }
        performMore(item)
    }
    @objc private func performMore(_ sender: NSMenuItem) {
        guard let button = sender.representedObject as? NSButton, button.isEnabled, let action = button.action else { return }
        NSApp.sendAction(action, to: button.target, from: button)
    }
    @objc private func runSelected() {
        SakugaFX.shared.launch(on: runButton)
        if let item=selected {floating.runExecution(item)}
    }
    @objc private func pauseSelected() {
        SakugaFX.shared.halt(on: pauseButton)
        if let item=selected {floating.pauseExecution(item)}
    }
    @objc private func openCodexSelected() {if let item=selected {floating.openCodex(item)}}
    @objc private func restoreSelected() {
        guard let item=selected, item.deleted else{return}
        SakugaFX.shared.rewind(on: restoreButton)
        do {try store.restore(item.id);reload()}
        catch {let alert=NSAlert();alert.messageText="还原失败";alert.informativeText=error.localizedDescription;alert.runModal()}
    }
    @objc private func approveSelected() {
        SakugaFX.shared.approve(on: approveButton)
        reviewSelected(approve:true)
    }
    @objc private func dismissSelected() {
        SakugaFX.shared.dismiss(on: dismissButton)
        reviewSelected(approve:false)
    }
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
        SakugaFX.shared.checkBurst(on: completeButton, checked: !item.completed)
        do {try store.toggle(item.id);if item.completed {try store.roll(to:Day.string())};reload()} catch {let alert=NSAlert();alert.messageText="待办保存失败";alert.informativeText=error.localizedDescription;alert.runModal()}
    }
    @objc private func openSources() {if let item=selected {floating.showSources(item,parent:view.window)}}
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let card = collectionView.makeItem(withIdentifier: .init("task-card"), for: indexPath) as! TaskCardItem
        let item = items[indexPath.item]
        card.configure(item, index: indexPath.item) { [weak self] button in
            guard let self else { return }
            SakugaFX.shared.checkBurst(on: button, checked: !item.completed)
            // Let the checkbox finish its spring before the board reloads and replaces the card.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                guard let self else { return }
                do {
                    try self.store.toggle(item.id)
                    if item.completed { try self.store.roll(to: Day.string()) }
                    self.reload()
                } catch {}
            }
        }
        return card
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let path = indexPaths.first, items.indices.contains(path.item) {
            if let card = collectionView.item(at: path) {
                SakugaFX.shared.panelFocus(on: card.view)
            }
            selectTask(items[path.item].id)
        }
    }
}

private final class TaskBoardLayout: NSCollectionViewLayout {
    private var attributes: [NSCollectionViewLayoutAttributes] = []
    private var kinds: [MangaKomaKind] = []
    private var size = NSSize.zero

    var isWideItem: ((Int) -> Bool)?

    override func prepare() {
        guard let collectionView else { return }
        let width = max(240, collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width)
        let count = collectionView.numberOfItems(inSection: 0)
        let columns = Self.columns(for: width)
        let available = width - 36
        let slant = MangaKomaRenderer.horizontalSlant
        var y: CGFloat = 6
        attributes = []
        kinds = Array(repeating: .rect, count: count)

        var idx = 0
        var pairRow = 0
        while idx < count {
            let forceWide = columns == 1 || (isWideItem?(idx) ?? false) || idx == count - 1
            if forceWide {
                let h: CGFloat = 130
                let attr = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: idx, section: 0))
                attr.frame = NSRect(x: 18, y: y, width: available, height: h)
                attributes.append(attr)
                kinds[idx] = columns == 2 ? .wide : .rect
                y += h + 10
                idx += 1
            } else {
                let flip = !pairRow.isMultiple(of: 2)
                let h: CGFloat = flip ? 120 : 126
                let ratio: CGFloat = flip ? 0.42 : 0.59
                let leftW = floor(available * ratio)
                let rightW = available - leftW

                let left = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: idx, section: 0))
                left.frame = NSRect(x: 18, y: y, width: leftW, height: h)
                attributes.append(left)
                kinds[idx] = flip ? .leftFlip : .left

                // Shift right panel left by `slant` (18pt) and widen by `slant` so both diagonal edges
                // are mathematically parallel with an exact 11pt white manga gutter.
                let right = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: idx + 1, section: 0))
                right.frame = NSRect(x: left.frame.maxX - slant, y: y, width: rightW + slant, height: h)
                attributes.append(right)
                kinds[idx + 1] = flip ? .rightFlip : .right

                y += h + 10
                pairRow += 1
                idx += 2
            }
        }
        size = NSSize(width: width, height: max(collectionView.enclosingScrollView?.contentView.bounds.height ?? 0, y + 12))
    }

    func komaKind(at index: Int) -> MangaKomaKind {
        kinds.indices.contains(index) ? kinds[index] : .rect
    }

    private static func columns(for width: CGFloat) -> Int { width >= 540 ? 2 : 1 }
    override var collectionViewContentSize: NSSize { size }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] { attributes.filter { $0.frame.intersects(rect) } }
    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? { attributes.indices.contains(indexPath.item) ? attributes[indexPath.item] : nil }
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { newBounds.width != size.width }
}

private final class TaskCardItem: NSCollectionViewItem {
    private let indexLabel = NSTextField(labelWithString: "")
    private let tags = WorkspaceTagList(maximumLines: 1)
    private let checkButton = MangaCheckboxButton()
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let progressBar = MangaMiniProgressBar()
    private let footDivider = MangaInkRule(TankobonPalette.rowDivider)
    private let date = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private var onToggleComplete: ((NSButton) -> Void)?
    private var leadingInset: NSLayoutConstraint?
    private var trailingInset: NSLayoutConstraint?
    private var bottomInset: NSLayoutConstraint?
    private var progressHeight: NSLayoutConstraint?
    override var isSelected: Bool { didSet { updateColor() } }
    override func loadView() {
        view = TaskCardSurface()
        indexLabel.font = TankobonPalette.serifFont(size: 10, bold: true)
        indexLabel.textColor = TankobonPalette.inkSoft
        indexLabel.setContentHuggingPriority(.required, for: .horizontal)
        indexLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        checkButton.target = self; checkButton.action = #selector(toggleDoneClicked(_:))

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .bold)
        titleLabel.textColor = TankobonPalette.ink
        titleLabel.maximumNumberOfLines = 2; titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.wraps = true; titleLabel.cell?.isScrollable = false

        date.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        date.textColor = TankobonPalette.inkSoft
        statusLabel.font = .systemFont(ofSize: 11, weight: .bold)
        statusLabel.alignment = .right
        statusLabel.wantsLayer = true

        for child in [indexLabel, tags, checkButton, titleLabel, progressBar, footDivider, date, statusLabel] {
            view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false
        }
        let lead = indexLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18)
        let trail = checkButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18)
        let bot = date.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14)
        let pHeight = progressBar.heightAnchor.constraint(equalToConstant: 0)
        leadingInset = lead; trailingInset = trail; bottomInset = bot; progressHeight = pHeight

        NSLayoutConstraint.activate([
            lead, indexLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            tags.leadingAnchor.constraint(equalTo: indexLabel.trailingAnchor, constant: 6),
            tags.centerYAnchor.constraint(equalTo: indexLabel.centerYAnchor),
            tags.trailingAnchor.constraint(lessThanOrEqualTo: checkButton.leadingAnchor, constant: -8),
            trail, checkButton.centerYAnchor.constraint(equalTo: indexLabel.centerYAnchor),
            checkButton.widthAnchor.constraint(equalToConstant: 20), checkButton.heightAnchor.constraint(equalToConstant: 20),

            titleLabel.topAnchor.constraint(equalTo: indexLabel.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: indexLabel.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: checkButton.trailingAnchor),

            progressBar.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            progressBar.leadingAnchor.constraint(equalTo: indexLabel.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: checkButton.trailingAnchor),
            pHeight,

            footDivider.leadingAnchor.constraint(equalTo: indexLabel.leadingAnchor),
            footDivider.trailingAnchor.constraint(equalTo: checkButton.trailingAnchor),
            footDivider.bottomAnchor.constraint(equalTo: date.topAnchor, constant: -7),
            footDivider.heightAnchor.constraint(equalToConstant: 1),

            date.leadingAnchor.constraint(equalTo: indexLabel.leadingAnchor),
            bot,
            statusLabel.trailingAnchor.constraint(equalTo: checkButton.trailingAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: date.centerYAnchor),
            date.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -8),
        ])
        updateColor()
    }
    @objc private func toggleDoneClicked(_ sender: NSButton) {
        onToggleComplete?(sender)
    }
    func configure(_ item: TodoItem, index: Int, onToggleComplete: @escaping (NSButton) -> Void) {
        _ = view
        self.onToggleComplete = onToggleComplete
        indexLabel.stringValue = String(format: "コマ %02d", index + 1)
        checkButton.isChecked = item.completed
        let presentation = TaskPresentation(title: item.title, workflow: item.workflow, codeName: item.codeName, sourceRequirements: (item.sources ?? []).sorted { $0.createdAt < $1.createdAt }.map(\.body))
        titleLabel.stringValue = presentation.heading
        tags.identifier = .init("todo-card-tags")
        titleLabel.toolTip = item.title
        tags.setTags(Array(presentation.tags.prefix(2)), primaryFirst: false, fullTexts: presentation.fullTags)
        date.stringValue = item.deadline.map { "截止 " + $0 } ?? "安排 " + item.scheduledDay
        let progress = TaskProgressPresentation(item, includeEvents: false)
        statusLabel.toolTip = progress.note
        let isAlert = item.needsReview
        statusLabel.stringValue = isAlert ? " \(progress.status) " : progress.status
        statusLabel.layer?.backgroundColor = isAlert ? TankobonPalette.ink.cgColor : NSColor.clear.cgColor
        statusLabel.textColor = isAlert ? .white : TankobonPalette.ink

        let isRunning = progress.tone == .active
        progressBar.isHidden = !isRunning
        progressHeight?.constant = isRunning ? 10 : 0
        progressBar.progress = isRunning ? 0.68 : 0

        if let surface = view as? TaskCardSurface {
            surface.tone = isRunning ? .speedlines : (item.needsReview ? .dots : .plain)
            surface.featured = isRunning
            surface.alphaValue = item.completed ? 0.55 : 1.0
        }
        view.toolTip = item.title; view.setAccessibilityLabel(item.title + "，" + statusLabel.stringValue)
        updateColor()
    }
    override func apply(_ layoutAttributes: NSCollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        guard let collectionView, let indexPath = layoutAttributes.indexPath,
              let layout = collectionView.collectionViewLayout as? TaskBoardLayout else { return }
        let kind = layout.komaKind(at: indexPath.item)
        guard (view as? TaskCardSurface)?.komaKind != kind else { return }
        (view as? TaskCardSurface)?.komaKind = kind
        let (lead, trail, bot): (CGFloat, CGFloat, CGFloat) = {
            switch kind {
            case .left, .leftFlip: return (18, -34, -16)
            case .right, .rightFlip: return (34, -20, -16)
            case .wide: return (20, -22, -22)
            default: return (18, -20, -16)
            }
        }()
        DispatchQueue.main.async { [weak self] in
            self?.leadingInset?.constant = lead
            self?.trailingInset?.constant = trail
            self?.bottomInset?.constant = bot
        }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        (view as? TaskCardSurface)?.clearHover()
    }
    private func updateColor() {
        guard isViewLoaded else { return }
        (view as? TaskCardSurface)?.selected = isSelected
    }
}

private final class TaskCardSurface: NSView {
    var selected = false { didSet { needsDisplay = true } }
    var komaKind: MangaKomaKind = .rect { didSet { needsDisplay = true } }
    var tone: MangaKomaTone = .plain { didSet { needsDisplay = true } }
    var featured = false { didSet { needsDisplay = true } }
    private var hovering = false

    override func draw(_ dirtyRect: NSRect) {
        MangaKomaRenderer.draw(
            in: self,
            bounds: bounds,
            kind: komaKind,
            tone: tone,
            selected: selected,
            hovering: hovering,
            featured: featured
        )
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
        wantsLayer = true
        orientation = .vertical; alignment = .leading; spacing = 10
        edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        if collapsible {
            (disclosure as? WorkspaceButton)?.quiet = true
            disclosure.alignment = .left
            disclosure.identifier = .init("section-toggle-" + title)
            disclosure.isBordered = false; disclosure.font = TankobonPalette.serifFont(size: 12, bold: true)
            disclosure.contentTintColor = TankobonPalette.inkSoft
            disclosure.imagePosition = .imageLeading; disclosure.target = self; disclosure.action = #selector(toggle)
            disclosure.setAccessibilityLabel(title)
            addArrangedSubview(disclosure)
        } else {
            let label = NSTextField(labelWithString: title)
            label.font = TankobonPalette.serifFont(size: 12.5, bold: true); label.textColor = TankobonPalette.ink
            addArrangedSubview(label)
        }
        if let preview {
            summary.stringValue = preview; summary.font = .systemFont(ofSize: 13)
            summary.textColor = TankobonPalette.inkSoft; summary.maximumNumberOfLines = 3
            summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addArrangedSubview(summary); summary.widthAnchor.constraint(equalTo: widthAnchor, constant: -32).isActive = true
        }
        body.identifier = .init("section-body-" + title)
        body.allowsEditingTextAttributes = true
        body.isSelectable = true; body.maximumNumberOfLines = 0
        body.setContentCompressionResistancePriority(.required, for: .vertical)
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: widthAnchor, constant: -32).isActive = true
        applyExpansion()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func draw(_ dirtyRect: NSRect) {
        let outer = bounds.insetBy(dx: 1, dy: 1)
        TankobonPalette.surface.setFill()
        NSBezierPath(rect: outer).fill()
        TankobonPalette.ink.setStroke()
        let border = NSBezierPath(rect: outer)
        border.lineWidth = 1.6
        border.stroke()
        let inner = outer.insetBy(dx: 3.5, dy: 3.5)
        if inner.width > 8 && inner.height > 8 {
            let innerPath = NSBezierPath(rect: inner)
            innerPath.lineWidth = 0.8
            TankobonPalette.ink.withAlphaComponent(0.45).setStroke()
            innerPath.stroke()
        }
    }
    @objc private func toggle() {
        SakugaFX.shared.buttonSecondary(on: disclosure)
        expanded.toggle(); applyExpansion(); changed(expanded)
    }
    private func applyExpansion() {
        if expanded, let provider = textProvider {
            body.attributedStringValue = WorkspaceStyle.readingText(provider(), size: 13)
            textProvider = nil
        }
        summary.isHidden = expanded
        body.isHidden = !expanded
        disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        disclosure.setAccessibilityValue(expanded ? "已展开" : "已折叠")
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

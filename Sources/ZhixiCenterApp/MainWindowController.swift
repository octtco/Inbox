import AppKit
import TodoCore
import TodoFeature
import TodoUI

final class MainWindowController: NSWindowController {
    var onRefresh: (() -> Void)?
    var onToggleMergeB: (() -> Void)?
    private let mergeBButton = WorkspaceButton(title: "自动合 B：已开启", target: nil, action: nil)
    private let automationButton = WorkspaceButton(title: "", target: nil, action: nil)
    private let automationPopover = NSPopover()
    private let sourcePicker = WorkspacePicker(symbol: "line.3.horizontal.decrease")
    private let sourceTabs = WorkspaceSegmentedControl(labels: ["全部消息", "未读", "飞书", "A 面变化", "Codex"], showsGlass: false)
    private var suppressAutoRead = false
    private let readButton = WorkspaceButton(title: "全部已读", target: nil, action: nil)
    private var sourceUnreadCounts: [EventSource: Int] = [:]
    var onReadStateChanged: (() -> Void)?

    private enum WorkspaceScope: Equatable {
        case all
        case unread
        case todoHistory
        case taskProgress
        case source(EventSource)

        var isTaskWorkspace: Bool { self == .todoHistory || self == .taskProgress }
    }

    private struct SidebarItem {
        let scope: WorkspaceScope
        let title: String
        let symbol: String
    }

    private let todoStore: TodoStore
    private let historyController: TodoHistoryController
    private let progressView = WorkspaceProgressView()
    private var contentSplit: NSSplitViewController!
    private var messageListItem: NSSplitViewItem!
    private var messageDetailItem: NSSplitViewItem!
    private var historyItem: NSSplitViewItem!
    private var progressItem: NSSplitViewItem!
    private var activeTaskItem: NSSplitViewItem?
    private var todoRefreshScheduled = false
    private let store: EventStore
    private let pageSize = 100
    private var loadedLimit = 100
    private var selectedScope: WorkspaceScope = .todoHistory
    private var events: [AppEvent] = []
    private var totalCount = 0
    private var allCount = 0
    private var unreadCount = 0
    private var sourceCounts: [EventSource: Int] = [:]
    private var statuses: [EventSource: String] = [
        .feishu: "等待同步",
        .gotYourFiles: "等待连接",
        .codex: "等待启动",
    ]

    private let sidebarTable = NSTableView()
    private let messageTable = NSTableView()
    private let listTitleLabel = NSTextField(labelWithString: "全部消息")
    private let listCountLabel = NSTextField(labelWithString: "")
    private let loadMoreButton = NSButton(title: "加载更早消息", target: nil, action: nil)
    private let emptyListLabel = NSTextField(labelWithString: "暂无消息")
    private let detailPlaceholder = NSTextField(labelWithString: "选择一条消息查看详情")
    private let detailContent = NSView()
    private let detailSourceLabel = NSTextField(labelWithString: "")
    private let detailTitleLabel = NSTextField(wrappingLabelWithString: "")
    private let detailMetaLabel = NSTextField(labelWithString: "")
    private let detailBodyTextView = NSTextField(wrappingLabelWithString: "")
    private let detailOpenButton = WorkspaceButton(title: "打开原页面", target: nil, action: nil)
    private let searchField = NSTextField()
    private let chapterTitleLabel = NSTextField(labelWithString: "第01話 · 任务看板")
    private var selectedEventID: String?

    private let sidebarItems: [SidebarItem] = [
        SidebarItem(scope: .todoHistory, title: "任务", symbol: "square.grid.2x2"),
        SidebarItem(scope: .taskProgress, title: "进度", symbol: "point.topleft.down.to.point.bottomright.curvepath"),
        SidebarItem(scope: .all, title: "消息", symbol: "tray.full"),

    ]

    private let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    private let fullDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }()

    init(store: EventStore, todoStore: TodoStore, floating: FloatingTodoController) {
        self.store = store; self.todoStore = todoStore
        self.historyController = TodoHistoryController(store:todoStore,floating:floating)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        configureWindow()
        configureContent()
        configureToolbar()
        historyController.onSearchReset = { [weak self] in self?.searchField.stringValue = "" }
        historyController.onOpenProgress = { [weak self] id in
            self?.selectWorkspace(.taskProgress)
            self?.progressView.showTask(id)
        }
        progressView.onCreateTask = { [weak self] in
            guard let self, let window = self.window else { return }
            self.historyController.presentCreateTask(in: window) { [weak self] id in
                self?.refreshProgress()
                self?.progressView.showTask(id)
            }
        }
        NotificationCenter.default.addObserver(self,selector:#selector(todoChanged),name:.todoStoreDidChange,object:nil)
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func setStatus(_ status: String, for source: EventSource) {
        statuses[source] = status
        updateSourceHints()
        refreshSidebar()
    }

    func setMergeBEnabled(_ enabled: Bool) {
        mergeBButton.title = enabled ? "自动合 B：已开启" : "自动合 B：已关闭"
        mergeBButton.state = enabled ? .on : .off
        automationButton.state = enabled ? .on : .off
        automationButton.setAccessibilityValue(enabled ? "自动合 B 已开启" : "自动合 B 已关闭")
        mergeBButton.toolTip = enabled
            ? "点击关闭自动合B；已开始的预检继续完成"
            : "点击开启自动合B；关闭期间的消息不会补跑"
        mergeBButton.setAccessibilityValue(enabled ? "已开启" : "已关闭")
    }

    @objc private func toggleMergeB() {
        onToggleMergeB?()
        SakugaFX.shared.toggleSplash(on: mergeBButton, isOn: mergeBButton.state == .on)
    }

    func reload() {
        refreshCounts()
        reloadMessages(preserving: selectedEventID)
    }

    deinit {NotificationCenter.default.removeObserver(self)}
    @objc private func todoChanged(_ note: Notification) {
        guard let changed = note.object as? TodoStore, changed === todoStore else { return }
        if Thread.isMainThread { scheduleTodoRefresh() }
        else { DispatchQueue.main.async { [weak self] in self?.scheduleTodoRefresh() } }
    }

    private func scheduleTodoRefresh() {
        guard !todoRefreshScheduled else { return }
        todoRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.todoRefreshScheduled = false
            self.refreshSidebar()
            if self.selectedScope == .taskProgress { self.refreshProgress() }
        }
    }

    func showTodoHistory() {
        show()
        selectWorkspace(.todoHistory)
    }

    private func refreshSidebar() {
        sidebarTable.reloadData(forRowIndexes: IndexSet(integersIn: sidebarItems.indices),
                                columnIndexes: IndexSet(integer: 0))
    }

    private func selectWorkspace(_ scope: WorkspaceScope) {
        guard let index = sidebarItems.firstIndex(where: { $0.scope == scope }) else { return }
        sidebarTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    }

    private func refreshProgress() {
        progressView.update(tasks: todoStore.history(), search: searchField.stringValue)
    }

    private func updateWorkspaceVisibility() {
        searchField.placeholderString = selectedScope.isTaskWorkspace ? "搜索任务、项目或执行结果…" : "搜索原始消息…"
        switch selectedScope {
        case .todoHistory: chapterTitleLabel.stringValue = "第01話 · 任务看板"
        case .taskProgress: chapterTitleLabel.stringValue = "第02話 · 任务进度"
        default: chapterTitleLabel.stringValue = "第03話 · 全部消息"
        }
        let next: NSSplitViewItem?
        switch selectedScope {
        case .todoHistory: next = historyItem
        case .taskProgress: next = progressItem
        default: next = nil
        }
        guard next !== activeTaskItem else { return }
        if let activeTaskItem {
            contentSplit.removeSplitViewItem(activeTaskItem)
        } else {
            contentSplit.removeSplitViewItem(messageDetailItem)
            contentSplit.removeSplitViewItem(messageListItem)
        }

        if let next {
            contentSplit.addSplitViewItem(next)
        } else {
            contentSplit.addSplitViewItem(messageListItem)
            contentSplit.addSplitViewItem(messageDetailItem)
        }
        activeTaskItem = next
    }
    private func configureWindow() {
        guard let window else { return }
        window.title = "知悉中心"
        window.minSize = NSSize(width: 960, height: 600)
        window.center()
        window.setFrameAutosaveName("ZhixiCenterMainWindow")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovable = true
        for type: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(type)?.isHidden = true
        }
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = WorkspaceStyle.surface
        window.isReleasedWhenClosed = false
        SakugaFX.shared.install()
    }

    private func configureContent() {
        let splitController = NSSplitViewController(); contentSplit=splitController
        splitController.splitView.isVertical = true
        splitController.splitView.dividerStyle = .thin
        splitController.splitView.autosaveName = "ZhixiCenterMainSplitView"

        let sidebarVC = makeSidebarController()

        let listItem = NSSplitViewItem(contentListWithViewController: makeMessageListController())
        listItem.minimumThickness = 320
        listItem.maximumThickness = 380

        let detailItem = NSSplitViewItem(viewController: makeDetailController())
        detailItem.minimumThickness = 420

        messageListItem=listItem;messageDetailItem=detailItem
        historyItem=NSSplitViewItem(viewController:historyController);historyItem.minimumThickness=540
        let progressController = NSViewController()
        progressController.view = progressView
        progressItem = NSSplitViewItem(viewController: progressController)
        progressItem.minimumThickness = 540
        splitController.addSplitViewItem(listItem)
        splitController.addSplitViewItem(detailItem)

        let root = NSViewController()
        let manuscript = MangaManuscriptSheetView()
        root.view = manuscript
        root.addChild(sidebarVC)
        root.addChild(splitController)

        let spineRule = MangaInkRule()
        let header = makeWorkspaceHeader()
        let headerRule = MangaInkRule()

        for v in [sidebarVC.view, spineRule, header, headerRule, splitController.view] {
            manuscript.pageContainer.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            sidebarVC.view.topAnchor.constraint(equalTo: manuscript.pageContainer.topAnchor),
            sidebarVC.view.leadingAnchor.constraint(equalTo: manuscript.pageContainer.leadingAnchor),
            sidebarVC.view.bottomAnchor.constraint(equalTo: manuscript.pageContainer.bottomAnchor),
            sidebarVC.view.widthAnchor.constraint(equalToConstant: 70),

            spineRule.topAnchor.constraint(equalTo: manuscript.pageContainer.topAnchor),
            spineRule.leadingAnchor.constraint(equalTo: sidebarVC.view.trailingAnchor),
            spineRule.bottomAnchor.constraint(equalTo: manuscript.pageContainer.bottomAnchor),
            spineRule.widthAnchor.constraint(equalToConstant: 2),

            header.topAnchor.constraint(equalTo: manuscript.pageContainer.topAnchor),
            header.leadingAnchor.constraint(equalTo: spineRule.trailingAnchor),
            header.trailingAnchor.constraint(equalTo: manuscript.pageContainer.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 52),

            headerRule.topAnchor.constraint(equalTo: header.bottomAnchor),
            headerRule.leadingAnchor.constraint(equalTo: spineRule.trailingAnchor),
            headerRule.trailingAnchor.constraint(equalTo: manuscript.pageContainer.trailingAnchor),
            headerRule.heightAnchor.constraint(equalToConstant: 2),

            splitController.view.topAnchor.constraint(equalTo: headerRule.bottomAnchor),
            splitController.view.leadingAnchor.constraint(equalTo: spineRule.trailingAnchor),
            splitController.view.trailingAnchor.constraint(equalTo: manuscript.pageContainer.trailingAnchor),
            splitController.view.bottomAnchor.constraint(equalTo: manuscript.pageContainer.bottomAnchor),
        ])
        window?.contentViewController = root
        sidebarTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    }

    private func makeSidebarController() -> NSViewController {
        let controller = NSViewController()
        let background = WorkspaceSurface(TankobonPalette.surface)

        // Solid-black 42x42 square manga seal "知"
        let seal = NSView()
        seal.wantsLayer = true
        seal.layer?.backgroundColor = TankobonPalette.ink.cgColor
        let brand = NSTextField(labelWithString: "知")
        brand.font = TankobonPalette.serifFont(size: 22, bold: true)
        brand.textColor = .white
        brand.alignment = .center
        seal.addSubview(brand)
        brand.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(seal)
        seal.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            seal.topAnchor.constraint(equalTo: background.topAnchor, constant: 12),
            seal.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            seal.widthAnchor.constraint(equalToConstant: 42),
            seal.heightAnchor.constraint(equalToConstant: 42),
            brand.centerXAnchor.constraint(equalTo: seal.centerXAnchor),
            brand.centerYAnchor.constraint(equalTo: seal.centerYAnchor, constant: -1),
        ])

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarColumn"))
        column.width = 58; column.minWidth = 58; column.maxWidth = 58
        sidebarTable.addTableColumn(column)
        sidebarTable.headerView = nil
        sidebarTable.backgroundColor = .clear
        sidebarTable.style = .plain
        sidebarTable.intercellSpacing = NSSize(width: 0, height: 6)
        sidebarTable.focusRingType = .none
        sidebarTable.dataSource = self
        sidebarTable.delegate = self

        let scrollView = makeScrollView(for: sidebarTable)
        background.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: seal.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -68),
        ])

        automationButton.title = "自动 B"
        automationButton.font = .systemFont(ofSize: 10.5, weight: .bold)
        WorkspaceStyle.button(automationButton)
        automationButton.retainsSelection = true
        automationButton.setAccessibilityLabel("自动化设置")
        automationButton.toolTip = "自动化设置 · 自动合 B"
        automationButton.target = self; automationButton.action = #selector(showAutomation)
        background.addSubview(automationButton)
        automationButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            automationButton.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            automationButton.widthAnchor.constraint(equalToConstant: 54),
            automationButton.heightAnchor.constraint(equalToConstant: 30),
            automationButton.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -14),
        ])
        controller.view = background
        return controller
    }

    private func makeMessageListController() -> NSViewController {
        let controller = NSViewController()
        let container = WorkspaceSurface(TankobonPalette.paper)

        let headBand = WorkspaceSurface(TankobonPalette.surface)
        let headRule = MangaInkRule()
        let rightRule = MangaInkRule()

        listTitleLabel.font = TankobonPalette.serifFont(size: 14, bold: true)
        listCountLabel.font = TankobonPalette.serifFont(size: 11.5, bold: false)
        listCountLabel.textColor = TankobonPalette.inkSoft

        sourcePicker.addItems(withTitles: ["全部消息", "未读消息", "飞书", "A 面变化", "Codex"])
        sourcePicker.target = self; sourcePicker.action = #selector(sourceChanged)
        sourcePicker.setAccessibilityLabel("消息来源筛选")
        sourceTabs.target = self; sourceTabs.action = #selector(sourceTabChanged(_:))
        sourceTabs.setAccessibilityLabel("消息来源筛选")
        readButton.title = "✓ 全部已读"
        WorkspaceStyle.button(readButton)
        readButton.target = self; readButton.action = #selector(markAllRead)
        let filterRow = NSStackView(views: [listCountLabel, NSView(), readButton]); filterRow.spacing = 8; filterRow.alignment = .centerY
        let headerText = NSStackView(views: [sourceTabs, filterRow])
        headerText.orientation = .vertical
        headerText.alignment = .leading
        headerText.spacing = 8
        headBand.addSubview(headerText); headerText.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MessageColumn"))
        messageTable.addTableColumn(column)
        messageTable.headerView = nil
        messageTable.rowHeight = 112
        messageTable.backgroundColor = .clear
        messageTable.focusRingType = .none
        messageTable.intercellSpacing = .zero
        messageTable.selectionHighlightStyle = .regular
        messageTable.dataSource = self
        messageTable.delegate = self
        messageTable.target = self
        messageTable.doubleAction = #selector(openSelectedEvent(_:))

        let scrollView = makeScrollView(for: messageTable)
        emptyListLabel.font = TankobonPalette.serifFont(size: 14, bold: false)
        emptyListLabel.textColor = TankobonPalette.inkSoft
        emptyListLabel.alignment = .center

        loadMoreButton.bezelStyle = .inline
        loadMoreButton.target = self
        loadMoreButton.action = #selector(loadMore)

        [headBand, headRule, rightRule, scrollView, emptyListLabel, loadMoreButton].forEach {
            container.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            headBand.topAnchor.constraint(equalTo: container.topAnchor),
            headBand.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headBand.trailingAnchor.constraint(equalTo: rightRule.leadingAnchor),
            headerText.topAnchor.constraint(equalTo: headBand.topAnchor, constant: 12),
            headerText.leadingAnchor.constraint(equalTo: headBand.leadingAnchor, constant: 14),
            headerText.trailingAnchor.constraint(equalTo: headBand.trailingAnchor, constant: -14),
            headerText.bottomAnchor.constraint(equalTo: headBand.bottomAnchor, constant: -10),
            filterRow.widthAnchor.constraint(equalTo: headerText.widthAnchor),

            headRule.topAnchor.constraint(equalTo: headBand.bottomAnchor),
            headRule.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headRule.trailingAnchor.constraint(equalTo: rightRule.leadingAnchor),
            headRule.heightAnchor.constraint(equalToConstant: 1.5),

            rightRule.topAnchor.constraint(equalTo: container.topAnchor),
            rightRule.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            rightRule.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            rightRule.widthAnchor.constraint(equalToConstant: 2),

            scrollView.topAnchor.constraint(equalTo: headRule.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: rightRule.leadingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: loadMoreButton.topAnchor, constant: -4),
            emptyListLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyListLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            loadMoreButton.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            loadMoreButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            loadMoreButton.heightAnchor.constraint(equalToConstant: 24),
        ])
        controller.view = container
        return controller
    }

    private func makeDetailController() -> NSViewController {
        let controller = NSViewController()
        let container = WorkspaceSurface(TankobonPalette.surface)

        detailPlaceholder.font = TankobonPalette.serifFont(size: 14, bold: false)
        detailPlaceholder.textColor = TankobonPalette.inkSoft

        let headerBox = MangaDetailHeaderBox()
        detailSourceLabel.font = TankobonPalette.serifFont(size: 11, bold: true)
        detailSourceLabel.textColor = TankobonPalette.inkSoft
        detailTitleLabel.font = TankobonPalette.serifFont(size: 20, bold: true)
        detailTitleLabel.textColor = TankobonPalette.ink
        detailTitleLabel.maximumNumberOfLines = 0
        detailTitleLabel.cell?.wraps = true; detailTitleLabel.cell?.isScrollable = false
        detailTitleLabel.isSelectable = true
        detailTitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        detailTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailMetaLabel.font = .systemFont(ofSize: 11); detailMetaLabel.textColor = TankobonPalette.inkSoft

        let headStack = NSStackView(views: [detailSourceLabel, detailTitleLabel, detailMetaLabel])
        headStack.orientation = .vertical; headStack.alignment = .leading; headStack.spacing = 6
        headerBox.addSubview(headStack); headStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            headStack.topAnchor.constraint(equalTo: headerBox.topAnchor, constant: 14),
            headStack.leadingAnchor.constraint(equalTo: headerBox.leadingAnchor, constant: 18),
            headStack.trailingAnchor.constraint(equalTo: headerBox.trailingAnchor, constant: -16),
            headStack.bottomAnchor.constraint(equalTo: headerBox.bottomAnchor, constant: -14),
            detailTitleLabel.widthAnchor.constraint(equalTo: headStack.widthAnchor),
        ])

        WorkspaceStyle.button(detailOpenButton, primary: true, symbol: "arrow.up.right")
        detailOpenButton.target = self; detailOpenButton.action = #selector(openSelectedEvent(_:))
        let actionBar = NSStackView(views: [detailOpenButton, NSView()])
        actionBar.orientation = .horizontal

        let bodyBox = MangaCaptionBoxView()
        detailBodyTextView.isEditable = false; detailBodyTextView.isSelectable = true
        detailBodyTextView.allowsEditingTextAttributes = true
        detailBodyTextView.setContentCompressionResistancePriority(.required, for: .vertical)
        detailBodyTextView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bodyBox.addSubview(detailBodyTextView); detailBodyTextView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            detailBodyTextView.topAnchor.constraint(equalTo: bodyBox.topAnchor, constant: 16),
            detailBodyTextView.leadingAnchor.constraint(equalTo: bodyBox.leadingAnchor, constant: 18),
            detailBodyTextView.trailingAnchor.constraint(equalTo: bodyBox.trailingAnchor, constant: -18),
            detailBodyTextView.bottomAnchor.constraint(equalTo: bodyBox.bottomAnchor, constant: -16),
        ])

        let page = WorkspaceReadingPage()
        for child in [headerBox, actionBar, bodyBox] { page.add(child) }
        detailContent.addSubview(page); page.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: detailContent.topAnchor),
            page.leadingAnchor.constraint(equalTo: detailContent.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: detailContent.trailingAnchor),
            page.bottomAnchor.constraint(equalTo: detailContent.bottomAnchor)
        ])

        [detailPlaceholder, detailContent].forEach {
            container.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            detailPlaceholder.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            detailPlaceholder.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            detailContent.topAnchor.constraint(equalTo: container.topAnchor),
            detailContent.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            detailContent.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            detailContent.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        detailContent.isHidden = true
        controller.view = container
        return controller
    }

    private func configureToolbar() {
        window?.toolbar = nil
        searchField.placeholderString = selectedScope.isTaskWorkspace ? "搜索任务、项目或执行结果" : "搜索原始消息"
        searchField.delegate = self
        searchField.isBordered = false; searchField.drawsBackground = false
        searchField.focusRingType = .none; searchField.font = .systemFont(ofSize: 13)
        searchField.setAccessibilityLabel("搜索任务或消息")
    }

    private func makeWorkspaceHeader() -> NSView {
        let header = WorkspaceWindowHeader()
        header.identifier = .init("workspace-header")
        let windowControls = NSStackView()
        windowControls.spacing = 7
        let actions: [(String, Selector, String)] = [
            ("xmark", #selector(NSWindow.performClose(_:)), "关闭窗口"),
            ("minus", #selector(NSWindow.performMiniaturize(_:)), "最小化窗口"),
            ("arrow.up.left.and.arrow.down.right", #selector(NSWindow.performZoom(_:)), "缩放窗口")
        ]
        for (symbol, action, label) in actions {
            let button = WorkspaceWindowButton(symbol: symbol)
            button.target = window; button.action = action
            button.toolTip = label
            button.setAccessibilityLabel(label)
            windowControls.addArrangedSubview(button)
            button.widthAnchor.constraint(equalToConstant: 12).isActive = true
            button.heightAnchor.constraint(equalToConstant: 12).isActive = true
        }
        let bar = MangaInkRule()
        chapterTitleLabel.font = TankobonPalette.serifFont(size: 14, bold: true)
        chapterTitleLabel.textColor = TankobonPalette.ink

        let shell = NSView()
        shell.wantsLayer = true
        shell.layer?.backgroundColor = TankobonPalette.paper.cgColor
        shell.layer?.borderColor = TankobonPalette.ink.cgColor
        shell.layer?.borderWidth = 1.5
        shell.identifier = .init("workspace-search")
        let icon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        icon.contentTintColor = TankobonPalette.inkSoft
        shell.addSubview(icon); shell.addSubview(searchField)

        let refresh = WorkspaceButton(title: "刷新", target: self, action: #selector(refreshNow(_:)))
        refresh.setButtonType(.momentaryPushIn)
        WorkspaceStyle.button(refresh, symbol: "arrow.clockwise")
        refresh.setAccessibilityLabel("立即刷新"); refresh.toolTip = "立即刷新一次消息与任务"

        for view in [windowControls, bar, chapterTitleLabel, shell, refresh] { header.addSubview(view) }
        for view in [windowControls, bar, chapterTitleLabel, shell, icon, searchField, refresh] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            windowControls.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            windowControls.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            bar.leadingAnchor.constraint(equalTo: windowControls.trailingAnchor, constant: 16),
            bar.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 4),
            bar.heightAnchor.constraint(equalToConstant: 16),
            chapterTitleLabel.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 10),
            chapterTitleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            shell.leadingAnchor.constraint(greaterThanOrEqualTo: chapterTitleLabel.trailingAnchor, constant: 20),
            shell.trailingAnchor.constraint(equalTo: refresh.leadingAnchor, constant: -10),
            shell.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            shell.widthAnchor.constraint(equalToConstant: 270), shell.heightAnchor.constraint(equalToConstant: 30),
            refresh.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -18),
            refresh.centerYAnchor.constraint(equalTo: header.centerYAnchor), refresh.heightAnchor.constraint(equalToConstant: 30),
            icon.leadingAnchor.constraint(equalTo: shell.leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: shell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 13), icon.heightAnchor.constraint(equalToConstant: 13),
            searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: shell.trailingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: shell.centerYAnchor)
        ])
        return header
    }

    private func makeScrollView(for tableView: NSTableView) -> NSScrollView {
        let scrollView = WorkspaceScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.documentView = tableView
        return scrollView
    }

    private func refreshCounts() {
        do {
            allCount = try store.eventCount()
            unreadCount = try store.eventCount(unreadOnly: true)
            sourceCounts = try Dictionary(uniqueKeysWithValues: EventSource.allCases.map {
                ($0, try store.eventCount(source: $0))
            })
            sourceUnreadCounts = try Dictionary(uniqueKeysWithValues: EventSource.allCases.map { ($0, try store.eventCount(source: $0, unreadOnly: true)) })
            refreshSidebar()
        } catch {}
    }

    private func reloadMessages(preserving eventID: String? = nil) {
        guard contentSplit != nil else{return}
        updateWorkspaceVisibility()
        if selectedScope == .todoHistory { historyController.setSearch(searchField.stringValue); return }
        if selectedScope == .taskProgress { refreshProgress(); return }
        let source: EventSource?
        let unreadOnly: Bool
        switch selectedScope {
        case .todoHistory, .taskProgress: return
        case .all:
            source = nil
            unreadOnly = false
        case .unread:
            source = nil
            unreadOnly = true
        case let .source(selectedSource):
            source = selectedSource
            unreadOnly = false
        }

        do {
            let searchText = searchField.stringValue
            events = try store.fetchEvents(
                source: source,
                unreadOnly: unreadOnly,
                searchText: searchText,
                limit: loadedLimit
            )
            totalCount = try store.eventCount(
                source: source,
                unreadOnly: unreadOnly,
                searchText: searchText
            )
        } catch {
            events = []
            totalCount = 0
        }

        switch selectedScope {
        case .all: sourcePicker.selectItem(at: 0)
        case .unread: sourcePicker.selectItem(at: 1)
        case .source(.feishu): sourcePicker.selectItem(at: 2)
        case .source(.gotYourFiles): sourcePicker.selectItem(at: 3)
        case .source(.codex): sourcePicker.selectItem(at: 4)
        case .todoHistory, .taskProgress: break
        }
        if sourceTabs.selectedSegment != sourcePicker.indexOfSelectedItem { sourceTabs.selectedSegment = sourcePicker.indexOfSelectedItem }
        updateSourceHints()
        let scopedUnread: Int
        if case let .source(source) = selectedScope { scopedUnread = sourceUnreadCounts[source] ?? 0; readButton.toolTip = "将" + sourceTitle(source) + "的全部消息标为已读" }
        else { scopedUnread = unreadCount; readButton.toolTip = "将所有来源的消息标为已读" }
        readButton.isEnabled = scopedUnread > 0
        readButton.setAccessibilityLabel(readButton.toolTip!)
        listTitleLabel.stringValue = scopeTitle(selectedScope)
        listCountLabel.stringValue = "\(totalCount) 条消息 · \(scopedUnread) 条未读"
        emptyListLabel.stringValue = searchField.stringValue.isEmpty ? "暂无消息" : "没有匹配的消息"
        emptyListLabel.isHidden = !events.isEmpty
        loadMoreButton.isHidden = events.count >= totalCount
        messageTable.reloadData()

        if let eventID, let row = events.firstIndex(where: { $0.id == eventID }) {
            messageTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            messageTable.scrollRowToVisible(row)
        } else if !events.isEmpty {
            // Like a manga page, never leave the reading panel blank: open the newest message without marking it read.
            suppressAutoRead = true
            messageTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            suppressAutoRead = false
        } else {
            selectedEventID = nil
            messageTable.deselectAll(nil)
            showDetail(nil)
        }
    }

    private func showDetail(_ event: AppEvent?) {
        guard let event else {
            detailContent.isHidden = true
            detailPlaceholder.isHidden = false
            return
        }
        detailPlaceholder.isHidden = true
        detailContent.isHidden = false
        detailSourceLabel.stringValue = "\(sourceTitle(event.source)) · \(event.category)"
        detailTitleLabel.stringValue = event.title
        detailMetaLabel.stringValue = fullDateFormatter.string(from: event.createdAt)
        detailBodyTextView.attributedStringValue = WorkspaceStyle.readingText(event.body)
        detailOpenButton.isHidden = !EventOpener.canOpen(event)
        detailOpenButton.title = event.source == .codex && event.url == nil ? "打开 Codex" : "打开原页面"
    }

    private func count(for scope: WorkspaceScope) -> Int {
        switch scope {
        case .todoHistory, .taskProgress: return todoStore.items.filter { !$0.deleted && !$0.completed }.count
        case .all: return allCount
        case .unread: return unreadCount
        case let .source(source): return sourceCounts[source] ?? 0
        }
    }

    private func scopeTitle(_ scope: WorkspaceScope) -> String {
        switch scope {
        case .todoHistory: return "任务看板"
        case .taskProgress: return "任务进度"
        case .all: return "全部消息"
        case .unread: return "未读消息"
        case let .source(source): return sourceTitle(source)
        }
    }

    private func sourceTitle(_ source: EventSource) -> String {
        switch source {
        case .feishu: return "飞书"
        case .gotYourFiles: return "A 面变化"
        case .codex: return "Codex"
        }
    }

    private func sourceSymbol(_ source: EventSource) -> String {
        switch source {
        case .feishu: return "message"
        case .gotYourFiles: return "folder.badge.gearshape"
        case .codex: return "terminal"
        }
    }

    @objc private func loadMore() {
        loadedLimit += pageSize
        reloadMessages(preserving: selectedEventID)
    }

    private func updateSourceHints() {
        guard sourcePicker.itemArray.count == 5 else { return }
        for (index, source) in [(2, EventSource.feishu), (3, .gotYourFiles), (4, .codex)] {
            sourcePicker.itemArray[index].toolTip = sourceTitle(source) + " · " + (statuses[source] ?? "")
        }
        sourcePicker.toolTip = sourcePicker.selectedItem?.toolTip
    }

    private func updateMessageReadSummary() {
        let unread: Int
        if case let .source(source) = selectedScope { unread = sourceUnreadCounts[source] ?? 0 }
        else { unread = unreadCount }
        listCountLabel.stringValue = "\(totalCount) 条消息 · \(unread) 条未读"
        readButton.isEnabled = unread > 0
    }

    @objc private func sourceTabChanged(_ sender: WorkspaceSegmentedControl) {
        SakugaFX.shared.tabLand(on: sender, direction: 1)
        sourcePicker.selectItem(at: max(0, sender.selectedSegment))
        sourceChanged()
    }

    @objc private func sourceChanged() {
        switch sourcePicker.indexOfSelectedItem {
        case 1: selectedScope = .unread
        case 2: selectedScope = .source(.feishu)
        case 3: selectedScope = .source(.gotYourFiles)
        case 4: selectedScope = .source(.codex)
        default: selectedScope = .all
        }
        loadedLimit = pageSize; selectedEventID = nil
        reloadMessages()
    }

    @objc private func showAutomation() {
        let heading = NSTextField(labelWithString: "自动化")
        heading.font = TankobonPalette.serifFont(size: 16, bold: true)
        let rule = MangaInkRule()
        let hint = NSTextField(wrappingLabelWithString: "控制后续合 B 任务的自动预检。关闭后，已开始的预检仍会继续。")
        hint.font = .systemFont(ofSize: 12); hint.textColor = TankobonPalette.inkSoft
        WorkspaceStyle.button(mergeBButton, symbol: "bolt.horizontal.circle")
        mergeBButton.retainsSelection = true
        mergeBButton.target = self; mergeBButton.action = #selector(toggleMergeB)
        let stack = NSStackView(views: [heading, rule, hint, mergeBButton])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        let panel = NSView()
        panel.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18), stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -18),
            rule.widthAnchor.constraint(equalTo: stack.widthAnchor), rule.heightAnchor.constraint(equalToConstant: 2),
            hint.widthAnchor.constraint(equalTo: stack.widthAnchor),
            panel.widthAnchor.constraint(equalToConstant: 280)
        ])
        SakugaFX.shared.popoverPop(on: automationButton)
        MangaFloatingPanel.show(panel, anchoredTo: automationButton, edge: .right)
    }

    @objc private func refreshNow(_ sender: NSButton) {
        sender.state = .off
        SakugaFX.shared.spin(on: sender)
        onRefresh?()
        reload()
    }

    @objc private func markAllRead() {
        guard !selectedScope.isTaskWorkspace else { return }
        do {
            if case let .source(source) = selectedScope { try store.markAllRead(source: source) }
            else { try store.markAllRead() }
            SakugaFX.shared.sparkleSweep(on: readButton)
            reload()
            onReadStateChanged?()
        } catch { NSAlert(error: error).beginSheetModal(for: window!) }
    }

    @objc private func openSelectedEvent(_ sender: Any?) {
        guard let event = events.first(where: { $0.id == selectedEventID }) else { return }
        if let button = sender as? NSButton { SakugaFX.shared.forward(on: button) }
        EventOpener.open(event)
    }
}

extension MainWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === sidebarTable ? sidebarItems.count : events.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard tableView === sidebarTable else { return 112 }
        return 50
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        tableView === sidebarTable ? sidebarCell(row: row) : messageCell(event: events[row])
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tableView = notification.object as? NSTableView else { return }
        if tableView === sidebarTable {
            guard sidebarItems.indices.contains(tableView.selectedRow) else { return }
            let next = sidebarItems[tableView.selectedRow].scope
            let changed = next != selectedScope
            selectedScope = next
            loadedLimit = pageSize
            selectedEventID = nil
            reloadMessages()
            if changed && selectedScope == .taskProgress { progressView.showOverview(restoreFocus: false) }
            if changed, let row = sidebarTable.rowView(atRow: sidebarTable.selectedRow, makeIfNecessary: false) {
                SakugaFX.shared.navSmear(on: row)
            }
            return
        }

        guard events.indices.contains(tableView.selectedRow) else {
            selectedEventID = nil
            showDetail(nil)
            return
        }
        if let rowView = messageTable.rowView(atRow: tableView.selectedRow, makeIfNecessary: false) {
            SakugaFX.shared.panelFocus(on: rowView)
        }
        let event = events[tableView.selectedRow]
        selectedEventID = event.id
        showDetail(event)
        guard event.readAt == nil, !suppressAutoRead else { return }
        let readAt = Date()
        do {
            try store.markRead(id: event.id, at: readAt)
            events = EventListUpdater.markRead(id: event.id, at: readAt, in: events)
            refreshCounts()
            updateMessageReadSummary()
            messageTable.reloadData(
                forRowIndexes: IndexSet(integer: tableView.selectedRow),
                columnIndexes: IndexSet(integer: 0)
            )
            showDetail(events[tableView.selectedRow])
            onReadStateChanged?()
        } catch {}
    }

    private func sidebarCell(row: Int) -> NSView {
        let item = sidebarItems[row]
        let cell = NSTableCellView()
        cell.toolTip = item.title
        if case let .source(source) = item.scope { cell.toolTip = item.title + " · " + (statuses[source] ?? "") }
        let selected = sidebarTable.selectedRow == row
        let num = NSTextField(labelWithString: String(format: "%02d", row + 1))
        num.font = TankobonPalette.serifFont(size: 9.5, bold: false)
        num.textColor = selected ? NSColor(calibratedWhite: 0.8, alpha: 1) : TankobonPalette.inkSoft
        num.alignment = .center

        let label = NSTextField(labelWithString: item.title)
        label.font = .systemFont(ofSize: 11.5, weight: .bold)
        label.textColor = selected ? .white : TankobonPalette.ink
        label.alignment = .center

        let badge = NSTextField(labelWithString: unreadCount > 0 ? " \(unreadCount) " : "")
        badge.font = .systemFont(ofSize: 9, weight: .bold)
        badge.wantsLayer = true
        badge.layer?.backgroundColor = (selected ? NSColor.white : TankobonPalette.ink).cgColor
        badge.textColor = selected ? TankobonPalette.ink : .white
        badge.isHidden = item.scope.isTaskWorkspace || unreadCount == 0

        let amount = count(for: item.scope)
        cell.setAccessibilityLabel(item.title + "，" + String(amount))
        cell.textField = label
        for child in [num, label, badge] { cell.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            num.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            num.topAnchor.constraint(equalTo: cell.topAnchor, constant: 9),
            label.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            label.topAnchor.constraint(equalTo: num.bottomAnchor, constant: 3),
            badge.topAnchor.constraint(equalTo: cell.topAnchor, constant: 3),
            badge.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3),
        ])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if tableView === sidebarTable { return WorkspaceNavigationRow() }
        return WorkspaceMessagePanel(row: row, count: events.count, unread: events[row].readAt == nil)
    }

    private func messageCell(event: AppEvent) -> NSView {
        let cell = NSTableCellView()
        let srcPrefix = event.readAt == nil ? "● " : ""
        let source = NSTextField(labelWithString: "\(srcPrefix)\(sourceTitle(event.source)) · \(event.category)")
        let time = NSTextField(labelWithString: relativeDateFormatter.localizedString(for: event.createdAt, relativeTo: Date()))
        let title = NSTextField(labelWithString: event.title)
        let preview = NSTextField(wrappingLabelWithString: WorkspaceStyle.previewText(event.body))
        source.font = .systemFont(ofSize: 10.5, weight: .semibold)
        source.textColor = TankobonPalette.inkSoft
        time.font = .systemFont(ofSize: 10.5)
        time.textColor = TankobonPalette.inkSoft
        time.alignment = .right
        title.font = .systemFont(ofSize: 13.5, weight: event.readAt == nil ? .bold : .semibold)
        title.textColor = TankobonPalette.ink
        title.lineBreakMode = .byTruncatingTail
        preview.font = .systemFont(ofSize: 11.5)
        preview.textColor = TankobonPalette.inkSoft
        preview.maximumNumberOfLines = 2
        preview.cell?.truncatesLastVisibleLine = true
        preview.lineBreakMode = .byTruncatingTail
        for view in [source, time, title, preview] {
            cell.addSubview(view); view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            source.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 18),
            source.topAnchor.constraint(equalTo: cell.topAnchor, constant: 16),
            time.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -18),
            time.centerYAnchor.constraint(equalTo: source.centerYAnchor),
            source.trailingAnchor.constraint(lessThanOrEqualTo: time.leadingAnchor, constant: -8),
            title.leadingAnchor.constraint(equalTo: source.leadingAnchor),
            title.trailingAnchor.constraint(equalTo: time.trailingAnchor),
            title.topAnchor.constraint(equalTo: source.bottomAnchor, constant: 6),
            preview.leadingAnchor.constraint(equalTo: source.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: time.trailingAnchor),
            preview.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 5),
        ])
        return cell
    }
}

extension MainWindowController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        SakugaFX.shared.inputDust(on: searchField)
        if selectedScope == .taskProgress { progressView.showOverview(restoreFocus: false) }
        loadedLimit = pageSize
        selectedEventID = nil
        reloadMessages()
    }
}

private final class WorkspaceWindowHeader: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = TankobonPalette.surface.cgColor }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

private final class WorkspaceWindowButton: NSButton {
    private let glyph = NSImageView()
    private var hovering = false

    init(symbol: String) {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryPushIn)
        glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        glyph.symbolConfiguration = .init(pointSize: 7, weight: .bold)
        glyph.contentTintColor = WorkspaceStyle.onAccent
        glyph.setAccessibilityElement(false)
        glyph.isHidden = true
        addSubview(glyph)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === glyph ? self : hit
    }

    override func layout() {
        super.layout()
        glyph.frame = bounds.insetBy(dx: 3, dy: 3)
    }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.55, dy: 0.55))
        let active = hovering || isHighlighted
        (active ? WorkspaceStyle.accent : WorkspaceStyle.outline).withAlphaComponent(active ? 1 : 0.62).setFill()
        circle.fill()
        WorkspaceStyle.muted.withAlphaComponent(0.32).setStroke()
        circle.lineWidth = 0.7
        circle.stroke()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        glyph.isHidden = false
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        glyph.isHidden = true
        needsDisplay = true
    }
}

private final class CenteredNavigationIcon: NSImageView {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

private final class WorkspaceNavigationRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isSelected: Bool { didSet { needsDisplay = true; updateColors() } }
    override func didAddSubview(_ subview: NSView) { super.didAddSubview(subview); updateColors() }
    override func drawBackground(in dirtyRect: NSRect) {
        let tile = bounds.insetBy(dx: 3, dy: 2)
        if isSelected {
            TankobonPalette.ink.setFill()
            NSBezierPath(rect: tile).fill()
        }
    }
    override func drawSelection(in dirtyRect: NSRect) {}
    private func updateColors() {
        guard numberOfColumns > 0, let cell = view(atColumn: 0) as? NSTableCellView else { return }
        for sub in cell.subviews {
            guard let tf = sub as? NSTextField else { continue }
            if tf === cell.textField {
                tf.textColor = isSelected ? .white : TankobonPalette.ink
            } else if tf.font?.pointSize ?? 0 >= 9.4 {
                tf.textColor = isSelected ? NSColor(calibratedWhite: 0.8, alpha: 1) : TankobonPalette.inkSoft
            }
        }
    }
}


private final class WorkspaceMessagePanel: NSTableRowView {
    private let row: Int
    private let count: Int
    private let unread: Bool

    init(row: Int, count: Int, unread: Bool) {
        self.row = row
        self.count = count
        self.unread = unread
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {
        MangaKomaRenderer.draw(
            in: self,
            bounds: bounds.insetBy(dx: 6, dy: 2),
            kind: .stack(index: row, count: count),
            tone: unread ? .dots : .plain,
            selected: isSelected
        )
    }
}

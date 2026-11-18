import AppKit
import TodoCore
import TodoFeature
import TodoUI

final class MainWindowController: NSWindowController {
    var onRefresh: (() -> Void)?
    var onToggleMergeB: (() -> Void)?
    private let mergeBButton = NSButton(title: "自动合B：已开启", target: nil, action: nil)
    var onReadStateChanged: (() -> Void)?

    private enum MessageScope: Equatable {
        case all
        case unread
        case todoHistory
        case source(EventSource)
    }

    private struct SidebarItem {
        let scope: MessageScope
        let title: String
        let symbol: String
    }

    private let todoStore: TodoStore
    private let historyController: TodoHistoryController
    private var contentSplit: NSSplitViewController!
    private var messageListItem: NSSplitViewItem!
    private var messageDetailItem: NSSplitViewItem!
    private var historyItem: NSSplitViewItem!
    private var showingHistory = false
    private let store: EventStore
    private let pageSize = 100
    private var loadedLimit = 100
    private var selectedScope: MessageScope = .all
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
    private let detailBodyTextView = NSTextView()
    private let detailOpenButton = WorkspaceButton(title: "打开原页面", target: nil, action: nil)
    private let searchField = NSSearchField()
    private var selectedEventID: String?

    private let sidebarItems: [SidebarItem] = [
        SidebarItem(scope: .all, title: "全部消息", symbol: "tray.full"),
        SidebarItem(scope: .unread, title: "未读消息", symbol: "circle.fill"),
        SidebarItem(scope: .todoHistory, title: "任务", symbol: "checklist"),
        SidebarItem(scope: .source(.feishu), title: "飞书", symbol: "message"),
        SidebarItem(scope: .source(.gotYourFiles), title: "A 面变化", symbol: "folder.badge.gearshape"),
        SidebarItem(scope: .source(.codex), title: "Codex", symbol: "terminal"),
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
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        configureWindow()
        configureContent()
        configureToolbar()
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
        sidebarTable.reloadData()
    }

    func setMergeBEnabled(_ enabled: Bool) {
        mergeBButton.title = enabled ? "自动合B：已开启" : "自动合B：已关闭"
        mergeBButton.state = enabled ? .on : .off
        mergeBButton.toolTip = enabled
            ? "点击关闭自动合B；已开始的预检继续完成"
            : "点击开启自动合B；关闭期间的消息不会补跑"
        mergeBButton.setAccessibilityValue(enabled ? "已开启" : "已关闭")
    }

    @objc private func toggleMergeB() { onToggleMergeB?() }

    func reload() {
        refreshCounts()
        reloadMessages(preserving: selectedEventID)
    }

    deinit {NotificationCenter.default.removeObserver(self)}
    @objc private func todoChanged(_ note:Notification) {
        guard let changed=note.object as? TodoStore, changed === todoStore else{return}
        DispatchQueue.main.async{[weak self] in self?.sidebarTable.reloadData()}
    }
    func showTodoHistory() {
        show()
        if let index=sidebarItems.firstIndex(where:{$0.scope == .todoHistory}) {sidebarTable.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)}
    }
    private func updateHistoryVisibility() {
        let needed=selectedScope == .todoHistory
        guard needed != showingHistory else{return}
        if needed {
            contentSplit.removeSplitViewItem(messageDetailItem);contentSplit.removeSplitViewItem(messageListItem)
            contentSplit.addSplitViewItem(historyItem)
        } else {
            contentSplit.removeSplitViewItem(historyItem);contentSplit.addSplitViewItem(messageListItem);contentSplit.addSplitViewItem(messageDetailItem)
        }
        showingHistory=needed
    }
    private func configureWindow() {
        guard let window else { return }
        window.title = "知悉中心"
        window.minSize = NSSize(width: 960, height: 600)
        window.center()
        window.setFrameAutosaveName("ZhixiCenterMainWindow")
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = WorkspaceStyle.surface
        window.isReleasedWhenClosed = false
    }

    private func configureContent() {
        let splitController = NSSplitViewController(); contentSplit=splitController
        splitController.splitView.isVertical = true
        splitController.splitView.dividerStyle = .thin
        splitController.splitView.autosaveName = "ZhixiCenterMainSplitView"

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: makeSidebarController())
        sidebarItem.minimumThickness = 190
        sidebarItem.maximumThickness = 240
        sidebarItem.canCollapse = true

        let listItem = NSSplitViewItem(contentListWithViewController: makeMessageListController())
        listItem.minimumThickness = 300

        let detailItem = NSSplitViewItem(viewController: makeDetailController())
        detailItem.minimumThickness = 340

        messageListItem=listItem;messageDetailItem=detailItem
        historyItem=NSSplitViewItem(viewController:historyController);historyItem.minimumThickness=540
        splitController.addSplitViewItem(sidebarItem)
        splitController.addSplitViewItem(listItem)
        splitController.addSplitViewItem(detailItem)
        window?.contentViewController = splitController
    }

    private func makeSidebarController() -> NSViewController {
        let controller = NSViewController()
        let background = WorkspaceSurface(WorkspaceStyle.canvas)
        let brand = NSTextField(labelWithString: "知悉中心")
        brand.font = .systemFont(ofSize: 16, weight: .semibold)
        let caption = NSTextField(labelWithString: "工作空间")
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = WorkspaceStyle.muted
        let identity = NSStackView(views: [brand, caption])
        identity.orientation = .vertical; identity.alignment = .leading; identity.spacing = 5
        background.addSubview(identity)
        identity.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            identity.topAnchor.constraint(equalTo: background.topAnchor, constant: 20),
            identity.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 22),
            identity.trailingAnchor.constraint(lessThanOrEqualTo: background.trailingAnchor, constant: -12)
        ])

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarColumn"))
        sidebarTable.addTableColumn(column)
        sidebarTable.headerView = nil
        sidebarTable.backgroundColor = .clear
        sidebarTable.style = .plain
        sidebarTable.intercellSpacing = NSSize(width: 0, height: 2)
        sidebarTable.focusRingType = .none
        sidebarTable.dataSource = self
        sidebarTable.delegate = self

        let scrollView = makeScrollView(for: sidebarTable)
        background.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: identity.bottomAnchor, constant: 22),
            scrollView.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        controller.view = background
        sidebarTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        return controller
    }

    private func makeMessageListController() -> NSViewController {
        let controller = NSViewController()
        let container = WorkspaceSurface(WorkspaceStyle.surface)

        listTitleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        listCountLabel.font = .systemFont(ofSize: 12)
        listCountLabel.textColor = .secondaryLabelColor

        let headerText = NSStackView(views: [listTitleLabel, listCountLabel])
        headerText.orientation = .horizontal
        headerText.alignment = .centerY
        headerText.spacing = 8

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MessageColumn"))
        messageTable.addTableColumn(column)
        messageTable.headerView = nil
        messageTable.rowHeight = 88
        messageTable.backgroundColor = .clear
        messageTable.focusRingType = .none
        messageTable.intercellSpacing = NSSize(width: 0, height: 1)
        messageTable.selectionHighlightStyle = .regular
        messageTable.dataSource = self
        messageTable.delegate = self
        messageTable.target = self
        messageTable.doubleAction = #selector(openSelectedEvent)

        let scrollView = makeScrollView(for: messageTable)
        emptyListLabel.font = .systemFont(ofSize: 15)
        emptyListLabel.textColor = .secondaryLabelColor
        emptyListLabel.alignment = .center

        loadMoreButton.bezelStyle = .inline
        loadMoreButton.target = self
        loadMoreButton.action = #selector(loadMore)

        [headerText, scrollView, emptyListLabel, loadMoreButton].forEach {
            container.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            headerText.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            headerText.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            headerText.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -18),
            scrollView.topAnchor.constraint(equalTo: headerText.bottomAnchor, constant: 20),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: loadMoreButton.topAnchor, constant: -6),
            emptyListLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyListLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            loadMoreButton.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            loadMoreButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            loadMoreButton.heightAnchor.constraint(equalToConstant: 24),
        ])
        controller.view = container
        return controller
    }

    private func makeDetailController() -> NSViewController {
        let controller = NSViewController()
        let container = WorkspaceSurface(WorkspaceStyle.canvas)

        detailPlaceholder.font = .systemFont(ofSize: 15)
        detailPlaceholder.textColor = WorkspaceStyle.muted

        detailSourceLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        detailSourceLabel.textColor = WorkspaceStyle.muted
        detailTitleLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        detailTitleLabel.maximumNumberOfLines = 3
        detailTitleLabel.cell?.wraps = true; detailTitleLabel.cell?.isScrollable = false
        detailTitleLabel.isSelectable = true
        detailMetaLabel.font = .systemFont(ofSize: 12)
        detailMetaLabel.textColor = .secondaryLabelColor

        detailBodyTextView.isEditable = false
        detailBodyTextView.isSelectable = true
        detailBodyTextView.drawsBackground = false
        detailBodyTextView.font = .systemFont(ofSize: 15)
        detailBodyTextView.textContainerInset = NSSize(width: 0, height: 8)
        detailBodyTextView.isVerticallyResizable = true
        detailBodyTextView.isHorizontallyResizable = false
        detailBodyTextView.autoresizingMask = [.width]
        detailBodyTextView.textContainer?.widthTracksTextView = true

        let bodyScrollView = NSScrollView()
        bodyScrollView.hasVerticalScroller = true
        bodyScrollView.drawsBackground = false
        bodyScrollView.documentView = detailBodyTextView

        WorkspaceStyle.button(detailOpenButton, symbol: "arrow.up.right")
        detailOpenButton.target = self
        detailOpenButton.action = #selector(openSelectedEvent)

        [detailSourceLabel, detailTitleLabel, detailMetaLabel, bodyScrollView, detailOpenButton].forEach {
            detailContent.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            detailSourceLabel.topAnchor.constraint(equalTo: detailContent.topAnchor, constant: 26),
            detailSourceLabel.leadingAnchor.constraint(equalTo: detailContent.leadingAnchor, constant: 28),
            detailSourceLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailOpenButton.leadingAnchor, constant: -12),
            detailTitleLabel.topAnchor.constraint(equalTo: detailSourceLabel.bottomAnchor, constant: 24),
            detailTitleLabel.leadingAnchor.constraint(equalTo: detailContent.leadingAnchor, constant: 28),
            detailTitleLabel.trailingAnchor.constraint(equalTo: detailContent.trailingAnchor, constant: -28),
            detailMetaLabel.topAnchor.constraint(equalTo: detailTitleLabel.bottomAnchor, constant: 12),
            detailMetaLabel.leadingAnchor.constraint(equalTo: detailContent.leadingAnchor, constant: 28),
            detailMetaLabel.trailingAnchor.constraint(equalTo: detailContent.trailingAnchor, constant: -28),
            bodyScrollView.topAnchor.constraint(equalTo: detailMetaLabel.bottomAnchor, constant: 24),
            bodyScrollView.leadingAnchor.constraint(equalTo: detailContent.leadingAnchor, constant: 28),
            bodyScrollView.trailingAnchor.constraint(equalTo: detailContent.trailingAnchor, constant: -28),
            bodyScrollView.bottomAnchor.constraint(equalTo: detailContent.bottomAnchor, constant: -24),
            detailOpenButton.trailingAnchor.constraint(equalTo: detailContent.trailingAnchor, constant: -28),
            detailOpenButton.centerYAnchor.constraint(equalTo: detailSourceLabel.centerYAnchor),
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
        let toolbar = NSToolbar(identifier: "ZhixiCenterToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbar = toolbar
        window?.toolbarStyle = .unifiedCompact
        searchField.placeholderString = "搜索消息"
        searchField.delegate = self
    }

    private func makeScrollView(for tableView: NSTableView) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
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
            sidebarTable.reloadData()
        } catch {}
    }

    private func reloadMessages(preserving eventID: String? = nil) {
        guard contentSplit != nil else{return}
        updateHistoryVisibility()
        if selectedScope == .todoHistory {historyController.setSearch(searchField.stringValue);return}
        let source: EventSource?
        let unreadOnly: Bool
        switch selectedScope {
        case .todoHistory: return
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

        listTitleLabel.stringValue = scopeTitle(selectedScope)
        listCountLabel.stringValue = "\(totalCount) 条消息"
        emptyListLabel.stringValue = searchField.stringValue.isEmpty ? "暂无消息" : "没有匹配的消息"
        emptyListLabel.isHidden = !events.isEmpty
        loadMoreButton.isHidden = events.count >= totalCount
        messageTable.reloadData()

        if let eventID, let row = events.firstIndex(where: { $0.id == eventID }) {
            messageTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            messageTable.scrollRowToVisible(row)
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
        detailBodyTextView.textStorage?.setAttributedString(WorkspaceStyle.readingText(event.body))
        detailOpenButton.isHidden = !EventOpener.canOpen(event)
        detailOpenButton.title = event.source == .codex && event.url == nil ? "打开 Codex" : "打开原页面"
    }

    private func count(for scope: MessageScope) -> Int {
        switch scope {
        case .todoHistory: return todoStore.items.count
        case .all: return allCount
        case .unread: return unreadCount
        case let .source(source): return sourceCounts[source] ?? 0
        }
    }

    private func scopeTitle(_ scope: MessageScope) -> String {
        switch scope {
        case .todoHistory: return "任务"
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

    @objc private func refreshNow() {
        onRefresh?()
        reload()
    }

    @objc private func markAllRead() {
        guard selectedScope != .todoHistory else{return}
        try? store.markAllRead()
        reload()
        onReadStateChanged?()
    }

    @objc private func openSelectedEvent() {
        guard let event = events.first(where: { $0.id == selectedEventID }) else { return }
        EventOpener.open(event)
    }
}

extension MainWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === sidebarTable ? sidebarItems.count : events.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard tableView === sidebarTable else { return 88 }
        return row < 3 ? 36 : row == 3 ? 76 : 52
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        tableView === sidebarTable ? sidebarCell(row: row) : messageCell(event: events[row])
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tableView = notification.object as? NSTableView else { return }
        if tableView === sidebarTable {
            guard sidebarItems.indices.contains(tableView.selectedRow) else { return }
            selectedScope = sidebarItems[tableView.selectedRow].scope
            loadedLimit = pageSize
            selectedEventID = nil
            reloadMessages()
            return
        }

        guard events.indices.contains(tableView.selectedRow) else {
            selectedEventID = nil
            showDetail(nil)
            return
        }
        let event = events[tableView.selectedRow]
        selectedEventID = event.id
        showDetail(event)
        guard event.readAt == nil else { return }
        let readAt = Date()
        do {
            try store.markRead(id: event.id, at: readAt)
            events = EventListUpdater.markRead(id: event.id, at: readAt, in: events)
            refreshCounts()
            if selectedScope == .unread {
                totalCount = unreadCount
                listCountLabel.stringValue = "\(totalCount) 条消息"
            }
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
        let imageView = NSImageView(image: NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.title) ?? NSImage())
        let titleLabel = NSTextField(labelWithString: item.title)
        let countLabel = NSTextField(labelWithString: "\(count(for: item.scope))")
        let subtitleLabel = NSTextField(labelWithString: "")

        imageView.contentTintColor = WorkspaceStyle.muted
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = WorkspaceStyle.muted
        countLabel.alignment = .right
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor

        if case let .source(source) = item.scope {
            subtitleLabel.stringValue = statuses[source] ?? "未知"
        }

        [imageView, titleLabel, countLabel, subtitleLabel].forEach {
            cell.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor, constant: row < 3 ? 0 : row == 3 ? 8 : -7),
            imageView.widthAnchor.constraint(equalToConstant: 18),
            imageView.heightAnchor.constraint(equalToConstant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: imageView.centerYAnchor),
            countLabel.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            countLabel.centerYAnchor.constraint(equalTo: imageView.centerYAnchor),
            countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 8),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
        ])
        if row == 3 {
            let section = NSTextField(labelWithString: "消息来源")
            section.font = .systemFont(ofSize: 10, weight: .semibold); section.textColor = WorkspaceStyle.muted
            cell.addSubview(section); section.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                section.topAnchor.constraint(equalTo: cell.topAnchor, constant: 18),
                section.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10)
            ])
        }
        subtitleLabel.isHidden = row < 3
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        WorkspaceRowView()
    }

    private func messageCell(event: AppEvent) -> NSView {
        let cell = NSTableCellView()
        let unreadDot = WorkspaceSurface(event.readAt == nil ? WorkspaceStyle.accent : .clear)
        let title = NSTextField(labelWithString: event.title)
        let preview = NSTextField(labelWithString: event.body.replacingOccurrences(of: "\n", with: " "))
        let source = NSTextField(labelWithString: sourceTitle(event.source))
        let time = NSTextField(labelWithString: relativeDateFormatter.localizedString(for: event.createdAt, relativeTo: Date()))
        unreadDot.wantsLayer = true
        unreadDot.layer?.cornerRadius = 3
        title.font = .systemFont(ofSize: 14, weight: event.readAt == nil ? .semibold : .medium)
        title.lineBreakMode = .byTruncatingTail
        preview.font = .systemFont(ofSize: 12)
        preview.textColor = WorkspaceStyle.muted
        preview.lineBreakMode = .byTruncatingTail
        source.font = .systemFont(ofSize: 10, weight: .medium)
        source.textColor = WorkspaceStyle.muted
        time.font = .systemFont(ofSize: 10)
        time.textColor = WorkspaceStyle.muted
        time.alignment = .right
        for view in [unreadDot, title, preview, source, time] {
            cell.addSubview(view); view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            unreadDot.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 14),
            unreadDot.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            unreadDot.widthAnchor.constraint(equalToConstant: 6),
            unreadDot.heightAnchor.constraint(equalToConstant: 6),
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 28),
            title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -18),
            title.topAnchor.constraint(equalTo: source.bottomAnchor, constant: 6),
            preview.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            preview.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 5),
            source.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            source.topAnchor.constraint(equalTo: cell.topAnchor, constant: 12),
            time.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            time.centerYAnchor.constraint(equalTo: source.centerYAnchor),
            source.trailingAnchor.constraint(lessThanOrEqualTo: time.leadingAnchor, constant: -8)
        ])
        return cell
    }
}

extension MainWindowController: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        loadedLimit = pageSize
        selectedEventID = nil
        reloadMessages()
    }
}

extension MainWindowController: NSToolbarDelegate {
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .refreshMessages, .markAllRead, .automaticMergeB, .flexibleSpace, .messageSearch]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .refreshMessages, .markAllRead, .automaticMergeB, .flexibleSpace, .messageSearch]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .automaticMergeB:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "自动合B"
            WorkspaceStyle.button(mergeBButton, symbol: "bolt.horizontal.circle")
            mergeBButton.target = self
            mergeBButton.action = #selector(toggleMergeB)
            item.view = mergeBButton
            item.visibilityPriority = .high
            return item
        case .refreshMessages:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "立即刷新"
            item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(refreshNow)
            return item
        case .markAllRead:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "全部标为已读"
            item.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(markAllRead)
            return item
        case .messageSearch:
            let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "搜索"
            item.searchField = searchField
            return item
        default:
            return nil
        }
    }
}

private extension NSToolbarItem.Identifier {
    static let automaticMergeB = NSToolbarItem.Identifier("AutomaticMergeB")
    static let refreshMessages = NSToolbarItem.Identifier("RefreshMessages")
    static let markAllRead = NSToolbarItem.Identifier("MarkAllRead")
    static let messageSearch = NSToolbarItem.Identifier("MessageSearch")
}

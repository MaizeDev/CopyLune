//
//  HistoryListView.swift
//  CopyLune
//

import SwiftUI

struct HistoryListView: View {

    @Environment(AppPreferences.self) private var preferences
    @Environment(HistoryPanelViewState.self) private var panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(HistoryStore.self)
    private var store

    @Binding
    private var selectedItemID: UUID?

    /// 用户还没有手动操作（方向键、点击、固定、收藏、删除）时为 true。
    /// 此时选中项始终跟随列表最上面一条：
    /// 刚复制完就打开面板、新内容稍后才被记录进来，也会自动选中最新的一条。
    /// 一旦用户开始操作，就保持用户自己的选择。
    @State
    private var followsTopItem = true

    /// 已经完成、并且和当前搜索框内容对应的匹配结果。
    @State
    private var completedSearch: SearchInput?

    @State
    private var searchMatchIDs: Set<UUID>?

    /// 搜索输入：搜索词、分区和列表版本。
    /// 任何一项变化都会取消上一次搜索，重新开始。
    private struct SearchInput: Equatable {
        let query: String
        let section: HistoryPanelSection
        let typeFilter: HistoryPanelTypeFilter
        let selectedAppBundleID: String?
        let revision: Int
    }

    let searchText: String
    let section: HistoryPanelSection
    let typeFilter: HistoryPanelTypeFilter
    let selectedAppBundleID: String?
    let commandRequest: HistoryPanelCommandRequest?
    let defaultCopyMode: ClipboardCopyMode
    let onDelete: (HistoryRow) -> Void
    let onTogglePin: (HistoryRow) -> Void
    let onToggleFavorite: (HistoryRow) -> Void
    let onChoose: (HistoryRow, ClipboardCopyMode) -> Bool
    let onCopyFailure: (HistoryRow) -> Void
    let onClose: () -> Void
    let onBeginDrag: (HistoryRow, NSEvent, NSView) -> Bool
    let isListFocused: Bool
    let onFocusList: () -> Void

    init(
        searchText: String,
        section: HistoryPanelSection,
        typeFilter: HistoryPanelTypeFilter,
        selectedAppBundleID: String? = nil,
        selectedItemID: Binding<UUID?>,
        commandRequest: HistoryPanelCommandRequest?,
        defaultCopyMode: ClipboardCopyMode,
        onDelete: @escaping (HistoryRow) -> Void,
        onTogglePin: @escaping (HistoryRow) -> Void,
        onToggleFavorite: @escaping (HistoryRow) -> Void,
        onChoose: @escaping (HistoryRow, ClipboardCopyMode) -> Bool,
        onCopyFailure: @escaping (HistoryRow) -> Void,
        onClose: @escaping () -> Void,
        onBeginDrag: @escaping (HistoryRow, NSEvent, NSView) -> Bool,
        isListFocused: Bool,
        onFocusList: @escaping () -> Void
    ) {
        self.searchText = searchText
        self.section = section
        self.typeFilter = typeFilter
        self.selectedAppBundleID = selectedAppBundleID
        self._selectedItemID = selectedItemID
        self.commandRequest = commandRequest
        self.defaultCopyMode = defaultCopyMode
        self.onDelete = onDelete
        self.onTogglePin = onTogglePin
        self.onToggleFavorite = onToggleFavorite
        self.onChoose = onChoose
        self.onCopyFailure = onCopyFailure
        self.onClose = onClose
        self.onBeginDrag = onBeginDrag
        self.isListFocused = isListFocused
        self.onFocusList = onFocusList
    }

    var body: some View {
        // 每次刷新只过滤、排序一次，后面所有用到的地方共用这份结果。
        let input = SearchInput(query: normalizedSearchQuery, section: section, typeFilter: typeFilter,
                                selectedAppBundleID: selectedAppBundleID, revision: store.revision)
        let pending = (!input.query.isEmpty || typeFilter == .link) && completedSearch != input
        let scoped = pending ? [] : scopedItems
        let visibleItems = visibleItems(from: scoped)
        let visibleIDs = visibleItems.map(\.id)

        VStack(spacing: 0) {
            if pending {
                ProgressView("正在搜索…").controlSize(.small)
            } else if visibleItems.isEmpty {
                if !normalizedSearchQuery.isEmpty {
                    noSearchResultsState
                } else if scoped.isEmpty {
                    noHistoryState
                } else {
                    noSearchResultsState
                }
            } else {
                historyRows(visibleItems, visibleIDs: visibleIDs)
                if panel.selection.active { selectionBar(visibleIDs) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if !pending { reconcileSelection(in: visibleIDs) }
        }
        .onChange(of: visibleIDs) { old, current in
            // 等待时的空列表只是占位；同条件的版本刷新应保留原选择，
            // 直到新结果完成后，再按实际可见 ID 校准。
            guard !pending else { return }
            if panel.selection.active { panel.selection.reconcile(with: current) }
            if !followsTopItem, let selectedItemID, !current.contains(selectedItemID),
               let index = old.firstIndex(of: selectedItemID) {
                let remaining = Set(current)
                self.selectedItemID = old.dropFirst(index).first(where: remaining.contains)
                    ?? old.prefix(index).last(where: remaining.contains)
            }
            reconcileSelection(in: current)
        }
        .onChange(of: pending) {
            // 等待占位与最终空结果的 ID 都是 []，不会触发上面的 onChange。
            if !pending && visibleIDs.isEmpty {
                panel.cancelMultiSelection()
                reconcileSelection(in: visibleIDs)
            }
        }
        .onChange(of: searchText) {
            // 搜索词变化（输入或清空）后，高亮回到第一条结果。
            followsTopItem = true
            reconcileSelection(in: visibleIDs)
        }
        .onChange(of: section) {
            // 切换“历史/收藏”后，同样回到第一条。
            followsTopItem = true
            reconcileSelection(in: visibleIDs)
        }
        .onChange(of: typeFilter) {
            followsTopItem = true
            reconcileSelection(in: visibleIDs)
        }
        .onChange(of: selectedAppBundleID) {
            followsTopItem = true
            reconcileSelection(in: visibleIDs)
        }
        .onChange(of: isListFocused) {
            // 进入列表焦点后，选中项固定下来，不再自动跟随最上面一条。
            if isListFocused {
                followsTopItem = false
            }
        }
        .onChange(of: commandRequest) {
            guard let commandRequest else {
                return
            }

            guard panel.deletePrompt == nil, !pending || commandRequest.command == .dismiss else { return }
            handle(commandRequest.command, items: visibleItems)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selectedAppBundleID)
        .task(id: input) {
            await updateSearchMatches(input)
        }
    }

    private func selectionBar(_ ids: [UUID]) -> some View {
        let count = panel.selection.ids.count
        let all = count == ids.count
        return HStack(spacing: 16) {
            Button(all ? "取消全选" : "全选") {
                onFocusList()
                panel.selection.selectAll(all ? [] : ids)
            }
            .buttonStyle(.borderless)
            Text("已选 \(count) 条").monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button("取消", action: panel.cancelMultiSelection).buttonStyle(.borderless)
            Button("删除 \(count) 条", systemImage: "trash", role: .destructive) {
                removeSelection(in: ids)
            }
            .buttonStyle(.borderedProminent).tint(.red).disabled(count == 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(SpotlightTheme.separator, lineWidth: 0.5) }
        .padding(.horizontal, 6).padding(.top, 6)
    }

    private func removeSelection(in ids: [UUID]) {
        guard panel.selection.ids.isSubset(of: ids) else {
            panel.selection.reconcile(with: ids)
            return
        }
        panel.removeSelected()
    }

    private func toggle(_ item: HistoryRow, extend: Bool, ids: [UUID]) {
        panel.cancelInspection()
        if extend {
            panel.selection.extend(from: selectedItemID, to: item.id, in: ids)
        } else {
            panel.selection.toggle(item.id)
        }
        selectFromPointer(item)
    }

    private func historyRows(
        _ visibleItems: [HistoryRow],
        visibleIDs: [UUID]
    ) -> some View {
        // 固定每分钟刷新一次相对时间，避免每次列表重绘都新建一个从 `.now`
        // 开始的定时计划，导致“1 分钟前”之类的文字偶尔不刷新。
        let shortcuts = Dictionary(uniqueKeysWithValues: zip(visibleIDs.prefix(9), 1...9))
        return TimelineView(.everyMinute) { context in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(visibleItems) { item in
                            HistoryPanelListRow(
                                item: item,
                                isSelected: panel.selection.active ? panel.selection.ids.contains(item.id) : selectedItemID == item.id,
                                isMultiSelecting: panel.selection.active,
                                isCursor: selectedItemID == item.id,
                                onToggle: { extend in
                                    toggle(item, extend: extend, ids: visibleIDs)
                                },
                                referenceDate: context.date,
                                shortcutNumber: shortcuts[item.id],
                                onSelect: {
                                    selectFromPointer(item)
                                    panel.inspectFile(item, explicit: false)
                                },
                                onDoubleClick: {
                                    selectFromPointer(item)
                                    choose(item, mode: defaultCopyMode)
                                },
                                onBeginDrag: onBeginDrag
                            )
                            .contextMenu {
                                if panel.selection.active {
                                    Button(panel.selection.ids.contains(item.id) ? "取消选中" : "选中") {
                                        toggle(item, extend: false, ids: visibleIDs)
                                    }
                                    Button("退出多选", action: panel.cancelMultiSelection)
                                } else {
                                    itemMenu(item, ids: visibleIDs)
                                }
                            }
                            .accessibilityAddTraits(.isButton)
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                }
                .modifier(PanelScrollIndicator())
                .onGeometryChange(for: CGSize.self) { $0.size } action: { _, _ in
                    if let selectedItemID { proxy.scrollTo(selectedItemID) }
                }
                .onChange(of: selectedItemID) {
                    guard let selectedItemID else { return }
                    proxy.scrollTo(selectedItemID)
                }
                .onChange(of: visibleIDs) {
                    guard followsTopItem, let selectedItemID else { return }
                    proxy.scrollTo(selectedItemID, anchor: .top)
                }
            }
        }
    }

    @ViewBuilder private func itemMenu(_ item: HistoryRow, ids: [UUID]) -> some View {
        if preferences.nativeMultiSelect {
            Button("多选", systemImage: "checklist") {
                toggle(item, extend: false, ids: ids)
            }
            Divider()
        }
        Button("复制", systemImage: "doc.on.clipboard") {
            choose(item, mode: defaultCopyMode)
        }
        if let url = item.imageURL {
            ImagePathActions(url: url)
        }
        if item.supportsPlainText {
            Button(defaultCopyMode.alternative.title, systemImage: "textformat") {
                choose(item, mode: alternativeMode(for: item))
            }
        }
        Divider()
        if panel.showsPreview(preferences.previewMode) {
            Button("隐藏预览", systemImage: "sidebar.right") {
                panel.previewOverride = false
            }
        } else {
            Button("显示预览", systemImage: "sidebar.right") {
                selectFromPointer(item)
                panel.previewOverride = true
            }
        }
        Button(item.isPinned ? "取消固定" : "固定", systemImage: "pin") {
            onTogglePin(item)
        }
        Button(item.isFavorite ? "取消收藏" : "收藏", systemImage: "star") {
            onToggleFavorite(item)
        }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) {
            onDelete(item)
        }
    }

    // MARK: - Items

    private var scopedItems: [HistoryRow] {
        if section == .history, typeFilter == .all, selectedAppBundleID == nil { return store.rows }
        return store.rows.filter { section.includes($0, type: typeFilter, app: selectedAppBundleID) }
    }

    private var normalizedSearchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func visibleItems(from scoped: [HistoryRow]) -> [HistoryRow] {
        let matched: [HistoryRow]

        if normalizedSearchQuery.isEmpty && typeFilter != .link {
            matched = scoped
        } else if let searchMatchIDs {
            matched = scoped.filter { searchMatchIDs.contains($0.id) }
        } else {
            return []
        }

        if section == .favorites {
            return matched.sorted { lhs, rhs in
                (lhs.favoritedAt ?? lhs.timestamp) >
                    (rhs.favoritedAt ?? rhs.timestamp)
            }
        }

        // 列表数据已经按时间从新到旧排好了，
        // 这里只需要把固定的记录提到最前面，不必整体重新排序。
        let pinned = matched
            .filter(\.isPinned)
            .sorted { $0.timestamp > $1.timestamp }

        guard !pinned.isEmpty else {
            return matched
        }

        return pinned + matched.filter { !$0.isPinned }
    }

    // MARK: - Search

    /// 防抖后在主线程分片计算搜索结果。
    /// 每条记录都可能要读取外部存储中的完整内容，一次算完会卡住界面；
    /// 这里每处理一小批就让出一次主线程，并在任务取消时立即退出。
    private func updateSearchMatches(_ input: SearchInput) async {
        let query = input.query

        guard !query.isEmpty || input.typeFilter == .link else {
            searchMatchIDs = nil
            completedSearch = nil
            return
        }

        if !query.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
        guard !Task.isCancelled else {
            return
        }

        guard let matched = await HistorySearch.matchingIDs(in: scopedItems, query: query,
            linksOnly: input.typeFilter == .link, store: store),
              !Task.isCancelled, store.revision == input.revision else {
            return
        }

        searchMatchIDs = matched
        completedSearch = input
    }

    // MARK: - Selection

    private func reconcileSelection(in itemIDs: [UUID]) {
        // A retiring layout can still deliver callbacks after the panel closes.
        guard panel.isPresented else { return }
        if followsTopItem {
            selectedItemID = itemIDs.first
            return
        }

        selectedItemID = HistorySelection.reconciled(
            selectedItemID,
            in: itemIDs
        )
    }

    private func handle(
        _ command: HistoryPanelCommand,
        items: [HistoryRow]
    ) {
        followsTopItem = false

        let itemIDs = items.map(\.id)
        let selectedItem = items.first { item in
            item.id == selectedItemID
        }

        if panel.selection.active {
            switch command {
            case .deleteSelection: removeSelection(in: itemIDs); return
            case .dismiss: panel.cancelMultiSelection(); return
            case .chooseSelection, .chooseSelectionAlternative, .togglePin, .toggleFavorite: return
            default: break
            }
        }
        switch command {
        case .extendSelection(let offset):
            guard preferences.nativeMultiSelect, isListFocused,
                  let target = HistorySelection.moving(from: selectedItemID, offset: offset, in: itemIDs) else { return }
            panel.selection.extend(from: selectedItemID, to: target, in: itemIDs)
            selectedItemID = target
        case .selectAll:
            guard preferences.nativeMultiSelect, isListFocused, !itemIDs.isEmpty else { return }
            panel.selection.selectAll(itemIDs)
        case .moveSelection(let offset):
            selectedItemID = HistorySelection.moving(
                from: selectedItemID,
                offset: offset,
                in: itemIDs
            )

        case .chooseSelection:
            guard let selectedItem else {
                return
            }

            choose(selectedItem, mode: defaultCopyMode)

        case .chooseSelectionAlternative:
            guard let selectedItem else {
                return
            }

            choose(selectedItem, mode: alternativeMode(for: selectedItem))

        case .selectItem(let index):
            guard let itemID = HistorySelection.item(
                at: index,
                in: itemIDs
            ) else {
                return
            }

            selectedItemID = itemID

        case .deleteSelection:
            guard let selectedItem else {
                return
            }

            selectedItemID = HistorySelection.afterRemoving(
                selectedItem.id,
                from: itemIDs
            )
            onDelete(selectedItem)

        case .togglePin:
            guard let selectedItem else {
                return
            }

            onTogglePin(selectedItem)

        case .toggleFavorite:
            guard let selectedItem else {
                return
            }

            onToggleFavorite(selectedItem)

        case .dismiss:
            onClose()
        }
    }

    private func selectFromPointer(_ item: HistoryRow) {
        followsTopItem = false
        selectedItemID = item.id
        onFocusList()
    }

    private func choose(_ item: HistoryRow, mode: ClipboardCopyMode) {
        guard onChoose(item, mode) else {
            onCopyFailure(item)
            return
        }

        onClose()
    }

    private func alternativeMode(for item: HistoryRow) -> ClipboardCopyMode {
        guard item.supportsPlainText else {
            return .original
        }

        return defaultCopyMode.alternative
    }

    // MARK: - Empty states

    private var noHistoryState: some View {
        Group {
            if hasItemsInCurrentSection && typeFilter != .all {
                ContentUnavailableView {
                    Label("没有\(typeFilter.title)记录", systemImage: typeFilter.symbol)
                } description: {
                    Text("切换到“全部”查看其他内容类型")
                }
            } else {
                ContentUnavailableView {
                    Label(emptyStateTitle, systemImage: section.systemImage)
                } description: {
                    Text(emptyStateDescription)
                }
            }
        }
    }

    private var hasItemsInCurrentSection: Bool {
        switch section {
        case .history:
            !store.rows.isEmpty
        case .favorites:
            store.rows.contains(where: \.isFavorite)
        }
    }

    private var emptyStateTitle: String {
        switch section {
        case .history:
            "还没有剪贴板记录"
        case .favorites:
            "还没有收藏"
        }
    }

    private var emptyStateDescription: String {
        switch section {
        case .history:
            "复制过的内容会出现在这里"
        case .favorites:
            "选中一条记录后，点击星标将它收藏在这里"
        }
    }

    private var noSearchResultsState: some View {
        ContentUnavailableView.search(text: searchText)
    }
}

//
//  HistoryPanel.swift
//  CopyLune
//

import AppKit
import QuartzCore
import SwiftUI

@MainActor
final class HistoryPanel: NSPanel {

    private static let panelSize = NSSize(
        width: HistoryPanelLayout.width,
        height: HistoryPanelLayout.height
    )

    /// 因失去 key 状态而自动隐藏之后，这段时间内忽略 `toggle()` 的重新显示。
    /// 点击菜单栏图标时，面板会先失去 key 被隐藏，随后图标的 action 才触发；
    /// 不加这个间隔，面板会被刚关掉又立刻弹出。
    private static let reopenSuppressionInterval: TimeInterval = 0.25

    private let viewState = HistoryPanelViewState(isPresented: false)
    private var lastResignHideDate = Date.distantPast
    private var pendingNotice: String?
    private var releasePreviews: Task<Void, Never>?
    private var openingChangeCount = 0
    private var closedAt = Date.distantPast

    // A nonactivating panel leaves Xcode/WeChat frontmost. Exclude images
    // copied before opening, and allow one polling interval after dismissal.
    var mayBeScreenshotSource: Bool {
        NSPasteboard.general.changeCount != openingChangeCount && !dragCoordinator.isDragging
            && ((isVisible && isKeyWindow) || Date().timeIntervalSince(closedAt) < 0.55)
    }

    private static let positionOffsetKey = "historyPanelPositionOffset"

    /// 用户拖动浮窗后，相对“屏幕可见区域中心”的偏移。下次打开时沿用。
    private var positionOffset = HistoryPanel.loadPositionOffset()

    /// 删除成功时返回被删除记录的副本，用于“撤销删除”。
    private let onDelete: (HistoryRow) -> HistoryItemSnapshot?
    private let onRestore: ([HistoryItemSnapshot]) -> Bool
    private let onTogglePin: (HistoryRow) -> Void
    private let onToggleFavorite: (HistoryRow) -> Void
    private let onChoose: (HistoryRow, ClipboardCopyMode) -> Bool
    private let preferences: AppPreferences
    private var dragCoordinator: PanelDragCoordinator!

    init(
        cleanup: InvalidCleanup,
        store: HistoryStore,
        preferences: AppPreferences,
        onDelete: @escaping (HistoryRow) -> HistoryItemSnapshot?,
        onRestore: @escaping ([HistoryItemSnapshot]) -> Bool,
        onTogglePin: @escaping (HistoryRow) -> Void,
        onToggleFavorite: @escaping (HistoryRow) -> Void,
        onChoose: @escaping (HistoryRow, ClipboardCopyMode) -> Bool
    ) {
        self.preferences = preferences
        self.onDelete = onDelete
        self.onRestore = onRestore
        self.onTogglePin = onTogglePin
        self.onToggleFavorite = onToggleFavorite
        self.onChoose = onChoose

        super.init(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [
                .borderless,
                .nonactivatingPanel
            ],
            backing: .buffered,
            defer: false
        )

        dragCoordinator = PanelDragCoordinator(
            panel: self,
            store: store,
            preferences: preferences
        )

        viewState.cleanup = cleanup
        viewState.deleteSelected = { [weak manager = cleanup.manager] ids, prompt in
            manager?.deleteSelection(ids, confirmed: prompt) ?? .failed
        }
        configureWindow()
        configureContent(store: store)
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    // AppKit can route ⌘A/⌘Z to the field editor before sendEvent sees the key down.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, viewState.isListFocused,
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a" where preferences.nativeMultiSelect:
                if !event.isARepeat && viewState.deletePrompt == nil && viewState.filePrompt == nil {
                    viewState.cancelInspection()
                    viewState.send(.selectAll)
                }
                return true
            case "z" where viewState.undoCount > 0:
                if !event.isARepeat && !viewState.selection.active && viewState.filePrompt == nil {
                    performUndoDelete()
                }
                return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .leftMouseDown || event.type == .rightMouseDown {
            viewState.cancelInspection()
        }
        if viewState.filePrompt != nil || viewState.deletePrompt != nil {
            if event.type == .keyDown {
                guard !event.isARepeat else { return }
                switch event.keyCode {
                case 53, 36, 76:
                    if viewState.deletePrompt != nil { viewState.deletePrompt = nil }
                    else { viewState.dismissPrompt() }
                case 48: super.sendEvent(event)
                case 49 where !(firstResponder is NSTextView): super.sendEvent(event)
                default: break
                }
            } else {
                super.sendEvent(event)
            }
            return
        }
        if event.type == .leftMouseDown {
            switch HistoryPanelLayout.headerTarget(at: event.locationInWindow, size: frame.size,
                                                  hasQuery: !viewState.searchText.isEmpty) {
            case .edge:
                if event.clickCount == 2 { resetPosition() } else { performDrag(with: event) }
                return
            case .search:
                if startsWindowDrag(event) {
                    performDrag(with: event)
                    return
                }
                viewState.focusSearch()
                viewState.requestSearchFocus()
            case .clear:
                viewState.focusSearch()
            case .content:
                break
            }
        }

        guard event.type == .keyDown else {
            super.sendEvent(event)
            return
        }

        if let fieldEditor = firstResponder as? NSTextView {
            // 输入法组合中的按键一律交给输入框。
            if fieldEditor.hasMarkedText() {
                super.sendEvent(event)
                return
            }

            // 列表焦点是逻辑焦点，搜索框的编辑器可能仍是 firstResponder。
            if !viewState.selection.active, fieldEditor.string.isEmpty || viewState.isListFocused,
               isUndoDeleteShortcut(event),
               performUndoDelete() {
                return
            }
        } else if !viewState.selection.active, isUndoDeleteShortcut(event),
                  performUndoDelete() {
            return
        }

        if viewState.selection.active, HistoryPanelKeyboard.isEscape(
            keyCode: event.keyCode, modifierFlags: event.modifierFlags
        ) {
            if !event.isARepeat { viewState.cancelMultiSelection() }
            return
        }

        // 搜索框里有内容时，Esc 先清空搜索；再按一次才关闭浮窗。
        if HistoryPanelKeyboard.isEscape(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags
        ),
           !viewState.searchText.isEmpty {
            viewState.searchText = ""
            viewState.focusSearch()
            viewState.requestSearchFocus()
            return
        }

        let appMode = viewState.selectedTypeFilter == .app
        let inGrid = appMode && viewState.selectedAppBundleID == nil
        if inGrid, viewState.searchText.isEmpty,
           event.modifierFlags.intersection([.command, .control, .shift, .option]).isEmpty,
           event.keyCode == 123 || event.keyCode == 124 {
            viewState.send(.moveSelection(event.keyCode == 123 ? -1 : 1))
            return
        }

        guard let command = HistoryPanelKeyboard.command(
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags
        ) else {
            // 输入文字、粘贴等：焦点回到搜索框。
            viewState.focusSearch()
            super.sendEvent(event)
            return
        }

        switch command {
        case .selectAll, .extendSelection:
            guard !inGrid, preferences.nativeMultiSelect, viewState.isListFocused else {
                super.sendEvent(event)
                return
            }
        default: break
        }

        if appMode, command == .dismiss {
            if !event.isARepeat {
                if inGrid { hide() } else { viewState.openApp(nil) }
            }
            return
        }
        if inGrid {
            guard !event.isARepeat || command.allowsKeyRepeat else { return }
            switch command {
            case .deleteSelection: super.sendEvent(event)
            case .moveSelection(let direction): viewState.send(.moveSelection(direction * SourceAppGrid.columnCount))
            case .chooseSelection, .selectItem: viewState.send(command)
            default: break
            }
            return
        }

        switch command {
        case .deleteSelection:
            // 只有焦点在列表上（用方向键或点击选过卡片）时才删除记录。
            // 焦点在搜索框时，Delete 只用来编辑搜索框里的文字。
            guard viewState.isListFocused else {
                super.sendEvent(event)
                return
            }

        case .moveSelection:
            // 焦点在搜索框时，第一次按方向键只是“进入列表”：
            // 选中当前高亮的候选项（通常是第一条），不移动。
            // 进入列表之后再按，才会真正移动。
            guard viewState.isListFocused else {
                viewState.focusList()
                return
            }

        case .selectItem:
            viewState.focusList()

        default:
            break
        }

        guard !event.isARepeat || command.allowsKeyRepeat else {
            return
        }

        viewState.send(command)
    }

    // MARK: - Position

    /// 在输入框接管鼠标跟踪前区分拖窗与点击。保留 mouseUp，让编辑器正常定位光标。
    private func startsWindowDrag(_ down: NSEvent) -> Bool {
        guard down.clickCount == 1,
              down.modifierFlags.intersection([.command, .control, .shift, .option]).isEmpty,
              (firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        let start = down.locationInWindow
        while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                   inMode: .eventTracking, dequeue: false), next.type == .leftMouseDragged {
            let point = next.locationInWindow
            if hypot(point.x - start.x, point.y - start.y) >= 4 { return true }
            // 吞掉点击时的轻微抖动，继续等待拖动或松开。
            _ = nextEvent(matching: .leftMouseDragged, until: .distantPast, inMode: .eventTracking, dequeue: true)
        }
        return false
    }

    private func rememberPosition() {
        guard isVisible, let screen else {
            return
        }

        let visibleFrame = screen.visibleFrame

        positionOffset = CGSize(
            width: frame.midX - visibleFrame.midX,
            height: frame.midY - visibleFrame.midY
        )
        savePositionOffset()
    }

    private func resetPosition() {
        positionOffset = .zero
        savePositionOffset()
        positionOnPointerScreen()
    }

    private static func loadPositionOffset() -> CGSize {
        guard let values = UserDefaults.standard.array(
            forKey: positionOffsetKey
        ) as? [Double],
              values.count == 2 else {
            return .zero
        }

        return CGSize(width: values[0], height: values[1])
    }

    private func savePositionOffset() {
        UserDefaults.standard.set(
            [
                Double(positionOffset.width),
                Double(positionOffset.height)
            ],
            forKey: Self.positionOffsetKey
        )
    }

    private func isUndoDeleteShortcut(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])

        return !event.isARepeat
            && modifiers == [.command]
            && event.charactersIgnoringModifiers?.lowercased() == "z"
    }

    func show() {
        releasePreviews?.cancel()
        releasePreviews = nil
        guard !isVisible else {
            makeKey()
            requestSearchFocus()
            return
        }

        openingChangeCount = NSPasteboard.general.changeCount
        viewState.noteShown()
        positionOnPointerScreen()
        // 拖出成功后窗口保持透明，直到下一次真正显示。
        alphaValue = 1
        makeKeyAndOrderFront(nil)
        requestSearchFocus()

        if let pendingNotice {
            self.pendingNotice = nil
            viewState.showNotice(pendingNotice)
        }
    }

    func showNotice(_ message: String) {
        if isVisible {
            viewState.showNotice(message)
        } else {
            pendingNotice = message
        }
    }

    func hide() {
        closedAt = Date()
        rememberPosition()
        orderOut(nil)

        // 下一次打开时回到干净的初始状态：
        // 清空搜索、回到“历史”分区、选中第一条并滚动到顶部。
        viewState.prepareForNextPresentation()
        schedulePreviewRelease()
    }

    /// Keep rapid reopenings warm, without retaining decoded images and search text all day.
    func schedulePreviewRelease(after delay: Duration = .seconds(30)) {
        releasePreviews?.cancel()
        releasePreviews = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, !self.viewState.isPresented else { return }
            HistoryPreviewCache.shared.discardDetailContent()
            ImageThumbnailService.shared.removeAll()
            FileThumbnailService.shared.removeAll()
            self.releasePreviews = nil
        }
    }

    /// 清空全部历史时调用，避免清空后还能通过 ⌘Z 把旧记录恢复回来。
    func clearUndoHistory() {
        viewState.clearUndoHistory()
    }

    func toggle() {
        guard !dragCoordinator.isDragging else {
            return
        }

        if isVisible {
            hide()
            return
        }

        let elapsed = Date().timeIntervalSince(lastResignHideDate)
        guard elapsed > Self.reopenSuppressionInterval else {
            return
        }

        show()
    }

    override func resignKey() {
        super.resignKey()

        guard isVisible, !dragCoordinator.isDragging else {
            return
        }

        lastResignHideDate = Date()
        hide()
    }

    // MARK: - External drag presentation

    func beginDragPresentation() {
        guard isVisible else {
            return
        }

        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().alphaValue = 0
        }
    }

    func restoreAfterDrag() {
        ignoresMouseEvents = false

        // 窗口始终没有 orderOut，因此直接沿用同一窗口做打开动画。
        // 不 makeKey、不激活 App，避免抢回拖放目标应用的焦点。
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().alphaValue = 1
        }
    }

    func finishSuccessfulDrag() {
        // 拖动时已淡出。避免 orderOut 再播放一次系统收起动画，
        // 快速放下时也不要让尚未淡出的窗口重新闪现。
        let previousBehavior = animationBehavior
        animationBehavior = .none
        alphaValue = 0
        hide()
        animationBehavior = previousBehavior
        ignoresMouseEvents = false
    }

    // MARK: - Undo delete

    /// 恢复最近一次删除的记录。没有可恢复的记录时返回 false。
    @discardableResult
    private func performUndoDelete() -> Bool {
        guard viewState.undoCount > 0 else { return false }
        guard let snapshots = viewState.restoreUndoGroup(using: onRestore, failureMessage: {
            viewState.cleanup?.manager.restoreFailure?.localizedDescription
                ?? HistoryManager.RestoreFailure.save.localizedDescription
        }) else { return true }

        return !snapshots.isEmpty
    }

    // MARK: - Configuration

    private func configureWindow() {
        title = "剪贴板历史"
        level = .floating
        acceptsMouseMovedEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // 拖动由标题栏区域自己处理（见 startsWindowDrag），不依赖窗口背景拖动。
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        // 面板在 resignKey() 中自行收起。不要再让 AppKit 隐藏一次，
        // 否则状态栏按钮切换时可能与自动失焦隐藏的时序冲突。
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient
        ]
    }

    private func configureContent(store: HistoryStore) {
        let rootView = HistoryPanelContentView(
            viewState: viewState,
            preferences: preferences,
            onDelete: { [weak self] item in
                guard let self else { return }
                guard let snapshot = self.onDelete(item) else {
                    if store.rows.contains(where: { $0.id == item.id }) {
                        viewState.selectedItemID = item.id
                        showNotice("删除失败，记录已保留。请稍后重试。")
                    }
                    return
                }

                self.viewState.offerUndo(for: snapshot)
            },
            onUndoDelete: { [weak self] in
                self?.performUndoDelete()
            },
            onTogglePin: onTogglePin,
            onToggleFavorite: onToggleFavorite,
            onChoose: onChoose,
            onClose: { [weak self] in
                self?.hide()
            },
            onBeginDrag: { [weak self] row, event, sourceView in
                self?.viewState.cancelInspection()
                return self?.dragCoordinator.beginDrag(
                    row: row,
                    event: event,
                    sourceView: sourceView
                ) ?? false
            }
        )
        .environment(store)

        // 在玻璃材质和弹窗遮罩合成后统一裁切，让窗口阴影沿同一轮廓绘制。
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.cornerCurve = .continuous
        host.layer?.cornerRadius = SpotlightTheme.panelRadius
        host.layer?.masksToBounds = true
        contentView = host
        invalidateShadow()
    }

    private func positionOnPointerScreen() {
        let screens = NSScreen.screens
        let pointerLocation = NSEvent.mouseLocation
        let screenIndex = HistoryPanelPlacement.screenIndex(
            containing: pointerLocation,
            screenFrames: screens.map(\.frame)
        )
        let targetScreen = screenIndex.map { screens[$0] }
            ?? NSScreen.main
            ?? screens.first

        guard let targetScreen else {
            center()
            return
        }

        let targetFrame = HistoryPanelPlacement.frame(
            panelSize: Self.panelSize,
            visibleFrame: targetScreen.visibleFrame,
            offset: positionOffset
        )

        setFrame(targetFrame, display: false)
    }

    private func requestSearchFocus() {
        Task { @MainActor [weak self] in
            await Task.yield()

            guard let self, self.isVisible else {
                return
            }

            self.viewState.requestSearchFocus()
        }
    }
}

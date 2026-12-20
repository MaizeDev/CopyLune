//
//  AppDelegate.swift
//  CopyLune
//
//  Created by wheat on 8/6/26.
//


import AppKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    let preferences = AppPreferences()

    private let updates = SoftwareUpdateChecker(defaults: .standard)
    private var access: RecordingAccess?
    private var statusBarController: StatusBarController?
    private var historyManager: HistoryManager?
    private var clipboardMonitor: ClipboardMonitor?
    private var historyPanel: HistoryPanel?
    private var hotKeyManager: HotKeyManager?
    private var settingsWindowController: SettingsWindowController?
    private var cleanupSchedule: CleanupSchedule?
    private var retentionTimer: Timer?

    func applicationDidFinishLaunching(
        _ notification: Notification
    ) {
        guard !CopyLuneApp.isTestHost else { return }
        DragTempFileStore.shared.cleanupExpiredFiles()

        let manager = HistoryManager(
            modelContainer: CopyLuneApp.modelContainer,
            maximumUnpinnedItemCount: { [weak preferences] in
                preferences?.maximumHistoryCount ?? 1_000
            },
            retentionDays: { [weak preferences] in
                preferences?.historyRetentionDays ?? 0
            },
            saveImportLimit: preferences.saveImportLimit
        )

        preferences.onMaximumHistoryCountChange = { [weak manager] in
            manager?.cleanupIfNeeded()
        }

        preferences.onHistoryRetentionDaysChange = { [weak manager] in
            manager?.cleanupIfNeeded()
        }

        historyManager = manager
        let access = RecordingAccess(defaults: .standard)
        self.access = access
        access.onStart = { [weak self] in self?.startMonitoring() }
        let pasteService = PasteService()
        let cleanup = InvalidCleanup(manager: manager, defaults: .standard)
        cleanupSchedule = cleanup.schedule
        cleanup.schedule.start(cleanup)
        let panel = HistoryPanel(
            cleanup: cleanup,
            store: manager.store,
            preferences: preferences,
            onDelete: { [weak manager] row in
                manager?.delete(id: row.id)
            },
            onRestore: { [weak manager] snapshots in
                manager?.restore(snapshots: snapshots) ?? false
            },
            onTogglePin: { [weak manager] row in
                manager?.togglePinned(id: row.id)
            },
            onToggleFavorite: { [weak manager] row in
                manager?.toggleFavorite(id: row.id)
            },
            onChoose: { [weak manager, weak self] row, mode in
                guard let item = manager?.store.item(id: row.id),
                      pasteService.copy(item: item, mode: mode) else {
                    return false
                }

                self?.clipboardMonitor?.markCurrentChangeAsSelfWrite()
                return true
            }
        )
        historyPanel = panel
        hotKeyManager = HotKeyManager(
            onTogglePanel: { [weak panel] in
                panel?.toggle()
            }
        )

        let settingsController = SettingsWindowController(
            updates: updates,
            access: access,
            cleanup: cleanup,
            preferences: preferences,
            onClearHistory: { [weak self] includeBackups in
                self?.clearHistory(includingBackups: includeBackups)
            }
        )
        settingsWindowController = settingsController

        statusBarController = StatusBarController(
            access: access,
            isRecordingPaused: { [weak self] in
                self?.preferences.isRecordingPaused ?? false
            },
            onToggleRecordingPaused: { [weak self] in
                guard let self else { return }
                preferences.isRecordingPaused.toggle()
                if !preferences.isRecordingPaused { clipboardMonitor?.resetRecordingBaseline() }
            },
            onTogglePanel: { [weak panel] in
                panel?.toggle()
            },
            onOpenSettings: { [weak self] page in
                self?.openSettings(page: page)
            }
        )

        preferences.onAppIconChange = { [weak self] icon in
            self?.statusBarController?.applyAppIcon(icon)
        }
        statusBarController?.applyAppIcon(preferences.appIcon)

        updates.onReminder = { [weak self] title in
            self?.statusBarController?.setUpdateReminder(title)
        }
        updates.install = { [weak self, weak cleanup] package, image in
            guard let self, let cleanup else { throw UpdateError.readOnly }
            let target = Bundle.main.bundleURL
            let candidate = try await UpdateInstaller.prepare(package, image: image, target: target)
            guard !cleanup.deleting, historyManager?.hasPendingCopies != true, !preferences.isRecordingPaused,
                  NSApp.modalWindow == nil, !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else {
                try? FileManager.default.removeItem(at: candidate.deletingLastPathComponent())
                throw UpdateError.busy
            }
            isReplacingApplication = true
            historyPanel?.hide()
            clipboardMonitor?.stop()
            hotKeyManager?.stop()
            do {
                try await UpdateInstaller.install(candidate, at: target) { url in
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.createsNewApplicationInstance = true
                    let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                    guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                          !app.isTerminated else { throw UpdateError.launch }
                }
                isReplacingApplication = false
                NSApp.terminate(nil)
            } catch {
                isReplacingApplication = false
                clipboardMonitor?.start()
                hotKeyManager?.start()
                throw error
            }
        }
        updates.start()

        if access.state == .started {
            startMonitoring()
        } else if access.state == .firstLaunch {
            access.deferStart()
            settingsController.show(page: .privacy)
        }

        // 启动时清理一次过期和超限的记录，之后每小时检查一次。
        manager.cleanupIfNeeded()

        retentionTimer = Timer.scheduledTimer(
            withTimeInterval: 60 * 60,
            repeats: true
        ) { [weak manager, weak access] _ in
            MainActor.assumeIsolated {
                manager?.cleanupIfNeeded()
                DragTempFileStore.shared.cleanupExpiredFiles()
                if access?.state == .started { HistoryFiles.cleanRecoveredFiles(changeCount: NSPasteboard.general.changeCount) }
            }
        }

        // 数据库出过问题（打不开、被迫新建）时，启动完成后告诉用户。
        if let issue = ModelContainerFactory.outcome.issue {
            presentPersistenceIssue(issue)
        } else if !manager.initialLoadSucceeded {
            presentHistoryReadFailure()
        } else if access.state == .started {
            Task { [weak self] in await self?.checkBackups(manager) }
        }
    }

    private func checkBackups(_ manager: HistoryManager) async {
        let revision = manager.store.revision
        let rows = manager.store.rows
        let defaults = UserDefaults.standard
        guard let backups = try? await BackupIndex.scan(in: StoreBackup.backupsDirectory, rows: rows),
              revision == manager.store.revision, NSApp.modalWindow == nil,
              let candidate = BackupIndex.reminder(in: backups, current: rows.count,
                                                    seen: defaults.stringArray(forKey: BackupIndex.reminderKey) ?? [])
        else { return }
        defaults.set(backups.map(\.id), forKey: BackupIndex.reminderKey)
        let alert = NSAlert()
        alert.messageText = "自动备份中有更多历史记录"
        alert.informativeText = "当前有 \(rows.count) 条记录。一份备份中另有 \(candidate.additions) 条，可能包含已删除的内容。你可以在偏好设置中检查后再决定是否合并。"
        alert.addButton(withTitle: "查看历史记录设置")
        alert.addButton(withTitle: "暂不处理")
        if alert.runModal() == .alertFirstButtonReturn { openSettings(page: .history) }
    }

    private func startMonitoring() {
        guard clipboardMonitor == nil, let manager = historyManager, access?.state == .started else { return }
        HistoryFiles.cleanRecoveredFiles(changeCount: NSPasteboard.general.changeCount)
        let monitor = ClipboardMonitor(
            shouldIgnoreSourceApplication: { [weak self] sourceBundleID in
                self?.preferences.shouldIgnore(sourceBundleID: sourceBundleID)
                    ?? false
            },
            isRecordingPaused: { [weak self] in
                self?.preferences.isRecordingPaused != false || NSPasteboard.general.accessBehavior == .alwaysDeny
            }
        )

        monitor.onCapture = { [weak manager, weak self] capture in
            guard let manager else {
                return
            }

            switch manager.add(capture: capture) {
            case .inserted(let item), .updatedExisting(let item):
                if capture.contentType == .fileURL, self?.preferences.keepFileCopies == true {
                    let urls = item.fileURLs
                    let id = item.id
                    manager.beginCopy(id: id, date: capture.capturedAt)
                    Task { [weak self, weak manager] in
                        defer { manager?.finishCopy(id: id, date: capture.capturedAt) }
                        let copies = await Task.detached(priority: .utility) { HistoryFiles.snapshots(urls) }.value
                        guard self?.preferences.keepFileCopies == true, !copies.isEmpty else { return }
                        manager?.attachMetadata(copies, id: id, capturedAt: capture.capturedAt)
                    }
                } else {
                    self?.matchScreenshot(capture, id: item.id)
                }
            case .failed:
                self?.historyPanel?.showNotice(
                    "这条内容没有保存成功。请检查磁盘空间后重试。"
                )
            }
        }

        clipboardMonitor = monitor

        monitor.panelCaptureContext = { [weak panel = historyPanel, weak preferences] in
            preferences?.inferPanelScreenshots == true && panel?.mayBeScreenshotSource == true
        }
        monitor.start()
        statusBarController?.refreshAppearance()
    }

    private func matchScreenshot(_ capture: ClipboardCapture, id: UUID) {
        guard capture.contentType == .image, capture.formatsData == nil,
              let folder = preferences.screenshotFolder else { return }
        let data = capture.contentData
        let date = capture.capturedAt
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard self?.preferences.screenshotFolder == folder,
                  self?.historyManager?.store.rows.contains(where: { $0.id == id && $0.timestamp == date }) == true else { return }
            let match = await Task.detached(priority: .utility) {
                ScreenshotMatcher.match(data, in: folder, at: date)
            }.value
            guard let self, let match, self.preferences.screenshotFolder == folder else { return }
            let tool = ScreenshotSource.hint(types: [], filename: match.lastPathComponent)
            let source = tool == ScreenshotSource.cleanShot && !capture.hasDeclaredSource
                && !self.preferences.shouldIgnore(sourceBundleID: ScreenshotSource.cleanShot)
                ? ("CleanShot X", ScreenshotSource.cleanShot) : nil
            self.historyManager?.attachMetadata([HistoryFiles.pathFormat(match)], id: id, capturedAt: date, source: source)
        }
    }

    private func presentHistoryReadFailure() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "无法读取剪贴板历史"
        alert.informativeText = "本次启动没有成功读取历史数据库。现有历史和收藏可能仍保存在磁盘上；请先退出应用并保留数据库文件，不要清空历史或卸载应用，再联系开发者协助恢复。"
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func presentPersistenceIssue(_ issue: PersistenceIssue) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = issue.title
        alert.informativeText = issue.message
        alert.addButton(withTitle: "好")

        if issue.revealURL != nil {
            alert.addButton(withTitle: "在 Finder 中显示")
        }

        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()

        if response == .alertSecondButtonReturn,
           let url = issue.revealURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// 打开偏好设置。
    ///
    /// 这里只使用菜单栏进程里手工创建的 `SettingsWindowController`。
    /// 之前尝试过 `showSettingsWindow:`，但菜单栏应用（LSUIElement）不是
    /// 常规前台应用，selector 可能返回 true 却不出现任何窗口；
    /// 同时保留手工窗口也能避免和 SwiftUI `Settings` 场景出现两个设置窗口。
    private func openSettings(page: SettingsPage?) {
        guard let settingsWindowController else {
            Logger(
                subsystem: Bundle.main.bundleIdentifier ?? "CopyLune",
                category: "AppDelegate"
            )
            .error("偏好设置窗口尚未创建")
            return
        }

        settingsWindowController.show(page: page)
    }

    // 仅在交换应用和等待新版启动期间防止退出打断回滚。
    private var isReplacingApplication = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isReplacingApplication ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(
        _ notification: Notification
    ) {
        updates.stop()
        cleanupSchedule?.stop()
        retentionTimer?.invalidate()
        retentionTimer = nil

        clipboardMonitor?.stop()
        clipboardMonitor = nil

        historyPanel?.hide()
        historyPanel = nil
        hotKeyManager?.stop()
        hotKeyManager = nil
        settingsWindowController?.close()
        settingsWindowController = nil
        historyManager = nil
        statusBarController = nil

    }

    /// 清空全部历史。`includingBackups` 为 true 时一并删除数据库备份。
    func clearHistory(includingBackups: Bool) {
        guard historyManager?.deleteAll() == true else {
            showClearFailure("无法清空历史，未删除数据库备份。请检查磁盘空间后重试。")
            return
        }
        clipboardMonitor?.cancelPendingImage()
        historyPanel?.clearUndoHistory()

        guard includingBackups else {
            // Deliberate clearing must not look like data loss on the next launch.
            if let folders = try? BackupIndex.folders(in: StoreBackup.backupsDirectory) {
                UserDefaults.standard.set(folders.map(\.lastPathComponent), forKey: BackupIndex.reminderKey)
            }
            return
        }

        do {
            try StoreBackup.deleteAllBackups()
        } catch {
            showClearFailure("历史已清空，但部分数据库备份未能删除。")
        }
    }

    private func showClearFailure(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.runModal()
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }
}

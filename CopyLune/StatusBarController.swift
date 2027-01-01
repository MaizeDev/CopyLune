//
//  StatusBarController.swift
//  CopyLune
//
//  Created by wheat on 8/6/26.
//

import AppKit

@MainActor
final class StatusBarController: NSObject {

    private let access: RecordingAccess
    private let statusItem: NSStatusItem
    private let contextMenu = NSMenu()
    private let aboutItem = NSMenuItem()
    private let updateMenuItem = NSMenuItem()
    private let pauseMenuItem = NSMenuItem()
    private let isRecordingPaused: () -> Bool
    private let onToggleRecordingPaused: () -> Void
    private let onTogglePanel: () -> Void
    private let onOpenSettings: (SettingsPage?) -> Void

    init(
        access: RecordingAccess,
        isRecordingPaused: @escaping () -> Bool,
        onToggleRecordingPaused: @escaping () -> Void,
        onTogglePanel: @escaping () -> Void,
        onOpenSettings: @escaping (SettingsPage?) -> Void
    ) {
        self.access = access
        self.statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength
        )
        self.isRecordingPaused = isRecordingPaused
        self.onToggleRecordingPaused = onToggleRecordingPaused
        self.onTogglePanel = onTogglePanel
        self.onOpenSettings = onOpenSettings

        super.init()

        configureStatusItem()
        configureContextMenu()
        refreshAppearance()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else {
            assertionFailure("无法创建菜单栏按钮")
            return
        }

        button.imageScaling = .scaleProportionallyDown

        button.target = self
        button.action = #selector(handleStatusItemClick(_:))

        button.sendAction(
            on: [
                .leftMouseUp,
                .rightMouseUp
            ]
        )
    }

    private func configureContextMenu() {
        pauseMenuItem.action = #selector(toggleRecordingPaused)
        pauseMenuItem.target = self

        let settingsItem = NSMenuItem(
            title: "偏好设置…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )

        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self

        let quitItem = NSMenuItem(
            title: "退出贴月 CopyLune",
            action: #selector(quitApplication),
            keyEquivalent: "q"
        )

        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self

        aboutItem.title = "关于贴月 CopyLune"
        aboutItem.action = #selector(openAbout)
        aboutItem.target = self
        contextMenu.addItem(aboutItem)
        contextMenu.addItem(.separator())
        contextMenu.addItem(pauseMenuItem)
        contextMenu.addItem(.separator())
        updateMenuItem.target = self
        updateMenuItem.action = #selector(openAbout)
        updateMenuItem.isHidden = true
        contextMenu.addItem(updateMenuItem)
        contextMenu.addItem(settingsItem)
        contextMenu.addItem(.separator())
        contextMenu.addItem(quitItem)
    }

    func setUpdateReminder(_ title: String?) {
        updateMenuItem.isHidden = title == nil
        updateMenuItem.title = title ?? ""
        statusItem.button?.title = title == nil ? "" : " ↑"
        statusItem.button?.imagePosition = title == nil ? .imageOnly : .imageLeading
        statusItem.button?.toolTip = title.map { $0 + " 右键点按查看" }
    }

    func applyAppIcon(_ icon: AppIcon) {
        guard let image = icon.image else { return }
        NSApp.applicationIconImage = image
        aboutItem.image = image.copy() as? NSImage
        aboutItem.image?.size = NSSize(width: 20, height: 20)
    }

    @objc private func openAbout() { onOpenSettings(.about) }

    /// 重新读取系统策略，让菜单、图标和辅助功能说明使用同一记录状态。
    func refreshAppearance() {
        access.refresh()
        let status = access.recordingStatus(paused: isRecordingPaused())
        let isPaused = !status.isRecording

        pauseMenuItem.title = status.menuTitle

        guard let button = statusItem.button else {
            return
        }

        let description = status.accessibilityLabel
        button.image = AppIcon.menuImage(paused: isPaused) ?? NSImage(
            systemSymbolName: isPaused ? "pause.circle" : "doc.on.clipboard",
            accessibilityDescription: description
        )
        button.setAccessibilityLabel(description)
    }

    @objc
    private func handleStatusItemClick(
        _ sender: NSStatusBarButton
    ) {
        guard let event = NSApp.currentEvent else {
            return
        }

        switch event.type {
        case .rightMouseUp:
            showContextMenu()

        case .leftMouseUp:
            handleLeftClick()

        default:
            break
        }
    }

    private func handleLeftClick() {
        onTogglePanel()
    }

    private func showContextMenu() {
        refreshAppearance()

        guard let button = statusItem.button else {
            return
        }

        // 让 AppKit 以“菜单栏图标菜单”的原生方式展示菜单。
        // 用 popUp(in:) 手工弹出时，macOS 27 会给菜单加一个多余的
        // 折叠/滚动箭头，看起来像多了一个折叠面板。
        statusItem.menu = contextMenu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc
    private func toggleRecordingPaused() {
        // The policy may change while the menu is open. A denied read needs system
        // settings, not a change to the user's independent pause preference.
        access.refresh()
        guard !access.recordingStatus(paused: isRecordingPaused()).opensPrivacySettings else {
            onOpenSettings(.privacy)
            return
        }
        onToggleRecordingPaused()
        refreshAppearance()
    }

    @objc
    private func openSettings() {
        onOpenSettings(nil)
    }

    @objc
    private func quitApplication() {
        NSApp.terminate(nil)
    }
}

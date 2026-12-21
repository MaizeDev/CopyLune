//
//  SettingsView.swift
//  CopyLune
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {

    @Bindable var preferences: AppPreferences

    /// 清空全部历史。参数表示是否同时删除数据库备份。
    let onClearHistory: (_ includeBackups: Bool) -> Void

    private var historyRows: [HistoryRow] { cleanup?.manager.store.rows ?? [] }

    var updates = SoftwareUpdateChecker()

    @State
    private var launchAtLogin = LaunchAtLoginManager()

    @State
    private var isShowingClearConfirmation = false

    /// 打开清空确认时记录的数据库备份数量。
    @State
    private var backupCountForClear = 0

    @State
    private var applicationPickerError: String?

    /// 用户选了一个更小的上限，但会导致记录被删除，等待用户确认。
    @State
    private var pendingHistoryLimit: Int?

    @State
    private var pendingDeletionCount = 0

    /// 用户选了一个会立即删除旧记录的保留天数，等待用户确认。
    @State
    private var pendingRetentionDays: Int?

    @State
    private var pendingRetentionDeletionCount = 0

    var cleanup: InvalidCleanup?
    var access: RecordingAccess?
    @Bindable var navigation = SettingsNavigation()

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $navigation.page)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(navigation.page.rawValue)
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 22).padding(.top, 19)
                Form {
                    switch navigation.page {
                    case .general: generalSettings
                    case .theme: themeSettings
                    case .shortcuts: ShortcutSettingsView()
                    case .history: historySettings
                    case .cleanup: cleanupSettings
                    case .files: fileSettings
                    case .privacy: privacySettings
                    case .about: AboutSettingsView(updates: updates, appIcon: preferences.appIcon)
                    }
                }
                .id(navigation.page)
                .formStyle(.grouped)
                .toggleStyle(.switch)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(minWidth: 720, idealWidth: 800, minHeight: 480, idealHeight: 580)
        .alert(
            "清空全部剪贴板历史？",
            isPresented: $isShowingClearConfirmation
        ) {
            Button("取消", role: .cancel) {}

            if backupCountForClear > 0 {
                Button("清空历史") {
                    onClearHistory(false)
                }
                Button(
                    "清空并删除 \(backupCountForClear) 份备份",
                    role: .destructive
                ) {
                    onClearHistory(true)
                }
            } else {
                Button("清空", role: .destructive) {
                    onClearHistory(false)
                }
            }
        } message: {
            if backupCountForClear > 0 {
                Text(
                    "这会删除包括固定和收藏记录在内的全部内容，而且无法撤销。另外还有 \(backupCountForClear) 份数据库备份可能保留旧内容，建议一并删除。"
                )
            } else {
                Text("这会删除包括固定和收藏记录在内的全部内容，而且无法撤销。")
            }
        }
        .alert(
            "调低保留条数？",
            isPresented: pendingHistoryLimitBinding
        ) {
            Button("取消", role: .cancel) {
                pendingHistoryLimit = nil
            }
            Button("删除 \(pendingDeletionCount) 条", role: .destructive) {
                if let pendingHistoryLimit {
                    preferences.maximumHistoryCount = pendingHistoryLimit
                }

                pendingHistoryLimit = nil
            }
        } message: {
            Text(
                "调整后会立即删除最旧的 \(pendingDeletionCount) 条记录，而且无法撤销。固定和收藏的记录不受影响。"
            )
        }
        .alert(
            "自动删除旧记录？",
            isPresented: pendingRetentionBinding
        ) {
            Button("取消", role: .cancel) {
                pendingRetentionDays = nil
            }
            Button(
                "删除 \(pendingRetentionDeletionCount) 条",
                role: .destructive
            ) {
                if let pendingRetentionDays {
                    preferences.historyRetentionDays = pendingRetentionDays
                }

                pendingRetentionDays = nil
            }
        } message: {
            Text(
                "现有 \(pendingRetentionDeletionCount) 条普通记录已经超过期限，设置后会立即删除，而且无法撤销。固定和收藏的记录不受影响。"
            )
        }
        .alert(
            "无法添加应用",
            isPresented: applicationPickerErrorBinding
        ) {
            Button("好") {
                applicationPickerError = nil
            }
        } message: {
            Text(applicationPickerError ?? "请选择一个有效的 macOS 应用。")
        }
        .alert(
            "无法修改登录启动",
            isPresented: launchAtLoginErrorBinding
        ) {
            Button("好") {
                launchAtLogin.clearError()
            }
        } message: {
            Text(launchAtLogin.errorMessage ?? "请稍后再试。")
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            launchAtLogin.refresh()
        }
    }

    @ViewBuilder private var generalSettings: some View {
        Section("启动") {
            Toggle("登录 Mac 时自动启动", isOn: launchAtLoginBinding)

            if launchAtLogin.requiresApproval {

                HStack {
                    Text("需要在系统设置中允许")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("打开系统设置") {
                        launchAtLogin.openSystemSettings()
                    }
                }
            }
        }

        Section {
            Picker("默认复制方式", selection: $preferences.defaultCopyMode) {
                ForEach(ClipboardCopyMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Toggle("成功拖出后关闭面板", isOn: $preferences.closePanelAfterDrag)
        } header: { Text("复制与拖放") } footer: {
            Text("按 Enter、双击或拖出时使用此方式。图片和文件始终按原样复制。")
        }

        AppIconPicker(selection: $preferences.appIcon)

        Section {
            Picker("预览区", selection: $preferences.previewMode) {
                ForEach(PanelPreviewMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
        } header: { Text("浏览") } footer: {
            Text("自动模式下，单击记录或按方向键展开预览。右键菜单可临时显示或隐藏预览。")
        }
        Section {
            Toggle(isOn: $preferences.nativeMultiSelect) {
                Text("快捷键与右键多选")
                Text("按住 ⌘ 点选，按住 Shift 连选，或右键选择“多选”。列表中可用 ⇧↑ / ⇧↓ 扩选，⌘A 全选。")
            }
        } header: { Text("记录多选") } footer: {
            Text("多选时单击记录切换选中状态，按 Delete 删除，Esc 退出。")
        }
    }

    @ViewBuilder private var themeSettings: some View {
        Section {
            Picker("预览布局", selection: $preferences.previewLayout) {
                ForEach(PreviewLayout.allCases, id: \.self) { layout in
                    Text(layout.title).tag(layout)
                }
            }.pickerStyle(.segmented)
        } header: { Text("阅读方式") } footer: {
            Text(preferences.previewLayout == .card
                 ? "只有内容放在卡片内，来源和时间显示在卡片下方。"
                 : "整个预览栏使用同一底色，来源和时间移到标题下方。")
        }

        Section("面板外观") {
            Picker("配色", selection: $preferences.panelPalette) {
                ForEach(PanelPalette.allCases, id: \.self) { palette in
                    Text(palette.title).tag(palette)
                }
            }.pickerStyle(.segmented)
            Toggle(isOn: $preferences.useGlass) {
                Text("液态玻璃")
                Text("随系统切换深浅色。macOS 26 之前使用系统材质，减少透明度时使用实色。")
            }
        }

        Section("界面细节") {
            Toggle("精简记录摘要", isOn: $preferences.conciseRows)
            Toggle("轻量分类栏", isOn: $preferences.lightFilters)
            Toggle("轻量预览操作栏", isOn: $preferences.lightActions)
        }
    }

    @ViewBuilder private var fileSettings: some View {
        Section("图片") {
            Toggle(isOn: $preferences.showImagePaths) {
                Text("显示图片原路径")
                Text("关闭后隐藏路径和相关操作，已记录的路径仍会保留。")
            }
        }
        Section {
            Toggle(isOn: $preferences.keepFileCopies) {
                Text("复制小文件时保存副本")
                Text("原件移走或删除后，可再次复制已保存的文件。图片记录本身已包含图像。")
            }
        } header: { Text("文件") } footer: {
            Text("每次仅尝试前 32 项，合计最多 5 MiB。限本地普通文件，跳过文件夹、符号链接和 iCloud 项目。副本以明文保存在本机，关闭后已有副本仍会保留。")
        }
        Section {
            DisclosureGroup("高级截图选项") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("关联已保存的截图")
                    Text("截图工具同时存盘和复制图片时，可选择保存目录，方便在访达中找到原图。仅复制图片时可留空。只匹配顶层内容唯一的文件，不改变保存位置。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        if let folder = preferences.screenshotFolder {
                            Text(folder.path).lineLimit(1).truncationMode(.middle).help(folder.path)
                            Spacer()
                            Button("取消关联") { preferences.screenshotFolder = nil }.fixedSize()
                        } else {
                            Text("未关联").foregroundStyle(.secondary)
                            Spacer()
                        }
                        Button(preferences.screenshotFolder == nil ? "选择…" : "更换…") { chooseScreenshotFolder() }
                            .fixedSize()
                    }
                    if let folder = preferences.screenshotFolder {
                        FolderAccessHint(folder: folder)
                    }
                }.padding(.vertical, 4)
                Toggle(isOn: $preferences.inferPanelScreenshots) {
                    Text("识别本应用的截图")
                    Text("截图工具未声明来源时，尝试把面板截图归入本应用。仅影响来源 App 分类。")
                }
            }
        }
    }

    private func chooseScreenshotFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择截图工具的保存目录"
        panel.prompt = "关联"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = preferences.screenshotFolder
        if panel.runModal() == .OK, let url = panel.url { preferences.screenshotFolder = url }
    }

    @ViewBuilder private var historySettings: some View {
        Section {
            Picker("最多保留普通记录", selection: historyLimitBinding) {
                ForEach(AppPreferences.historyCountOptions, id: \.self) { count in
                    Text("\(count) 条").tag(count)
                }
            }
            Picker("自动删除旧记录", selection: retentionBinding) {
                ForEach(AppPreferences.retentionDayOptions, id: \.self) { days in
                    Text(retentionTitle(days)).tag(days)
                }
            }
        } header: { Text("保留策略") } footer: {
            Text("超过条数会自动删除最旧的普通记录。固定和收藏的记录不计入上限，也不会被自动清理。历史记录以明文保存在这台 Mac 上。")
        }
        if let cleanup {
            HistoryStorageSettings(manager: cleanup.manager)
        }
    }

    @ViewBuilder private var cleanupSettings: some View {
        if let cleanup, cleanup.available {
            CleanupSettings(cleanup: cleanup)
            AutomatedCleanupSettings(cleanup: cleanup)
        } else {
            Text("历史数据库未成功加载，无法清理。")
        }
        Section("清空全部历史") {
            LabeledContent("包括固定和收藏的记录") {
                Button("清空全部历史…", role: .destructive) {
                    backupCountForClear = StoreBackup.backupCount()
                    isShowingClearConfirmation = true
                }.disabled(cleanup?.available != true || cleanup?.deleting == true)
            }
        }
    }

    @ViewBuilder private var privacySettings: some View {
        if let access { RecordingSettings(access: access, paused: preferences.isRecordingPaused) }
        Section("自动保护") {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 5) {
                    Text("过滤敏感和临时内容")
                        .fontWeight(.medium)
                    Text(
                        "跳过已知密码管理器和标记为机密、自动生成或临时的内容。普通文本中的密码可能无法识别。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Label("已开启", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
        }

        Section("忽略的应用") {
            Text("从下列应用复制的任何内容都不会进入历史记录。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if preferences.ignoredApplications.isEmpty {
                ContentUnavailableView(
                    "没有忽略的应用",
                    systemImage: "app.dashed",
                    description: Text("需要时可以把密码管理器或其他应用添加到这里。")
                )
                .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                ForEach(preferences.ignoredApplications) { application in
                    ignoredApplicationRow(application)
                }
            }

            HStack {
                Button("添加应用…") {
                    chooseApplicationToIgnore()
                }
                Spacer()
            }
        }
    }

    // MARK: - History limit

    /// 选择器的绑定。调低上限会立即删除记录，所以先确认；
    /// 不会删除任何记录的修改（调高，或当前记录没那么多）直接生效。
    private var historyLimitBinding: Binding<Int> {
        Binding(
            get: { preferences.maximumHistoryCount },
            set: { requestHistoryLimitChange(to: $0) }
        )
    }

    private func requestHistoryLimitChange(to newLimit: Int) {
        guard newLimit != preferences.maximumHistoryCount else {
            return
        }

        let deletionCount = HistoryRetention.excess(total: HistoryRetention.ordinaryCount(historyRows), limit: newLimit)

        guard deletionCount > 0 else {
            preferences.maximumHistoryCount = newLimit
            return
        }

        pendingDeletionCount = deletionCount
        pendingHistoryLimit = newLimit
    }

    private var pendingHistoryLimitBinding: Binding<Bool> {
        Binding(
            get: { pendingHistoryLimit != nil },
            set: { isPresented in
                if !isPresented {
                    pendingHistoryLimit = nil
                }
            }
        )
    }

    // MARK: - Retention

    private func retentionTitle(_ days: Int) -> String {
        days == 0 ? "永不" : "\(days) 天后"
    }

    private var retentionBinding: Binding<Int> {
        Binding(
            get: { preferences.historyRetentionDays },
            set: { requestRetentionChange(to: $0) }
        )
    }

    /// 选择自动删除天数。如果现有记录里已经有超期的，设置后会立即删除，所以先确认。
    private func requestRetentionChange(to days: Int) {
        guard days != preferences.historyRetentionDays else {
            return
        }

        let deletionCount = HistoryRetention.expiredCount(historyRows, days: days)

        guard deletionCount > 0 else {
            preferences.historyRetentionDays = days
            return
        }

        pendingRetentionDeletionCount = deletionCount
        pendingRetentionDays = days
    }

    private var pendingRetentionBinding: Binding<Bool> {
        Binding(
            get: { pendingRetentionDays != nil },
            set: { isPresented in
                if !isPresented {
                    pendingRetentionDays = nil
                }
            }
        )
    }

    // MARK: - Bindings

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin.isRequested },
            set: { launchAtLogin.setEnabled($0) }
        )
    }

    private var applicationPickerErrorBinding: Binding<Bool> {
        Binding(
            get: { applicationPickerError != nil },
            set: { isPresented in
                if !isPresented {
                    applicationPickerError = nil
                }
            }
        )
    }

    private var launchAtLoginErrorBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    launchAtLogin.clearError()
                }
            }
        )
    }

    private func ignoredApplicationRow(
        _ application: IgnoredApplication
    ) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: application.path))
                .resizable()
                .scaledToFit()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(application.name)
                Text(application.bundleIdentifier)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("不再忽略这个应用", systemImage: "minus.circle") {
                preferences.removeIgnoredApplication(application)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("不再忽略这个应用")
        }
    }

    private func chooseApplicationToIgnore() {
        let panel = NSOpenPanel()
        panel.title = "选择要忽略的应用"
        panel.prompt = "忽略"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK,
              let applicationURL = panel.url else {
            return
        }

        guard let bundle = Bundle(url: applicationURL),
              let bundleIdentifier = bundle.bundleIdentifier else {
            applicationPickerError = "无法读取这个应用的识别信息。"
            return
        }

        let name = bundle.object(
            forInfoDictionaryKey: "CFBundleDisplayName"
        ) as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? applicationURL.deletingPathExtension().lastPathComponent

        preferences.addIgnoredApplication(
            IgnoredApplication(
                name: name,
                bundleIdentifier: bundleIdentifier,
                path: applicationURL.path
            )
        )
    }
}

private struct FolderAccessHint: View {
    let folder: URL
    @State private var inaccessible = false
    @State private var refresh = 0

    var body: some View {
        Group {
            if inaccessible {
                Label("无法访问此本地文件夹，请重新选择。", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            } else { Color.clear.frame(height: 0) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
        .task(id: "\(folder.path):\(refresh)") {
            let readable = await Task.detached(priority: .utility) { [folder] in
                let info = try? folder.resourceValues(forKeys: [.volumeIsLocalKey, .isDirectoryKey])
                return info?.volumeIsLocal == true && info?.isDirectory == true && access(folder.path, R_OK | X_OK) == 0
            }.value
            if !Task.isCancelled { inaccessible = !readable }
        }
    }
}

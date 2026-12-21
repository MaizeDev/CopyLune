//
//  AppPreferences.swift
//  CopyLune
//

import Foundation
import Observation

struct IgnoredApplication: Codable, Hashable, Identifiable {
    let name: String
    let bundleIdentifier: String
    let path: String

    var id: String {
        bundleIdentifier
    }
}

enum PreviewLayout: String, CaseIterable {
    case card, column
    var title: String { self == .card ? "统一预览卡" : "整栏阅读" }
}

enum PanelPalette: String, CaseIterable {
    case system, moonlight
    var title: String { self == .system ? "跟随系统" : "月光蓝 · 石墨灰" }
}

enum PanelPreviewMode: String, CaseIterable {
    case automatic = "自动展开"
    case always = "始终显示"
    case never = "始终隐藏"
}

@Observable
@MainActor
final class AppPreferences {

    static let historyCountOptions = HistoryRetention.countOptions

    /// 自动删除旧记录的天数选项。0 表示永不自动删除。
    static let retentionDayOptions = [0, 1, 7, 30, 90]

    private enum Key {
        static let maximumHistoryCount = "maximumHistoryCount"
        static let ignoredApplications = "ignoredApplications"
        static let defaultCopyMode = "defaultCopyMode"
        static let historyRetentionDays = "historyRetentionDays"
        static let inferPanelScreenshots = "inferPanelScreenshots"
        static let closePanelAfterDrag = "closePanelAfterDrag"
    }

    private static let defaultHistoryCount = 1_000

    @ObservationIgnored var onAppIconChange: ((AppIcon) -> Void)?

    var appIcon: AppIcon {
        didSet {
            guard oldValue != appIcon else { return }
            defaults.set(appIcon.rawValue, forKey: "appIcon")
            onAppIconChange?(appIcon)
        }
    }

    var previewLayout: PreviewLayout {
        didSet { defaults.set(previewLayout.rawValue, forKey: "previewLayout") }
    }

    var panelPalette: PanelPalette {
        didSet { defaults.set(panelPalette.rawValue, forKey: "panelPalette") }
    }

    var conciseRows: Bool {
        didSet { defaults.set(conciseRows, forKey: "conciseRows") }
    }

    var lightFilters: Bool {
        didSet { defaults.set(lightFilters, forKey: "lightFilters") }
    }

    var lightActions: Bool {
        didSet { defaults.set(lightActions, forKey: "lightActions") }
    }

    var useGlass: Bool {
        didSet { defaults.set(useGlass, forKey: "useGlass") }
    }

    var previewMode: PanelPreviewMode {
        didSet { defaults.set(previewMode.rawValue, forKey: "previewMode") }
    }

    var nativeMultiSelect: Bool {
        didSet { defaults.set(nativeMultiSelect, forKey: "nativeMultiSelect") }
    }

    var screenshotFolder: URL? {
        didSet { defaults.set(screenshotFolder?.path, forKey: "screenshotFolder") }
    }
    var showImagePaths: Bool {
        didSet { defaults.set(showImagePaths, forKey: "showImagePaths") }
    }
    var keepFileCopies: Bool {
        didSet { defaults.set(keepFileCopies, forKey: "keepFileCopies") }
    }

    var inferPanelScreenshots: Bool {
        didSet { defaults.set(inferPanelScreenshots, forKey: Key.inferPanelScreenshots) }
    }

    var closePanelAfterDrag: Bool {
        didSet {
            guard oldValue != closePanelAfterDrag else {
                return
            }

            defaults.set(closePanelAfterDrag, forKey: Key.closePanelAfterDrag)
        }
    }

    var defaultCopyMode: ClipboardCopyMode {
        didSet {
            guard oldValue != defaultCopyMode else {
                return
            }

            defaults.set(defaultCopyMode.rawValue, forKey: Key.defaultCopyMode)
        }
    }

    private var applyingImport = false

    func saveImportLimit(_ limit: Int) -> Bool {
        guard Self.historyCountOptions.contains(limit) else { return false }
        applyingImport = true
        defer { applyingImport = false }
        maximumHistoryCount = limit
        return defaults.synchronize() && defaults.integer(forKey: Key.maximumHistoryCount) == limit
    }

    var maximumHistoryCount: Int {
        didSet {
            guard oldValue != maximumHistoryCount else {
                return
            }

            defaults.set(maximumHistoryCount, forKey: Key.maximumHistoryCount)
            if !applyingImport { onMaximumHistoryCountChange?() }
        }
    }

    /// 超过这么多天的普通记录会被自动删除。0 表示永不删除（默认）。
    var historyRetentionDays: Int {
        didSet {
            guard oldValue != historyRetentionDays else {
                return
            }

            defaults.set(
                historyRetentionDays,
                forKey: Key.historyRetentionDays
            )
            onHistoryRetentionDaysChange?()
        }
    }

    /// 是否暂停记录。只在本次运行期间有效，重新启动后恢复记录，
    /// 避免忘记恢复而一直漏记。
    var isRecordingPaused = false

    private(set) var ignoredApplications: [IgnoredApplication] {
        didSet {
            saveIgnoredApplications()
        }
    }

    @ObservationIgnored
    var onMaximumHistoryCountChange: (() -> Void)?

    @ObservationIgnored
    var onHistoryRetentionDaysChange: (() -> Void)?

    @ObservationIgnored
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appIcon = defaults.string(forKey: "appIcon").flatMap(AppIcon.init(rawValue:)) ?? .luneBlue
        previewLayout = defaults.string(forKey: "previewLayout").flatMap(PreviewLayout.init) ?? .card
        panelPalette = defaults.string(forKey: "panelPalette").flatMap(PanelPalette.init) ?? .moonlight
        conciseRows = defaults.object(forKey: "conciseRows") as? Bool ?? true
        lightFilters = defaults.object(forKey: "lightFilters") as? Bool ?? true
        lightActions = defaults.object(forKey: "lightActions") as? Bool ?? true
        useGlass = defaults.object(forKey: "useGlass") as? Bool ?? true
        nativeMultiSelect = defaults.object(forKey: "nativeMultiSelect") as? Bool ?? true
        previewMode = defaults.string(forKey: "previewMode").flatMap(PanelPreviewMode.init) ?? .automatic
        screenshotFolder = defaults.string(forKey: "screenshotFolder").map { URL(fileURLWithPath: $0) }
        showImagePaths = defaults.object(forKey: "showImagePaths") as? Bool ?? true
        keepFileCopies = defaults.bool(forKey: "keepFileCopies")
        inferPanelScreenshots = defaults.object(forKey: Key.inferPanelScreenshots) as? Bool ?? true

        closePanelAfterDrag = defaults.object(forKey: Key.closePanelAfterDrag) == nil
            ? true
            : defaults.bool(forKey: Key.closePanelAfterDrag)

        defaultCopyMode = ClipboardCopyMode(
            rawValue: defaults.string(forKey: Key.defaultCopyMode) ?? ""
        ) ?? .original

        let storedHistoryCount = defaults.integer(
            forKey: Key.maximumHistoryCount
        )
        maximumHistoryCount = Self.historyCountOptions.contains(
            storedHistoryCount
        ) ? storedHistoryCount : Self.defaultHistoryCount

        let storedRetentionDays = defaults.integer(
            forKey: Key.historyRetentionDays
        )
        historyRetentionDays = Self.retentionDayOptions.contains(
            storedRetentionDays
        ) ? storedRetentionDays : 0

        if let data = defaults.data(forKey: Key.ignoredApplications),
           let applications = try? JSONDecoder().decode(
               [IgnoredApplication].self,
               from: data
           ) {
            ignoredApplications = applications
        } else {
            ignoredApplications = []
        }

    }

    func addIgnoredApplication(_ application: IgnoredApplication) {
        guard !ignoredApplications.contains(
            where: { $0.bundleIdentifier == application.bundleIdentifier }
        ) else {
            return
        }

        ignoredApplications.append(application)
        ignoredApplications.sort {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func removeIgnoredApplication(_ application: IgnoredApplication) {
        ignoredApplications.removeAll { item in
            item.bundleIdentifier == application.bundleIdentifier
        }
    }

    func shouldIgnore(sourceBundleID: String) -> Bool {
        ignoredApplications.contains { application in
            application.bundleIdentifier == sourceBundleID
        }
    }

    private func saveIgnoredApplications() {
        guard let data = try? JSONEncoder().encode(ignoredApplications) else {
            return
        }

        defaults.set(data, forKey: Key.ignoredApplications)
    }
}

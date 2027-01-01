import AppKit
import Observation

@MainActor @Observable
final class RecordingAccess {
    enum State: String { case firstLaunch, deferred, started }
    enum Status: Equatable {
        case notStarted, paused, blocked, recording

        var title: String {
            switch self {
            case .notStarted: "尚未开始"
            case .paused: "已暂停，下次启动恢复"
            case .blocked: "系统已阻止后台记录"
            case .recording: "记录已开启"
            }
        }

        var menuTitle: String {
            switch self {
            case .notStarted: "开始记录…"
            case .paused: "恢复记录"
            case .blocked: "允许剪贴板访问…"
            case .recording: "暂停记录"
            }
        }

        var accessibilityLabel: String {
            switch self {
            case .notStarted: "贴月 CopyLune（尚未开始记录）"
            case .paused: "贴月 CopyLune（已暂停记录）"
            case .blocked: "贴月 CopyLune（系统已阻止记录）"
            case .recording: "贴月 CopyLune（正在记录）"
            }
        }

        var isRecording: Bool { self == .recording }
        var opensPrivacySettings: Bool { self == .notStarted || self == .blocked }
    }

    private static let key = "recordingOnboarding.v1"
    private let defaults: UserDefaults
    private let policyProvider: () -> NSPasteboard.AccessBehavior
    private(set) var state: State
    private(set) var policy: NSPasteboard.AccessBehavior = .default
    @ObservationIgnored var onStart: () -> Void = {}

    /// Called before opening the store or writing its schema version, including on an empty upgrade.
    static func bootstrap(defaults: UserDefaults, storeExists: Bool, allowVersionMarker: Bool = true) {
        guard defaults.object(forKey: key) == nil else { return }
        let upgrading = storeExists || (allowVersionMarker && defaults.object(forKey: "storeSchemaVersion") != nil)
        defaults.set((upgrading ? State.started : .firstLaunch).rawValue, forKey: key)
    }

    init(
        defaults: UserDefaults,
        policyProvider: @escaping () -> NSPasteboard.AccessBehavior = { NSPasteboard.general.accessBehavior }
    ) {
        self.defaults = defaults
        self.policyProvider = policyProvider
        state = State(rawValue: defaults.string(forKey: Self.key) ?? "") ?? .firstLaunch
    }

    func deferStart() {
        guard state == .firstLaunch else { return }
        state = .deferred
        defaults.set(state.rawValue, forKey: Self.key)
    }

    func start() {
        guard state != .started else { return }
        state = .started
        defaults.set(state.rawValue, forKey: Self.key)
        onStart()
    }

    func refresh(_ behavior: NSPasteboard.AccessBehavior? = nil) {
        policy = behavior ?? policyProvider()
    }

    var policyTitle: String {
        switch policy {
        case .default: "系统默认"
        case .ask: "访问时询问"
        case .alwaysAllow: "始终允许"
        case .alwaysDeny: "始终拒绝"
        @unknown default: "未知"
        }
    }

    func status(paused: Bool) -> String {
        recordingStatus(paused: paused).title
    }

    func recordingStatus(paused: Bool) -> Status {
        if state != .started { return .notStarted }
        // Restoring system access must not silently change the user's pause preference.
        if policy == .alwaysDeny { return .blocked }
        return paused ? .paused : .recording
    }
}

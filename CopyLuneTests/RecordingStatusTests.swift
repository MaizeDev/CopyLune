import AppKit
import XCTest
@testable import CopyLune

@MainActor
final class RecordingStatusTests: XCTestCase {
    // This regression uses only the pre-existing API, so it can also run against
    // the old implementation without the other tests in this file.
    func testSystemDenialIsExplainedEvenWhenManuallyPaused() throws {
        let suite = "CopyLune.RecordingStatusTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RecordingAccess(defaults: defaults)
        access.start()
        access.refresh(.alwaysDeny)

        XCTAssertEqual(access.status(paused: true), "系统已阻止后台记录")
        XCTAssertEqual(access.status(paused: false), "系统已阻止后台记录")
    }

    func testNotStartedStatusKeepsStartActionAcrossPolicies() throws {
        let suite = "CopyLune.RecordingStatusTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RecordingAccess(defaults: defaults, policyProvider: { .alwaysDeny })
        let policies: [NSPasteboard.AccessBehavior] = [.default, .ask, .alwaysAllow, .alwaysDeny]

        for deferred in [false, true] {
            if deferred { access.deferStart() }
            for policy in policies {
                access.refresh(policy)
                for paused in [false, true] {
                    let status = access.recordingStatus(paused: paused)
                    XCTAssertEqual(status, .notStarted)
                    XCTAssertEqual(status.menuTitle, "开始记录…")
                    XCTAssertEqual(status.accessibilityLabel, "贴月 CopyLune（尚未开始记录）")
                    XCTAssertFalse(status.isRecording)
                    XCTAssertTrue(status.opensPrivacySettings)
                }
            }
        }
    }

    func testSystemDenialUsesPermissionActionAndNonRecordingAppearance() throws {
        let suite = "CopyLune.RecordingStatusTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RecordingAccess(defaults: defaults, policyProvider: { .alwaysDeny })
        access.start()
        access.refresh()

        for paused in [false, true] {
            let status = access.recordingStatus(paused: paused)
            XCTAssertEqual(status, .blocked)
            XCTAssertEqual(status.menuTitle, "允许剪贴板访问…")
            XCTAssertEqual(status.accessibilityLabel, "贴月 CopyLune（系统已阻止记录）")
            XCTAssertFalse(status.isRecording)
            XCTAssertTrue(status.opensPrivacySettings)
        }
    }

    func testPermittedPoliciesUseIndependentPauseAndResumeActions() throws {
        let suite = "CopyLune.RecordingStatusTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RecordingAccess(defaults: defaults, policyProvider: { .alwaysAllow })
        access.start()
        let policies: [NSPasteboard.AccessBehavior] = [.default, .ask, .alwaysAllow]

        for policy in policies {
            access.refresh(policy)
            let recording = access.recordingStatus(paused: false)
            XCTAssertEqual(recording, .recording)
            XCTAssertEqual(recording.menuTitle, "暂停记录")
            XCTAssertEqual(recording.accessibilityLabel, "贴月 CopyLune（正在记录）")
            XCTAssertTrue(recording.isRecording)
            XCTAssertFalse(recording.opensPrivacySettings)

            let paused = access.recordingStatus(paused: true)
            XCTAssertEqual(paused, .paused)
            XCTAssertEqual(paused.menuTitle, "恢复记录")
            XCTAssertEqual(paused.accessibilityLabel, "贴月 CopyLune（已暂停记录）")
            XCTAssertFalse(paused.isRecording)
            XCTAssertFalse(paused.opensPrivacySettings)
        }
    }

    func testRefreshingPolicyPreservesManualPauseAfterAccessReturns() throws {
        let suite = "CopyLune.RecordingStatusTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var policy = NSPasteboard.AccessBehavior.alwaysAllow
        var reads = 0
        let access = RecordingAccess(defaults: defaults, policyProvider: {
            reads += 1
            return policy
        })
        access.start()
        access.refresh()
        XCTAssertEqual(access.recordingStatus(paused: true), .paused)

        policy = .alwaysDeny
        access.refresh()
        XCTAssertEqual(access.recordingStatus(paused: true), .blocked)
        XCTAssertEqual(access.recordingStatus(paused: false), .blocked)

        policy = .alwaysAllow
        access.refresh()
        XCTAssertEqual(access.recordingStatus(paused: true), .paused)
        XCTAssertEqual(access.recordingStatus(paused: false), .recording)
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(access.state, .started)
    }
}

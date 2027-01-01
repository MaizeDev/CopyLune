import SwiftData
import XCTest
@testable import CopyLune

@MainActor
final class RestorePinConflictTests: XCTestCase {
    private func withDeletedPins(_ body: (HistoryManager, [HistoryItemSnapshot], UUID, UUID) throws -> Void) throws {
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let old = Date.now.addingTimeInterval(-3 * 86_400)
        let items: [HistoryItem] = (0..<4).map { index in
            let timestamp: Date = index < 2 ? old : .now
            let pinnedAt: Date? = index < 3 ? old.addingTimeInterval(Double(index)) : nil
            return HistoryItem(contentData: Data("pin \(index)".utf8), contentType: .text,
                               timestamp: timestamp, isPinned: index < 3, pinnedAt: pinnedAt)
        }
        for item in items { db.mainContext.insert(item) }
        try db.mainContext.save()
        let manager = HistoryManager(modelContainer: db, retentionDays: { 1 })
        let targets = Set(items.prefix(2).map(\.id))
        guard case .confirm(let prompt) = manager.deleteSelection(targets),
              case .deleted(let snapshots) = manager.deleteSelection(targets, confirmed: prompt) else { return XCTFail() }
        try body(manager, snapshots, items[2].id, items[3].id)
        withExtendedLifetime(db) {}
    }

    func testPinOverflowRejectsWholeUndoInEitherOrderAndCanRetry() throws {
        for reversed in [false, true] {
            try withDeletedPins { manager, deleted, survivingPin, newPin in
                let snapshots = reversed ? Array(deleted.reversed()) : deleted
                manager.setPinned(true, id: newPin)
                let before = manager.store.rows
                XCTAssertFalse(manager.restore(snapshots: snapshots))
                manager.cleanupIfNeeded()
                XCTAssertEqual(Set(manager.store.rows.map(\.id)), Set(before.map(\.id)))
                XCTAssertEqual(Set(manager.store.rows.filter(\.isPinned).map(\.id)), [survivingPin, newPin])
                XCTAssertTrue(manager.store.reload())
                XCTAssertEqual(manager.store.rows.count, 2)

                manager.setPinned(false, id: newPin)
                XCTAssertTrue(manager.restore(snapshots: snapshots))
                manager.cleanupIfNeeded()
                XCTAssertEqual(manager.store.rows.count, 4)
                XCTAssertEqual(Set(manager.store.rows.filter(\.isPinned).map(\.contentHash)),
                               Set(deleted.map(\.contentHash) + [try XCTUnwrap(before.first { $0.id == survivingPin }).contentHash]))
            }
        }
    }

    func testNonConflictingBatchAndRepeatedRestoreKeepAllProtection() throws {
        try withDeletedPins { manager, snapshots, survivingPin, _ in
            XCTAssertTrue(manager.restore(snapshots: snapshots))
            XCTAssertTrue(manager.restore(snapshots: Array(snapshots.reversed())))
            manager.cleanupIfNeeded()
            XCTAssertEqual(manager.store.rows.count, 4)
            XCTAssertEqual(Set(manager.store.rows.filter(\.isPinned).map(\.id)),
                           Set(snapshots.map(\.id) + [survivingPin]))
        }
    }

    func testUndoMergesProtectionIntoNewCopyWithoutOverwritingItsTimestamp() throws {
        try withDeletedPins { manager, snapshots, survivingPin, _ in
            let snapshot = try XCTUnwrap(snapshots.first)
            let date = Date.now
            let capture = ClipboardCapture(contentData: snapshot.contentData, contentType: .text,
                sourceAppName: "New source", sourceBundleID: "test.new.source",
                contentHash: snapshot.contentHash, formatsData: nil, capturedAt: date)
            _ = manager.add(capture: capture)
            let copied = try XCTUnwrap(manager.store.rows.first { $0.contentHash == snapshot.contentHash })
            manager.setPinned(true, id: copied.id)
            XCTAssertTrue(manager.restore(snapshots: snapshots + [snapshot]))
            manager.cleanupIfNeeded()
            let restored = try XCTUnwrap(manager.store.rows.first { $0.contentHash == snapshot.contentHash })
            XCTAssertEqual(restored.id, copied.id)
            XCTAssertEqual(restored.timestamp, date)
            XCTAssertEqual(restored.sourceAppName, "New source")
            XCTAssertTrue(restored.isPinned)
            XCTAssertEqual(manager.store.rows.count, 4)
            XCTAssertEqual(manager.store.rows.filter(\.isPinned).count, 3)
            XCTAssertTrue(manager.store.rows.contains { $0.id == survivingPin && $0.isPinned })
        }
    }

    func testConflictKeepsUndoGroupAndExplainsHowToRetry() throws {
        try withDeletedPins { manager, snapshots, _, newPin in
            let panel = HistoryPanelViewState()
            panel.offerUndo(for: snapshots)
            manager.setPinned(true, id: newPin)
            let result = panel.restoreUndoGroup(using: { manager.restore(snapshots: $0) },
                failureMessage: { manager.restoreFailure?.localizedDescription ?? "Unexpected failure" })
            XCTAssertNil(result)
            XCTAssertEqual(manager.restoreFailure, .pins)
            XCTAssertEqual(panel.undoCount, 2)
            XCTAssertEqual(panel.noticeMessage, HistoryManager.RestoreFailure.pins.localizedDescription)
            manager.setPinned(false, id: newPin)
            let retried = panel.restoreUndoGroup(using: { manager.restore(snapshots: $0) },
                failureMessage: { XCTFail(); return "Unexpected failure" })
            XCTAssertEqual(retried?.map(\.id), snapshots.map(\.id))
            XCTAssertEqual(panel.undoCount, 0)
            XCTAssertNil(manager.restoreFailure)
            XCTAssertNil(panel.noticeMessage)
            XCTAssertEqual(manager.store.rows.filter(\.isPinned).count, 3)
        }
    }

    func testFailedSaveRollsBackWholeRestoreAndRetainsUndo() throws {
        try withDeletedPins { manager, snapshots, survivingPin, newPin in
            let panel = HistoryPanelViewState()
            panel.offerUndo(for: snapshots)
            var saves = 0
            let result = panel.restoreUndoGroup(using: { group in
                manager.restore(snapshots: group, save: { _ in
                    saves += 1
                    throw CocoaError(.fileWriteUnknown)
                })
            }, failureMessage: { manager.restoreFailure?.localizedDescription ?? "Unexpected failure" })
            XCTAssertNil(result)
            XCTAssertEqual(saves, 1)
            XCTAssertEqual(manager.restoreFailure, .save)
            XCTAssertEqual(panel.undoCount, 2)
            XCTAssertEqual(Set(manager.store.rows.map(\.id)), [survivingPin, newPin])
            XCTAssertTrue(manager.store.reload())
            XCTAssertEqual(Set(manager.store.rows.map(\.id)), [survivingPin, newPin])
            XCTAssertNotNil(panel.restoreUndoGroup(using: { manager.restore(snapshots: $0) },
                failureMessage: { XCTFail(); return "Unexpected failure" }))
            XCTAssertNil(panel.noticeMessage)
            XCTAssertEqual(manager.store.rows.count, 4)
        }
    }

    func testSuccessfulUndoDoesNotDismissANewerUnrelatedNotice() throws {
        try withDeletedPins { manager, snapshots, _, newPin in
            let panel = HistoryPanelViewState()
            panel.offerUndo(for: snapshots)
            manager.setPinned(true, id: newPin)
            XCTAssertNil(panel.restoreUndoGroup(using: { manager.restore(snapshots: $0) },
                failureMessage: { manager.restoreFailure!.localizedDescription }))
            manager.setPinned(false, id: newPin)
            panel.showNotice("An unrelated operation failed")
            XCTAssertNotNil(panel.restoreUndoGroup(using: { manager.restore(snapshots: $0) },
                failureMessage: { XCTFail(); return "Unexpected failure" }))
            XCTAssertEqual(panel.noticeMessage, "An unrelated operation failed")
        }
    }
}

import SwiftData
import XCTest
@testable import CopyLune

@MainActor
final class BatchDeleteTests: XCTestCase {
    private var db: ModelContainer!

    private func history(_ count: Int) throws -> HistoryManager {
        db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for index in 0..<count {
            db.mainContext.insert(HistoryItem(contentData: Data("record \(index)".utf8), contentType: .text))
        }
        try db.mainContext.save()
        return HistoryManager(modelContainer: db)
    }

    func testProtectedRowsRequireFreshConfirmationAndUndoTogether() throws {
        let manager = try history(4)
        let ids = manager.store.rows.map(\.id)
        manager.setPinned(true, id: ids[0])
        manager.setFavorite(true, id: ids[1])
        let targets = Set(ids.prefix(3))
        guard case .confirm(let prompt) = manager.deleteSelection(targets) else { return XCTFail() }
        XCTAssertTrue(prompt.canUndo)
        XCTAssertEqual(prompt.protectedCount, 2)
        manager.setFavorite(true, id: ids[2])
        guard case .failed = manager.deleteSelection(targets, confirmed: prompt) else { return XCTFail() }
        XCTAssertEqual(manager.store.rows.count, 4)
        guard case .confirm(let current) = manager.deleteSelection(targets),
              case .deleted(let snapshots) = manager.deleteSelection(targets, confirmed: current) else { return XCTFail() }
        XCTAssertEqual(manager.store.rows.map(\.id), [ids[3]])
        let panel = HistoryPanelViewState()
        panel.offerUndo(for: snapshots)
        XCTAssertEqual(panel.undoCount, 3)
        XCTAssertTrue(manager.restore(snapshots: try XCTUnwrap(panel.popUndoGroup())))
        XCTAssertEqual(panel.undoCount, 0)
        XCTAssertEqual(Set(manager.store.rows.filter(\.isProtected).map(\.id)), targets)
        XCTAssertTrue(manager.store.reload())
        XCTAssertEqual(Set(manager.store.rows.map(\.id)), Set(ids))
    }

    func testLargeDeleteRollsBackAllChunksAndNeverOffersPartialUndo() throws {
        let manager = try history(151)
        let ids = Set(manager.store.rows.prefix(150).map(\.id))
        guard case .confirm(let prompt) = manager.deleteSelection(ids) else { return XCTFail() }
        XCTAssertFalse(prompt.canUndo)
        var saves = 0
        let failure = manager.deleteSelection(ids, confirmed: prompt) { _ in
            saves += 1
            throw CocoaError(.fileWriteUnknown)
        }
        guard case .failed = failure else { return XCTFail() }
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(manager.store.rows.count, 151)
        guard case .deleted(let group) = manager.deleteSelection(ids, confirmed: prompt) else { return XCTFail() }
        XCTAssertTrue(group.isEmpty)
        XCTAssertTrue(manager.store.reload())
        XCTAssertEqual(manager.store.rows.count, 1)
    }

    func testUndoBudgetEvictsWholeGroups() throws {
        let manager = try history(22)
        let panel = HistoryPanelViewState()
        for size in [15, 7] {
            let targets = Set(manager.store.rows.prefix(size).map(\.id))
            guard case .deleted(let group) = manager.deleteSelection(targets) else { return XCTFail() }
            panel.offerUndo(for: group)
        }
        XCTAssertEqual(panel.popUndoGroup()?.count, 7)
        XCTAssertNil(panel.popUndoGroup())
    }
}

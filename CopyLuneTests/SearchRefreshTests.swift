import AppKit
import SwiftUI
import SwiftData
import XCTest
@testable import CopyLune

@MainActor
final class SearchRefreshTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
    }

    func testUnrelatedInsertKeepsManualSelectionAcrossSupersededRefreshes() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("needle older", at: 1)
        let first = try fixture.add("needle newer", at: 2)
        fixture.show(query: "needle")
        try await fixture.selectSecond(expectedFirst: first.id, expectedSecond: target.id)

        _ = try fixture.add("unrelated", at: 3)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.state.selectedItemID, target.id, "A pending refresh must retain the manual target")
        _ = try fixture.add("another unrelated", at: 4)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)
        try await fixture.chooseWhilePending()

        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)
        try await fixture.chooseAndExpect(target.id)
    }

    func testPinReorderingAndFavoriteMetadataKeepManualSelection() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("needle older", at: 1)
        let first = try fixture.add("needle newer", at: 2)
        fixture.show(query: "needle")
        try await fixture.selectSecond(expectedFirst: first.id, expectedSecond: target.id)

        for pinned in [true, false] {
            target.isPinned = pinned
            target.pinnedAt = pinned ? Date() : nil
            try fixture.refresh(target)
            try await Task.sleep(for: .milliseconds(40))
            XCTAssertEqual(fixture.state.selectedItemID, target.id)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(fixture.state.selectedItemID, target.id)
        }
        target.isFavorite = true
        target.favoritedAt = Date()
        try fixture.refresh(target)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)
        try await Task.sleep(for: .milliseconds(300))
        try await fixture.chooseAndExpect(target.id)
    }

    func testFavoriteRefreshReconcilesOnlyWhenTargetLeavesScope() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("needle older", at: 1, favorite: true)
        let first = try fixture.add("needle newer", at: 2, favorite: true)
        fixture.state.selectedSection = .favorites
        fixture.show(query: "needle")
        try await fixture.selectSecond(expectedFirst: first.id, expectedSecond: target.id)

        target.favoritedAt = Date(timeIntervalSince1970: 3)
        try fixture.refresh(target)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)

        target.isFavorite = false
        target.favoritedAt = nil
        try fixture.refresh(target)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)
        try await fixture.chooseWhilePending()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, first.id)
        try await fixture.chooseAndExpect(first.id)
    }

    func testRemovedTargetFallsBackOnlyAfterNewResultsAreReady() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("needle older", at: 1)
        let first = try fixture.add("needle newer", at: 2)
        fixture.show(query: "needle")
        try await fixture.selectSecond(expectedFirst: first.id, expectedSecond: target.id)

        let targetID = target.id
        fixture.container.mainContext.delete(target)
        try fixture.container.mainContext.save()
        fixture.store.remove(ids: [targetID])
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.state.selectedItemID, targetID)
        try await fixture.chooseWhilePending()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, first.id)
        try await fixture.chooseAndExpect(first.id)
    }

    func testEmptyRefreshClearsRetainedTargetAndMultiSelectionOnCompletion() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("needle", at: 1)
        fixture.show(query: "needle")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)
        fixture.state.selection.toggle(target.id)

        let targetID = target.id
        fixture.container.mainContext.delete(target)
        try fixture.container.mainContext.save()
        fixture.store.remove(ids: [targetID])
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(fixture.state.selectedItemID, targetID)
        XCTAssertTrue(fixture.state.selection.active)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(fixture.state.selectedItemID, "Pending and final empty results have the same visible IDs")
        XCTAssertFalse(fixture.state.selection.active)
        fixture.state.send(.chooseSelection)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(fixture.chosen.isEmpty)
    }

    func testRapidQueryChangesSupersedeRetainedSelectionAndOldResults() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("needle older", at: 1)
        let first = try fixture.add("needle newer", at: 2)
        _ = try fixture.add("intermediate", at: 3)
        let finalResult = try fixture.add("final result", at: 4)
        fixture.show(query: "needle")
        try await fixture.selectSecond(expectedFirst: first.id, expectedSecond: target.id)

        _ = try fixture.add("unrelated", at: 5)
        try await Task.sleep(for: .milliseconds(40))
        fixture.state.searchText = "intermediate"
        try await Task.sleep(for: .milliseconds(40))
        fixture.state.searchText = "absent"
        try await Task.sleep(for: .milliseconds(40))
        fixture.state.searchText = "final"
        try await Task.sleep(for: .milliseconds(40))
        try await fixture.chooseWhilePending()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, finalResult.id)
        try await fixture.chooseAndExpect(finalResult.id)
    }

    func testClearingQueryDuringRefreshSelectsCurrentUnfilteredTop() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("needle older", at: 1)
        let first = try fixture.add("needle newer", at: 2)
        fixture.show(query: "needle")
        try await fixture.selectSecond(expectedFirst: first.id, expectedSecond: target.id)

        let newest = try fixture.add("unrelated", at: 3)
        try await Task.sleep(for: .milliseconds(40))
        fixture.state.searchText = ""
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, newest.id)
        try await fixture.chooseAndExpect(newest.id)
    }

    func testLinkFilterWithoutQueryKeepsManualSelectionOnRevision() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = try fixture.add("https://example.org/older", at: 1)
        let first = try fixture.add("https://example.org/newer", at: 2)
        fixture.state.selectedTypeFilter = .link
        fixture.show(query: "")
        try await fixture.selectSecond(expectedFirst: first.id, expectedSecond: target.id)

        _ = try fixture.add("unrelated", at: 3)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.state.selectedItemID, target.id)
        try await fixture.chooseAndExpect(target.id)
    }

    @MainActor
    private final class Fixture {
        let container: ModelContainer
        let store: HistoryStore
        let state = HistoryPanelViewState()
        let preferences: AppPreferences
        let window: NSWindow
        var chosen: [UUID] = []
        private let suite: String
        private let defaults: UserDefaults

        init() throws {
            let container = try ModelContainer(for: HistoryItem.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            self.container = container
            store = HistoryStore(modelContext: container.mainContext)
            let suite = "SearchRefreshTests." + UUID().uuidString
            self.suite = suite
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            self.defaults = defaults
            let preferences = AppPreferences(defaults: defaults)
            preferences.previewMode = .never
            self.preferences = preferences
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        }

        func add(_ text: String, at timestamp: TimeInterval, favorite: Bool = false) throws -> HistoryItem {
            let date = Date(timeIntervalSince1970: timestamp)
            let item = HistoryItem(contentData: Data(text.utf8), contentType: .text, timestamp: date,
                                   isFavorite: favorite, favoritedAt: favorite ? date : nil)
            container.mainContext.insert(item)
            try container.mainContext.save()
            store.upsert(item)
            return item
        }

        func refresh(_ item: HistoryItem) throws {
            try container.mainContext.save()
            store.refresh(ids: [item.id])
        }

        func show(query: String) {
            state.searchText = query
            let view = HistoryPanelContentView(viewState: state, preferences: preferences,
                onDelete: { _ in XCTFail("Unexpected delete") }, onUndoDelete: {},
                onTogglePin: { _ in }, onToggleFavorite: { _ in },
                onChoose: { [weak self] row, _ in self?.chosen.append(row.id); return true },
                onClose: {}, onBeginDrag: { _, _, _ in false }).environment(store)
            window.contentView = NSHostingView(rootView: view)
            window.contentView?.layoutSubtreeIfNeeded()
        }

        func selectSecond(expectedFirst: UUID, expectedSecond: UUID) async throws {
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(state.selectedItemID, expectedFirst)
            state.send(.selectItem(at: 1))
            try await Task.sleep(for: .milliseconds(40))
            XCTAssertEqual(state.selectedItemID, expectedSecond)
        }

        func chooseWhilePending() async throws {
            state.send(.chooseSelection)
            try await Task.sleep(for: .milliseconds(20))
            state.send(.chooseSelectionAlternative)
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertTrue(chosen.isEmpty, "Neither Return copy mode may use stale search results")
        }

        func chooseAndExpect(_ id: UUID) async throws {
            state.send(.chooseSelection)
            try await Task.sleep(for: .milliseconds(40))
            XCTAssertEqual(chosen, [id])
        }

        func close() {
            window.contentView = nil
            defaults.removePersistentDomain(forName: suite)
        }
    }
}

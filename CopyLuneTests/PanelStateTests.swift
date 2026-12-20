import XCTest
@testable import CopyLune

@MainActor
final class PanelStateTests: XCTestCase {
    func testScrollThumbClampsBounceAndReachesBothEnds() {
        let metrics = PanelScrollMetrics(content: 30000, viewport: 500, offset: 14750)
        XCTAssertEqual(metrics.length, 26)
        XCTAssertEqual(metrics.top + metrics.length / 2, 250)
        XCTAssertEqual(metrics.scrollOffset(top: metrics.top), metrics.offset)
        XCTAssertEqual(metrics.scrollOffset(top: -25), 0)
        XCTAssertEqual(metrics.scrollOffset(top: 510), 29500)
        XCTAssertEqual(PanelScrollMetrics(content: 400, viewport: 500, offset: 0).range, 0)
        XCTAssertEqual(PanelScrollMetrics(content: 30000, viewport: 500, offset: -40).top, 6)
        let bottom = PanelScrollMetrics(content: 30000, viewport: 500, offset: 30000)
        XCTAssertEqual(bottom.top + bottom.length, 494)
        let shortViewport = PanelScrollMetrics(content: 1000, viewport: 10, offset: 100)
        XCTAssertEqual(shortViewport.length, 0)
        XCTAssertEqual(shortViewport.travel, 0)
    }

    func testSearchDragCoversHeaderAndExcludesVisibleClearButtonAndChips() {
        let size = CGSize(width: 680, height: 620)
        func target(_ x: CGFloat, _ top: CGFloat, query: Bool = true) -> HistoryPanelLayout.HeaderTarget {
            HistoryPanelLayout.headerTarget(at: CGPoint(x: x, y: size.height - top), size: size, hasQuery: query)
        }
        XCTAssertEqual(target(340, 5), .edge)
        XCTAssertEqual(target(32, 32), .search)
        XCTAssertEqual(target(340, 32), .search)
        XCTAssertEqual(target(644, 32, query: false), .search)
        XCTAssertEqual(target(644, 32), .clear)
        XCTAssertEqual(target(640, 58), .search)
        XCTAssertEqual(target(32, 75), .content)
        XCTAssertEqual(target(340, 142), .content)
    }

    func testOffsetStaysInsideNegativeOriginDisplay() {
        let screen = CGRect(x: -1600, y: 100, width: 1600, height: 1000)
        let frame = HistoryPanelPlacement.frame(panelSize: CGSize(width: 680, height: 620),
            visibleFrame: screen, offset: CGSize(width: -3000, height: 3000))
        XCTAssertEqual(frame.minX, screen.minX)
        XCTAssertEqual(frame.maxY, screen.maxY)
    }

    func testAllClearsFavoriteAndSourceFiltersButKeepsSearch() {
        let panel = HistoryPanelViewState()
        panel.toggleFavorites()
        panel.selectCategory(.all)
        XCTAssertEqual(panel.selectedSection, .history)
        panel.selectCategory(.app)
        panel.openApp("editor")
        panel.searchText = "hello"
        panel.toggleFavorites()
        XCTAssertEqual(panel.selectedSection, .favorites)
        XCTAssertEqual(panel.selectedAppBundleID, "editor")
        panel.selectCategory(.all)
        XCTAssertEqual(panel.selectedSection, .history)
        XCTAssertEqual(panel.selectedTypeFilter, .all)
        XCTAssertNil(panel.selectedAppBundleID)
        XCTAssertEqual(panel.searchText, "hello")
    }

    func testClickingAppAgainReturnsToGrid() {
        let panel = HistoryPanelViewState()
        panel.selectCategory(.app)
        XCTAssertNil(panel.selectedAppBundleID)
        panel.openApp("editor")
        panel.focusList()
        panel.selectedItemID = UUID()
        panel.searchText = "test"
        panel.selectCategory(.app)
        XCTAssertEqual(panel.selectedTypeFilter, .app)
        XCTAssertNil(panel.selectedAppBundleID)
        XCTAssertNil(panel.selectedItemID)
        XCTAssertEqual(panel.searchText, "")
        XCTAssertFalse(panel.isListFocused)
        panel.openApp("editor")
        panel.selectCategory(.image)
        XCTAssertNil(panel.selectedAppBundleID)
    }

    func testGridGroupsByIdentifierAndResetsSearch() {
        let rows = ["one", "one", "other"].map { id in
            HistoryRow(item: HistoryItem(contentData: Data(), contentType: .text,
                                         sourceAppName: "Editor", sourceBundleID: id))
        }
        XCTAssertEqual(SourceApp.grouped(rows, query: "edIT").map(\.count), [2, 1])
        XCTAssertEqual(SourceApp.grouped(rows, query: "other").map(\.id), ["other"])
        let panel = HistoryPanelViewState()
        panel.searchText = "one"
        panel.focusList()
        panel.openApp("one")
        XCTAssertEqual(panel.searchText, "")
        XCTAssertFalse(panel.isListFocused)
        panel.openApp(nil)
        XCTAssertNil(panel.selectedAppBundleID)
    }

    func testPreviewDoesNotGrantDeletionFocus() {
        let state = HistoryPanelViewState()
        XCTAssertFalse(state.showsPreview(.automatic))
        XCTAssertTrue(state.showsPreview(.always))
        XCTAssertFalse(state.isListFocused)
        state.focusList()
        XCTAssertTrue(state.showsPreview(.automatic))
        XCTAssertFalse(state.showsPreview(.never))
        state.previewOverride = true
        XCTAssertTrue(state.showsPreview(.never))
        state.prepareForNextPresentation()
        XCTAssertFalse(state.showsPreview(.never))
        XCTAssertFalse(state.isListFocused)
    }
}

extension PanelStateTests {
    func testIndependentSelectionSwitchesAndHoverZones() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertTrue(prefs.selectFromIcon && prefs.nativeMultiSelect && !prefs.selectFromTrailingEdge)
        let rect = CGRect(x: 0, y: 0, width: 270, height: 58)
        for mask in 0..<8 {
            prefs.selectFromIcon = mask & 1 != 0
            prefs.selectFromTrailingEdge = mask & 2 != 0
            prefs.nativeMultiSelect = mask & 4 != 0
            let saved = AppPreferences(defaults: defaults)
            let targets = RowSelectionTargets(icon: saved.selectFromIcon, trailing: saved.selectFromTrailingEdge,
                                              native: saved.nativeMultiSelect, active: false)
            XCTAssertEqual(targets.native, mask & 4 != 0)
            XCTAssertEqual(targets.entry(at: CGPoint(x: 30, y: 29), bounds: rect), mask & 1 != 0 ? .icon : nil)
            XCTAssertEqual(targets.entry(at: CGPoint(x: 248, y: 29), bounds: rect), mask & 2 != 0 ? .trailing : nil)
            XCTAssertNil(targets.entry(at: CGPoint(x: 160, y: 29), bounds: rect))
        }
    }

    func testRangeContractsAndSelectionDoesNotGrowWithNewCopies() {
        let ids = (0..<8).map { _ in UUID() }
        let panel = HistoryPanelViewState()
        panel.selection.extend(from: ids[2], to: ids[6], in: ids)
        XCTAssertEqual(panel.selection.ids, Set(ids[2...6]))
        panel.selection.extend(from: ids[6], to: ids[4], in: ids)
        XCTAssertEqual(panel.selection.ids, Set(ids[2...4]))
        panel.selection.toggle(ids[7], from: .native)
        panel.selection.toggle(ids[3], from: .native)
        XCTAssertEqual(panel.selection.ids, [ids[2], ids[4], ids[7]])
        panel.selection.selectAll(ids)
        panel.selection.reconcile(with: [UUID()] + ids.dropFirst())
        XCTAssertEqual(panel.selection.ids, Set(ids.dropFirst()))
        XCTAssertFalse(panel.showsPreview(.always))
        panel.searchText = "changed"
        XCTAssertFalse(panel.selection.active)
        panel.selection.toggle(ids[0], from: .icon)
        panel.toggleFavorites()
        XCTAssertFalse(panel.selection.active)
        panel.selection.toggle(ids[0], from: .trailing)
        panel.prepareForNextPresentation()
        XCTAssertFalse(panel.selection.active)
    }
}

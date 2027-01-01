import AppKit
import SwiftData
import SwiftUI
import XCTest
@testable import CopyLune

@MainActor
final class PanelAdaptationTests: XCTestCase {
    func testPanelFitsShortNarrowAndNegativeOriginDisplays() {
        let size = CGSize(width: 680, height: 620)
        for bounds in [CGRect(x: 0, y: 0, width: 1000, height: 580),
                       CGRect(x: -600, y: 100, width: 600, height: 580),
                       CGRect(x: 100, y: -500, width: 500, height: 500),
                       CGRect(x: -1600, y: 100, width: 1600, height: 1000)] {
            for offset in [CGSize.zero, CGSize(width: -3000, height: 3000),
                           CGSize(width: 3000, height: -3000)] {
                let frame = HistoryPanelPlacement.frame(panelSize: size, visibleFrame: bounds, offset: offset)
                XCTAssertTrue(bounds.contains(frame), "Frame \(frame) must fit \(bounds)")
                XCTAssertEqual(frame.width, min(size.width, bounds.width))
                XCTAssertEqual(frame.height, min(size.height, bounds.height))
            }
        }
    }

    func testCompactPreviewAndListRemainReachableAcrossResizing() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.useGlass = false
        prefs.previewMode = .always
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for index in 0..<5 {
            db.mainContext.insert(HistoryItem(contentData: Data("sample \(index)".utf8), contentType: .text))
        }
        try db.mainContext.save()
        let manager = HistoryManager(modelContainer: db)
        let state = HistoryPanelViewState()
        var chosen: UUID?
        let view = HistoryPanelContentView(viewState: state, preferences: prefs, onDelete: { _ in XCTFail() },
            onUndoDelete: {}, onTogglePin: { _ in }, onToggleFavorite: { _ in },
            onChoose: { row, _ in chosen = row.id; return true }, onClose: {},
            onBeginDrag: { _, _, _ in false }).environment(manager.store)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let selected = try XCTUnwrap(manager.store.rows.last?.id)
        state.selectedItemID = selected
        state.focusList()
        try await Task.sleep(for: .milliseconds(100))

        func descendants<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0, of: type) }
        }
        for size in [CGSize(width: 600, height: 580), CGSize(width: 400, height: 500),
                     CGSize(width: 680, height: 620)] {
            window.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.size, size)
            XCTAssertEqual(state.selectedItemID, selected)
            let preview = try XCTUnwrap(descendants(host, of: NSTextView.self).first { !$0.isEditable })
            XCTAssertEqual(preview.string, manager.store.fullText(for: try XCTUnwrap(manager.store.rows.last)))
            let scroll = try XCTUnwrap(preview.enclosingScrollView)
            let rect = scroll.convert(scroll.bounds, to: host)
            XCTAssertGreaterThan(rect.height, 10)
            XCTAssertGreaterThanOrEqual(rect.minX, -1)
            XCTAssertLessThanOrEqual(rect.maxX, host.bounds.maxX + 1)
            XCTAssertGreaterThanOrEqual(rect.minY, -1)
            XCTAssertLessThanOrEqual(rect.maxY, host.bounds.maxY + 1)
            let rows = descendants(host, of: RowMouseTrackingView.self)
            XCTAssertFalse(rows.isEmpty)
            let selectedRow = try XCTUnwrap(rows.first { $0.item?.id == selected })
            XCTAssertGreaterThan(selectedRow.visibleRect.height, selectedRow.bounds.height - 1,
                                 "Resizing must keep the selected row fully visible")
            state.send(.chooseSelection)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(chosen, selected)
        }
    }
}

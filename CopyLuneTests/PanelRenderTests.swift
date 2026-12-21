import AppKit
import SwiftUI
import SwiftData
import XCTest
@testable import CopyLune

@MainActor
final class PanelRenderTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
    }

    func testStartupIndexSpansBatchesAndReopeningReusesIt() async throws {
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for i in 0..<300 {
            db.mainContext.insert(HistoryItem(contentData: Data("item \(i)".utf8), contentType: .text,
                                              timestamp: Date(timeIntervalSince1970: Double(i))))
        }
        try db.mainContext.save()
        let store = HistoryManager(modelContainer: db).store
        XCTAssertEqual(store.rows.map { Int($0.timestamp.timeIntervalSince1970) }, Array((0..<300).reversed()))
        let state = HistoryPanelViewState(isPresented: false)
        let revision = store.revision
        let view = HistoryPanelContentView(viewState: state, preferences: AppPreferences(), onDelete: { _ in },
            onUndoDelete: {}, onTogglePin: { _ in }, onToggleFavorite: { _ in },
            onChoose: { _, _ in false }, onClose: {}, onBeginDrag: { _, _, _ in false }).environment(store)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view)
        defer { window.contentView = nil }
        for _ in 0..<3 {
            state.noteShown()
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            XCTAssertEqual(state.selectedItemID, store.rows.first?.id)
            state.prepareForNextPresentation()
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertNil(state.selectedItemID)
        }
        XCTAssertEqual(store.revision, revision)
    }

    func testLinkSearchUsesCompleteTextAcrossBatches() async throws {
        let container = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = HistoryStore(modelContext: container.mainContext)
        for index in 0..<40 {
            container.mainContext.insert(HistoryItem(contentData: Data("item \(index)".utf8), contentType: .text))
        }
        let long = String(repeating: "a", count: 650) + " HTTPS://example.org"
        let item = HistoryItem(contentData: Data(long.utf8), contentType: .text, sourceAppName: "Source")
        container.mainContext.insert(item)
        try container.mainContext.save()
        XCTAssertTrue(store.reload())
        let row = try XCTUnwrap(store.rows.first { $0.id == item.id })
        XCTAssertTrue(HistorySearch.matches(row, query: "Source") { _ in XCTFail(); return nil })
        for query in ["", "example", "Source"] {
            let ids = await HistorySearch.matchingIDs(in: store.rows, query: query, linksOnly: true, store: store)
            XCTAssertEqual(ids, [item.id])
        }
        XCTAssertEqual(store.linkFlag(for: row), true)
    }

    func testSearchCanOmitHyphensInText() async throws {
        let container = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = HistoryStore(modelContext: container.mainContext)
        let text = String(repeating: "例", count: 650) + " SK-12ab-34"
        let item = HistoryItem(contentData: Data(text.utf8), contentType: .text)
        container.mainContext.insert(item)
        try container.mainContext.save()
        store.upsert(item)
        let row = try XCTUnwrap(store.rows.first)
        for query in ["sk", "sk-12", "sk12", "sk12AB34", "-"] {
            let ids = await HistorySearch.matchingIDs(in: store.rows, query: query, linksOnly: false, store: store)
            XCTAssertEqual(ids, [item.id], query)
        }
        for other in ["sk-21", "sk-x12", "sk 12", "sk\n12", "sk_12"] {
            XCTAssertFalse(HistorySearch.matches(row, query: "sk12") { _ in other }, other)
        }
        XCTAssertFalse(HistorySearch.matches(row, query: "sk-12") { _ in "sk12" })
        XCTAssertFalse(HistorySearch.matches(row, query: "-") { _ in "sk12" })
    }

    func testPendingSearchNeverChoosesUnfilteredRows() async throws {
        let container = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = HistoryStore(modelContext: container.mainContext)
        let state = HistoryPanelViewState()
        var chosen: [UUID] = []
        func add(_ text: String) throws -> UUID {
            let item = HistoryItem(contentData: Data(text.utf8), contentType: .text)
            container.mainContext.insert(item)
            try container.mainContext.save()
            store.upsert(item)
            return item.id
        }
        let expected = try add("needle")
        _ = try add("unrelated")
        let view = HistoryPanelContentView(
            viewState: state, preferences: AppPreferences(), onDelete: { _ in XCTFail() }, onUndoDelete: {},
            onTogglePin: { _ in }, onToggleFavorite: { _ in }, onChoose: { row, _ in chosen.append(row.id); return true },
            onClose: {}, onBeginDrag: { _, _, _ in false }
        ).environment(store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view)
        defer { window.contentView = nil }
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        state.searchText = "needle"
        try await Task.sleep(for: .milliseconds(40))
        state.send(.chooseSelection)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(chosen.isEmpty)
        XCTAssertEqual(state.selectedItemID, expected)
        state.send(.chooseSelection)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(chosen, [expected])
        state.searchText = "absent"
        _ = try add("another")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(state.selectedItemID)
        state.searchText = ""
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(state.selectedItemID, store.rows.first?.id)
    }

    func testConciseSummarySkipsBlanksDuplicatesAndPlaceholders() {
        let lines = HistoryPanelListRow.textLines(" \n 标题 \r\n标题\n \n 摘要 ", concise: true)
        XCTAssertEqual(lines.title, "标题")
        XCTAssertEqual(lines.summary, "摘要")
        XCTAssertEqual(HistoryPanelListRow.textLines("一行", concise: true).summary, "")
        XCTAssertEqual(HistoryPanelListRow.textLines("一行", concise: false).summary, "文字记录")
    }

    func testThumbnailDimensionsUseOriginalImageAndExpireWithCache() async throws {
        let key = UUID().uuidString
        let service = ImageThumbnailService.shared
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 48,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let image = await service.thumbnail(forKey: key, data: data)
        XCTAssertEqual(image?.size.width, 900)
        XCTAssertEqual(service.dimensions(forKey: key), "1200 × 48")
        service.remove(key)
        XCTAssertNil(service.dimensions(forKey: key))
    }

    func testRichPreviewIgnoresSourcePageColorButKeepsFormatting() async throws {
        let original = NSMutableAttributedString(string: "Hello World", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black
        ])
        let range = NSRange(location: 0, length: original.length)
        for partial in [false, true] {
            if partial {
                original.removeAttribute(.backgroundColor, range: range)
                original.addAttribute(.backgroundColor, value: NSColor.yellow, range: NSRange(location: 0, length: 5))
            }
            let data = try XCTUnwrap(original.rtf(from: range, documentAttributes: [.backgroundColor: NSColor.black]))
            let preview = await RichTextPreviewConverter.convert(primaryType: .rtf, primaryData: data, formats: [])
            let text = try XCTUnwrap(preview?.attributedString)
            XCTAssertEqual(text.string, original.string)
            XCTAssertEqual(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .labelColor)
            XCTAssertNil(text.attribute(.backgroundColor, at: 8, effectiveRange: nil))
            let font = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
            if partial {
                let highlight = try XCTUnwrap(text.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor)
                XCTAssertEqual(highlight.alphaComponent, 0.22, accuracy: 0.01)
            }
        }
    }

    func testPreviewHidesSystemScrollerAndResetsOnChange() async throws {
        let preview = RichTextPreviewView(attributedString: NSAttributedString(
            string: String(repeating: "预览中保留当前阅读位置\n", count: 300)
        ))
        let host = NSHostingView(rootView: preview)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 260),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // 让 SwiftUI 完成 AppKit 桥接和异步几何通知，再验证真实 NSScrollView。
        try await Task.sleep(for: .milliseconds(100))
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        let scroll = try XCTUnwrap(scrollView(in: host))
        XCTAssertFalse(scroll.hasVerticalScroller)
        XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).frame.height, scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 500))
        scroll.reflectScrolledClipView(scroll.contentView)
        let offset = scroll.contentView.bounds.minY
        XCTAssertGreaterThan(offset, 0)
        host.rootView = RichTextPreviewView(attributedString: NSAttributedString(string: "另一条"))
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(scrollView(in: host) === scroll)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
        withExtendedLifetime(window) {}
    }

    func testIdleReleaseDropsFullTextButKeepsListSummary() async throws {
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let manager = HistoryManager(modelContainer: db)
        let panel = HistoryPanel(cleanup: InvalidCleanup(manager: manager), store: manager.store, preferences: AppPreferences(),
            onDelete: { _ in nil }, onRestore: { _ in false }, onTogglePin: { _ in },
            onToggleFavorite: { _ in }, onChoose: { _, _ in false })
        let key = UUID().uuidString
        let cache = HistoryPreviewCache.shared
        _ = cache.fullText(forKey: key) { "full" }
        _ = cache.previewText(forKey: key) { "summary" }
        panel.schedulePreviewRelease(after: .milliseconds(10))
        panel.schedulePreviewRelease(after: .seconds(30))
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(cache.hasFullText(key))
        panel.schedulePreviewRelease(after: .milliseconds(10))
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(cache.hasFullText(key))
        XCTAssertEqual(cache.previewText(forKey: key) { nil }, "summary")
        withExtendedLifetime(panel) {}
    }

    private func row(in view: NSView) -> RowMouseTrackingView? {
        if let row = view as? RowMouseTrackingView { return row }
        return view.subviews.lazy.compactMap { self.row(in: $0) }.first
    }

    func testPreviewSplitKeepsSelectionAndListAcrossRapidFocusChanges() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.previewMode = .automatic
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for i in 0..<3 {
            db.mainContext.insert(HistoryItem(contentData: Data("row \(i)".utf8), contentType: .text))
        }
        try db.mainContext.save()
        let manager = HistoryManager(modelContainer: db)
        let state = HistoryPanelViewState()
        let view = HistoryPanelContentView(viewState: state, preferences: prefs, onDelete: { _ in XCTFail() },
            onUndoDelete: {}, onTogglePin: { _ in }, onToggleFavorite: { _ in }, onChoose: { _, _ in false },
            onClose: {}, onBeginDrag: { _, _, _ in false }).environment(manager.store)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let first = try XCTUnwrap(row(in: host))
        let fullWidth = first.bounds.width
        try XCTUnwrap(first.onSelect)()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(state.showsPreview(.automatic))
        XCTAssertEqual(first.bounds.width, fullWidth - HistoryPanelLayout.detailWidth, accuracy: 1)
        let id = manager.store.rows[1].id
        state.selectedItemID = id
        state.focusSearch()
        try await Task.sleep(for: .milliseconds(40))
        state.focusList()
        try await Task.sleep(for: .milliseconds(40))
        state.focusSearch()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(row(in: host) === first)
        XCTAssertEqual(first.bounds.width, fullWidth, accuracy: 1)
        XCTAssertEqual(state.selectedItemID, id)
        XCTAssertFalse(state.showsPreview(.automatic))
    }

    func testSuccessfulDropStaysTransparentUntilNextShow() async throws {
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let manager = HistoryManager(modelContainer: db)
        let panel = HistoryPanel(cleanup: InvalidCleanup(manager: manager), store: manager.store, preferences: AppPreferences(),
            onDelete: { _ in nil }, onRestore: { _ in false }, onTogglePin: { _ in },
            onToggleFavorite: { _ in }, onChoose: { _, _ in false })
        defer { panel.orderOut(nil) }
        let behavior = panel.animationBehavior
        panel.show()
        panel.beginDragPresentation()
        XCTAssertTrue(panel.ignoresMouseEvents)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(panel.alphaValue, 0, accuracy: 0.01)
        panel.finishSuccessfulDrag()
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(panel.alphaValue, 0, accuracy: 0.01)
        XCTAssertEqual(panel.animationBehavior, behavior)

        // 快速放下并立即重新打开，旧的淡出动画不应再隐藏新面板。
        panel.show()
        XCTAssertEqual(panel.alphaValue, 1, accuracy: 0.01)
        panel.beginDragPresentation()
        panel.finishSuccessfulDrag()
        XCTAssertFalse(panel.isVisible)
        panel.show()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.alphaValue, 1, accuracy: 0.01)
        XCTAssertFalse(panel.ignoresMouseEvents)

        // 取消拖动或设置为成功后不关闭时，沿用原窗口并恢复交互。
        panel.beginDragPresentation()
        try await Task.sleep(for: .milliseconds(300))
        panel.restoreAfterDrag()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.alphaValue, 1, accuracy: 0.01)
        XCTAssertFalse(panel.ignoresMouseEvents)
    }

    func testHistoryWindowClipsTheEntireSurface() throws {
        let container = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let manager = HistoryManager(modelContainer: container)
        let panel = HistoryPanel(
            cleanup: InvalidCleanup(manager: manager), store: manager.store, preferences: AppPreferences(),
            onDelete: { _ in nil }, onRestore: { _ in false }, onTogglePin: { _ in },
            onToggleFavorite: { _ in }, onChoose: { _, _ in false }
        )
        panel.contentView?.layoutSubtreeIfNeeded()
        let layer = try XCTUnwrap(panel.contentView?.layer)
        XCTAssertTrue(layer.masksToBounds)
        XCTAssertEqual(layer.cornerCurve, .continuous)
        XCTAssertEqual(layer.cornerRadius, SpotlightTheme.panelRadius)
        XCTAssertTrue(panel.hasShadow)
    }

    func testPanelAndSettingsFit() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        let container = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = HistoryStore(modelContext: container.mainContext)
        let state = HistoryPanelViewState()
        for (i, app) in ["Xcode", "Safari", "Messages", "Finder", "Notes", "Preview", "Mail", "Calendar"].enumerated() {
            let row = HistoryItem(contentData: Data("剪贴板历史与本机预览测试\n在这里显示第二行文字内容".utf8), contentType: .text,
                                  sourceAppName: app, sourceBundleID: "com.apple." + app)
            if i == 0 {
                row.contentType = ClipboardContentType.image.rawValue
                row.contentData = try XCTUnwrap(NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation)
                row.replaceFormats(StoredFormats.encode([HistoryFiles.pathFormat(URL(fileURLWithPath: "/Users/demo/Desktop/非常非常非常长的路径/CleanShot 2026-12-13 at 12.36.21 PM@2x.png"))]))
            }
            container.mainContext.insert(row)
            store.upsert(row)
        }
        try container.mainContext.save()
        let panel = HistoryPanelContentView(
            viewState: state, preferences: prefs, onDelete: { _ in }, onUndoDelete: {},
            onTogglePin: { _ in }, onToggleFavorite: { _ in }, onChoose: { _, _ in true },
            onClose: {}, onBeginDrag: { _, _, _ in false }
        ).environment(store)
        let size = CGSize(width: 680, height: 620)
        try check(panel, size, "list")
        state.selection.toggle(store.rows[1].id)
        state.selection.toggle(store.rows[3].id)
        try check(panel, size, "multi-native")
        state.deletePrompt = .init(ids: state.selection.ids, revision: store.revision, protectedCount: 1, canUndo: false)
        try check(panel, size, "dark-delete-confirmation")
        state.cancelMultiSelection()
        state.searchText = "剪贴板"
        state.toggleFavorites()
        try check(panel, size, "favorites")
        state.selectCategory(.text)
        try check(panel, size, "dark-favorites")
        state.prepareForNextPresentation()
        state.noteShown()
        state.selectedTypeFilter = .image
        state.selectedItemID = store.rows.last?.id
        prefs.useGlass = false
        prefs.previewMode = .always
        try check(panel, size, "detail")
        state.selectedTypeFilter = .all
        state.selectedItemID = store.rows.first { $0.type == .text }?.id
        for layout in PreviewLayout.allCases {
            prefs.previewLayout = layout
            for palette in PanelPalette.allCases {
                prefs.panelPalette = palette
                let key = "\(layout.rawValue)-\(palette.rawValue)"
                try check(panel, size, key)
                try check(panel, size, "dark-" + key)
            }
        }
        prefs.conciseRows = false
        prefs.lightFilters = false
        prefs.lightActions = false
        try check(panel, size, "classic-controls")
        prefs.conciseRows = true
        prefs.lightFilters = true
        prefs.lightActions = true
        state.selectedTypeFilter = .app
        try check(panel, size, "apps")
        let cleanup = InvalidCleanup(manager: HistoryManager(modelContainer: container))
        let file = HistoryItem(contentData: Data("/tmp/项目报价.pdf".utf8), contentType: .fileURL)
        state.cleanup = cleanup
        state.filePrompt = FilePrompt(row: HistoryRow(item: file), uncertain: false)
        try check(panel, size, "dialog")
        state.prepareForNextPresentation()
        let access = RecordingAccess(defaults: defaults)
        let navigation = SettingsNavigation()
        let settings = SettingsView(preferences: prefs, onClearHistory: { _ in }, cleanup: cleanup, access: access, navigation: navigation)
        for page in SettingsPage.allCases {
            navigation.page = page
            try check(settings, CGSize(width: 800, height: 580), page.rawValue)
            try check(settings, CGSize(width: 720, height: 480), "dark-" + page.rawValue)
        }
    }

    func testAboutFitsDownloadedUpdates() async throws {
        for version in ["1.2.1", "1.3.0"] {
            let updates = SoftwareUpdateChecker(currentVersion: "1.2.0")
            defer { updates.stop() }
            await updates.check { request in
                let json = """
                {"tag_name":"v\(version)","draft":false,"prerelease":false,"assets":[
                {"name":"CopyLune-\(version).dmg","size":4820480,"digest":"sha256:\(String(repeating: "a", count: 64))"}]}
                """
                let response = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil))
                return (Data(json.utf8), response)
            }
            let navigation = SettingsNavigation()
            navigation.page = .about
            let settings = SettingsView(preferences: AppPreferences(), onClearHistory: { _ in },
                                        updates: updates, navigation: navigation)
            let size = CGSize(width: 720, height: 480)
            try check(settings, size, "available-\(version)")
            updates.download { _, _ in
                FileManager.default.temporaryDirectory.appending(component: UUID().uuidString).appending(component: "test.dmg")
            }
            for _ in 0..<100 where updates.transfer != .ready { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(updates.transfer, .ready)
            updates.showRestartPrompt = false
            try check(settings, size, "dark-ready-\(version)")
        }
    }

    private func check(_ view: some View, _ size: CGSize, _ name: String) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, name == "apps" || name.hasPrefix("dark-") ? .dark : .light))
        host.appearance = NSAppearance(named: name == "apps" || name.hasPrefix("dark-") ? .darkAqua : .aqua)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.size, size)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let directory = ProcessInfo.processInfo.environment["CH_RENDER_DIRECTORY"] {
            let file = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: file)
        }
        XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, Int(size.width))
    }
}

extension PanelRenderTests {
    func testFavoritesScopeSelectionAndLastRemoval() async throws {
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let favorite = HistoryItem(contentData: Data("match https://example.org".utf8), contentType: .text,
                                   sourceAppName: "Mail", sourceBundleID: "mail", isFavorite: true)
        db.mainContext.insert(favorite)
        db.mainContext.insert(HistoryItem(contentData: Data("match https://example.net".utf8), contentType: .text,
                                          sourceAppName: "Browser", sourceBundleID: "web", isPinned: true))
        try db.mainContext.save()
        let manager = HistoryManager(modelContainer: db)
        let state = HistoryPanelViewState()
        state.searchText = "match"
        state.selectCategory(.link)
        state.toggleFavorites()
        XCTAssertEqual(state.searchText, "match")
        XCTAssertEqual(SourceApp.grouped(state.selectedSection.rows(in: manager.store.rows)).map(\.id), ["mail"])
        var chosen: UUID?
        let panel = HistoryPanelContentView(viewState: state, preferences: AppPreferences(), onDelete: { _ in },
            onUndoDelete: {}, onTogglePin: { _ in }, onToggleFavorite: { _ in },
            onChoose: { row, _ in chosen = row.id; return true }, onClose: {}, onBeginDrag: { _, _, _ in false })
            .environment(manager.store)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: panel)
        defer { window.contentView = nil }
        window.contentView?.layoutSubtreeIfNeeded()
        // Cold SwiftUI startup can outlast the search debounce. Await the observable result.
        func waitUntil(_ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !ready(), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await waitUntil { state.selectedItemID == favorite.id }
        XCTAssertEqual(state.selectedItemID, favorite.id)
        state.send(.chooseSelection)
        try await waitUntil { chosen != nil }
        XCTAssertEqual(chosen, favorite.id)
        manager.toggleFavorite(id: favorite.id)
        try await waitUntil { state.selectedItemID == nil }
        XCTAssertNil(state.selectedItemID)
        XCTAssertEqual(state.selectedSection, .favorites)
        state.prepareForNextPresentation()
        XCTAssertEqual(state.selectedSection, .history)
    }
}

extension PanelRenderTests {
    func testPointerEntryAndFilteredKeyboardDelete() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for i in 0..<14 {
            let value = i == 0 ? "unrelated" : "match \(i)"
            db.mainContext.insert(HistoryItem(contentData: Data(value.utf8), contentType: .text))
        }
        try db.mainContext.save()
        let manager = HistoryManager(modelContainer: db)
        let state = HistoryPanelViewState()
        state.searchText = "match"
        state.deleteSelected = { manager.deleteSelection($0, confirmed: $1) }
        let view = HistoryPanelContentView(viewState: state, preferences: prefs, onDelete: { _ in XCTFail() },
            onUndoDelete: {}, onTogglePin: { _ in }, onToggleFavorite: { _ in },
            onChoose: { _, _ in XCTFail(); return false }, onClose: { XCTFail() },
            onBeginDrag: { _, _, _ in XCTFail(); return false }).environment(manager.store)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        func click(x: CGFloat, modifiers: NSEvent.ModifierFlags = []) throws {
            host.layoutSubtreeIfNeeded()
            let tracker = try XCTUnwrap(row(in: host))
            let point = tracker.convert(CGPoint(x: x, y: tracker.bounds.midY), to: nil)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers,
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            tracker.mouseDown(with: try event(.leftMouseDown))
            tracker.mouseUp(with: try event(.leftMouseUp))
        }
        let tracker = try XCTUnwrap(row(in: host))
        let id = try XCTUnwrap(tracker.item?.id)
        for x in [28, tracker.bounds.width - 24] {
            state.selectedItemID = nil
            try click(x: x)
            XCTAssertEqual(state.selectedItemID, id)
            XCTAssertFalse(state.selection.active)
        }
        try click(x: 100, modifiers: .command)
        XCTAssertEqual(state.selection.ids, [id])
        try await Task.sleep(for: .milliseconds(100))
        try click(x: 28)
        XCTAssertTrue(state.selection.active)
        XCTAssertTrue(state.selection.ids.isEmpty)
        state.cancelMultiSelection()
        try await Task.sleep(for: .milliseconds(100))
        state.send(.extendSelection(1))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(state.selection.ids.count, 2)
        state.send(.selectAll)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(state.selection.ids.count, 13)
        state.send(.deleteSelection)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(manager.store.rows.count, 1)
        XCTAssertEqual(state.undoCount, 13)
        XCTAssertTrue(manager.restore(snapshots: try XCTUnwrap(state.popUndoGroup())))
        XCTAssertEqual(manager.store.rows.count, 14)
    }
}

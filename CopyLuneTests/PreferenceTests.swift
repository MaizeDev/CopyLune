import XCTest
@testable import CopyLune

@MainActor
final class PreferenceTests: XCTestCase {
    func testThemeChoicesPersistIndependentlyAndIgnoreUnknownOptions() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.previewLayout, .card)
        XCTAssertEqual(prefs.panelPalette, .moonlight)
        prefs.previewMode = .never
        for layout in PreviewLayout.allCases {
            prefs.previewLayout = layout
            for palette in PanelPalette.allCases {
                prefs.panelPalette = palette
                let restored = AppPreferences(defaults: defaults)
                XCTAssertEqual(restored.previewLayout, layout)
                XCTAssertEqual(restored.panelPalette, palette)
                XCTAssertEqual(restored.previewMode, .never)
            }
        }
        defaults.set("unknown", forKey: "panelPalette")
        defaults.set("unknown", forKey: "previewLayout")
        let restored = AppPreferences(defaults: defaults)
        XCTAssertEqual(restored.panelPalette, .moonlight)
        XCTAssertEqual(restored.previewLayout, .card)
    }

    func testPanelDetailOptionsPersistIndependently() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertTrue(prefs.conciseRows && prefs.lightFilters && prefs.lightActions)
        prefs.conciseRows = false
        prefs.lightActions = false
        let restored = AppPreferences(defaults: defaults)
        XCTAssertFalse(restored.conciseRows)
        XCTAssertTrue(restored.lightFilters)
        XCTAssertFalse(restored.lightActions)
        restored.lightFilters = false
        XCTAssertFalse(AppPreferences(defaults: defaults).lightFilters)
    }

    func testIconChoicesPersistAndUnknownValuesFallBack() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertEqual(prefs.appIcon, .luneBlue)
        var changes: [AppIcon] = []
        prefs.onAppIconChange = { changes.append($0) }
        for icon in AppIcon.allCases {
            XCTAssertNotNil(icon.image)
            prefs.appIcon = icon
            XCTAssertEqual(AppPreferences(defaults: defaults).appIcon, icon)
        }
        XCTAssertEqual(changes, [.luneGraphite, .pagesBlue, .pagesGraphite])
        defaults.set("unavailable", forKey: "appIcon")
        XCTAssertEqual(AppPreferences(defaults: defaults).appIcon, .luneBlue)
        for paused in [true, false] {
            let image = try XCTUnwrap(AppIcon.menuImage(paused: paused))
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size, CGSize(width: 20, height: 20))
        }
    }

    func testNewSettingsHavePrivateDefaultsAndPersist() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        XCTAssertNil(prefs.screenshotFolder)
        XCTAssertFalse(prefs.keepFileCopies)
        XCTAssertTrue(prefs.useGlass)
        XCTAssertTrue(prefs.inferPanelScreenshots && prefs.showImagePaths)
        XCTAssertEqual(prefs.previewMode, .automatic)
        prefs.previewMode = .never
        prefs.useGlass = false
        prefs.keepFileCopies = true
        prefs.showImagePaths = false
        prefs.inferPanelScreenshots = false
        prefs.screenshotFolder = FileManager.default.temporaryDirectory
        let restored = AppPreferences(defaults: defaults)
        XCTAssertEqual(restored.previewMode, .never)
        XCTAssertFalse(restored.useGlass)
        XCTAssertTrue(restored.keepFileCopies)
        XCTAssertFalse(restored.inferPanelScreenshots || restored.showImagePaths)
        XCTAssertEqual(restored.screenshotFolder?.path, prefs.screenshotFolder?.path)
        restored.screenshotFolder = nil
        XCTAssertNil(AppPreferences(defaults: defaults).screenshotFolder)
    }
}

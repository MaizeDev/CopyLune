import AppKit
import KeyboardShortcuts
import XCTest
@testable import CopyLune

@MainActor
final class ShortcutValidationTests: XCTestCase {
    func testValidationRejectsShortcutsWithoutCommandOptionOrControl() throws {
        let shortcuts: [KeyboardShortcuts.Shortcut] = [
            .init(.a),
            .init(.a, modifiers: .shift),
            .init(.upArrow, modifiers: .shift),
            .init(.downArrow, modifiers: .shift),
            .init(.a, modifiers: .function),
            .init(.a, modifiers: [.shift, .function, .capsLock, .numericPad])
        ]
        try withStoredShortcuts([:]) {
            for action in EditableClipboardShortcut.allCases {
                for shortcut in shortcuts {
                    if case .allow = action.validate(shortcut) {
                        XCTFail("Accepted an input-only shortcut for \(action): \(shortcut)")
                    }
                }
            }
        }
    }

    func testLegacyInputOnlyShortcutsDoNotConsumeSearchOrRangeSelection() throws {
        let invalid: [(KeyboardShortcuts.Shortcut, UInt16, String?, NSEvent.ModifierFlags, HistoryPanelCommand?)] = [
            (.init(.a), 0, "a", [], nil),
            (.init(.a, modifiers: .shift), 0, "A", .shift, nil),
            (.init(.a, modifiers: .function), 0, "a", .function, nil),
            (.init(.upArrow, modifiers: .shift), 126, nil, [.shift, .function], .extendSelection(-1)),
            (.init(.downArrow, modifiers: .shift), 125, nil, [.shift, .numericPad], .extendSelection(1))
        ]
        for name in ["togglePinnedItem", "toggleFavoriteItem", "chooseAlternativeCopyMode"] {
            for (shortcut, code, characters, flags, expected) in invalid {
                try withStoredShortcuts([name: shortcut]) {
                    XCTAssertEqual(HistoryPanelKeyboard.command(keyCode: code,
                        charactersIgnoringModifiers: characters, modifierFlags: flags), expected, name)
                    // Runtime protection must leave the saved value available for the settings UI.
                    XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .init(rawValue: name)!), shortcut)
                }
            }
        }
    }

    func testLegacyReservedShortcutsCannotOverrideBasicPanelCommands() throws {
        for name in ["togglePinnedItem", "toggleFavoriteItem", "chooseAlternativeCopyMode"] {
            try withStoredShortcuts([name: .init(.one, modifiers: .command)]) {
                XCTAssertEqual(HistoryPanelKeyboard.command(keyCode: 18,
                    charactersIgnoringModifiers: "1", modifierFlags: .command), .selectItem(at: 0))
            }
            try withStoredShortcuts([name: .init(.c, modifiers: .command)]) {
                XCTAssertNil(HistoryPanelKeyboard.command(keyCode: 8,
                    charactersIgnoringModifiers: "c", modifierFlags: .command))
            }
        }
    }

    func testNormalAndClearedShortcutsKeepTheirBehavior() throws {
        try withStoredShortcuts([
            "togglePinnedItem": .init(.p, modifiers: .command),
            "toggleFavoriteItem": .init(.f, modifiers: [.command, .shift]),
            "chooseAlternativeCopyMode": .init(.return, modifiers: .option)
        ]) {
            XCTAssertEqual(HistoryPanelKeyboard.command(keyCode: 35,
                charactersIgnoringModifiers: "p", modifierFlags: [.command, .capsLock, .numericPad]), .togglePin)
            XCTAssertEqual(HistoryPanelKeyboard.command(keyCode: 3,
                charactersIgnoringModifiers: "F", modifierFlags: [.command, .shift, .function]), .toggleFavorite)
            XCTAssertEqual(HistoryPanelKeyboard.command(keyCode: 36,
                charactersIgnoringModifiers: "\r", modifierFlags: .option), .chooseSelectionAlternative)
        }
        try withStoredShortcuts([:]) {
            XCTAssertNil(HistoryPanelKeyboard.command(keyCode: 35,
                charactersIgnoringModifiers: "p", modifierFlags: .command))
            XCTAssertEqual(HistoryPanelKeyboard.command(keyCode: 125,
                charactersIgnoringModifiers: nil, modifierFlags: []), .moveSelection(1))
            XCTAssertEqual(HistoryPanelKeyboard.command(keyCode: 53,
                charactersIgnoringModifiers: nil, modifierFlags: []), .dismiss)
        }
    }

    /// Override lookups in this test process only; never store or register a real shortcut.
    private func withStoredShortcuts(_ shortcuts: [String: KeyboardShortcuts.Shortcut],
                                     body: () -> Void) throws {
        let defaults = UserDefaults.standard
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var domain = previous
        for name in ["toggleHistoryPanel", "togglePinnedItem", "toggleFavoriteItem", "chooseAlternativeCopyMode"] {
            domain["KeyboardShortcuts_" + name] = false
        }
        for (name, shortcut) in shortcuts {
            domain["KeyboardShortcuts_" + name] = String(decoding: try JSONEncoder().encode(shortcut), as: UTF8.self)
        }
        defaults.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        body()
    }
}

//
//  HistoryPanelKeyboard.swift
//  CopyLune
//

import AppKit
import KeyboardShortcuts

enum HistoryPanelCommand: Equatable {
    case moveSelection(Int)
    case extendSelection(Int)
    case selectAll
    case chooseSelection
    case chooseSelectionAlternative
    case selectItem(at: Int)
    case deleteSelection
    case togglePin
    case toggleFavorite
    case dismiss

    var allowsKeyRepeat: Bool {
        switch self {
        case .moveSelection, .extendSelection: true
        default: false
        }
    }
}

enum HistoryPanelKeyboard {

    private static let downArrowKeyCode: UInt16 = 125
    private static let upArrowKeyCode: UInt16 = 126
    private static let returnKeyCodes: Set<UInt16> = [36, 76]
    private static let deleteKeyCodes: Set<UInt16> = [51, 117]
    private static let escapeKeyCode: UInt16 = 53

    static func command(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) -> HistoryPanelCommand? {
        let modifiers = normalizedModifiers(modifierFlags)

        if matches(
            .togglePinnedItem,
            keyCode: keyCode,
            modifiers: modifiers
        ) {
            return .togglePin
        }

        if matches(
            .toggleFavoriteItem,
            keyCode: keyCode,
            modifiers: modifiers
        ) {
            return .toggleFavorite
        }

        if matches(
            .chooseAlternativeCopyMode,
            keyCode: keyCode,
            modifiers: modifiers
        ) {
            return .chooseSelectionAlternative
        }

        if modifiers == [.shift] {
            if keyCode == downArrowKeyCode { return .extendSelection(1) }
            if keyCode == upArrowKeyCode { return .extendSelection(-1) }
        }
        if modifiers == [.command] {
            if charactersIgnoringModifiers?.lowercased() == "a" { return .selectAll }
            if deleteKeyCodes.contains(keyCode) {
                return .deleteSelection
            }

            if let character = charactersIgnoringModifiers,
               let number = Int(character),
               (1...9).contains(number) {
                return .selectItem(at: number - 1)
            }

            return nil
        }

        guard modifiers.isEmpty else {
            return nil
        }

        switch keyCode {
        case downArrowKeyCode:
            return .moveSelection(1)

        case upArrowKeyCode:
            return .moveSelection(-1)

        case _ where returnKeyCodes.contains(keyCode):
            return .chooseSelection

        case _ where deleteKeyCodes.contains(keyCode):
            return .deleteSelection

        case escapeKeyCode:
            return .dismiss

        default:
            return nil
        }
    }

    static func isEscape(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        keyCode == escapeKeyCode
            && normalizedModifiers(modifierFlags).isEmpty
    }

    private static func normalizedModifiers(
        _ modifiers: NSEvent.ModifierFlags
    ) -> NSEvent.ModifierFlags {
        modifiers
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
    }

    private static func matches(
        _ name: KeyboardShortcuts.Name,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: name) else {
            return false
        }

        return shortcut.carbonKeyCode == Int(keyCode)
            && normalizedModifiers(shortcut.modifiers) == modifiers
    }
}

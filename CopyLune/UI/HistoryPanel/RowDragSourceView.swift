//
//  RowDragSourceView.swift
//  CopyLune
//

import AppKit
import SwiftUI

struct RowSelectionTargets: Equatable {
    let icon: Bool
    let trailing: Bool
    let native: Bool
    let active: Bool

    func entry(at point: CGPoint, bounds: CGRect) -> HistoryMultiSelection.Entry? {
        guard bounds.contains(point) else { return nil }
        let side = SpotlightTheme.iconSize
        if icon && CGRect(x: 12, y: bounds.midY - side/2, width: side, height: side).contains(point) { return .icon }
        if trailing && point.x >= bounds.maxX - 42 { return .trailing }
        return nil
    }
}

struct RowDragSourceView: NSViewRepresentable {

    let item: HistoryRow
    let targets: RowSelectionTargets
    let onHover: (Bool, HistoryMultiSelection.Entry?) -> Void
    let onToggle: (HistoryMultiSelection.Entry, Bool) -> Void
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onBeginDrag: (_ item: HistoryRow, _ event: NSEvent, _ sourceView: NSView) -> Bool

    func makeNSView(context: Context) -> RowMouseTrackingView {
        let view = RowMouseTrackingView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: RowMouseTrackingView, context: Context) {
        update(nsView)
    }

    private func update(_ view: RowMouseTrackingView) {
        view.item = item
        view.targets = targets
        view.onToggle = onToggle
        view.onHover = onHover
        view.onSelect = onSelect
        view.onDoubleClick = onDoubleClick
        view.onBeginDrag = onBeginDrag
    }
}

final class RowMouseTrackingView: NSView {

    var item: HistoryRow?
    var targets = RowSelectionTargets(icon: false, trailing: false, native: false, active: false)
    var onHover: ((Bool, HistoryMultiSelection.Entry?) -> Void)?
    var onToggle: ((HistoryMultiSelection.Entry, Bool) -> Void)?
    private var selectionEntry: HistoryMultiSelection.Entry?
    private var extendsSelection = false
    var onSelect: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onBeginDrag: ((HistoryRow, NSEvent, NSView) -> Bool)?

    private var mouseDownLocation: NSPoint?
    private var mouseDownClickCount = 0
    private var didBeginDrag = false
    private let dragThreshold: CGFloat = 4

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    // 在接收点击和拖拽的覆盖层跟踪悬停，只跟踪滚动区域内可见的部分。
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onHover?(true, targets.entry(at: point, bounds: bounds))
    }
    override func mouseExited(with event: NSEvent) { onHover?(false, nil) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else {
            return nil
        }

        switch NSApp.currentEvent?.type {
        case .rightMouseDown, .rightMouseUp, .scrollWheel,
             .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return nil
        default:
            return super.hitTest(point)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard event.buttonNumber == 0 else {
            super.mouseDown(with: event)
            return
        }

        let point = convert(event.locationInWindow, from: nil)
        mouseDownLocation = point
        extendsSelection = targets.native && event.modifierFlags.contains(.shift)
        if targets.active || extendsSelection || (targets.native && event.modifierFlags.contains(.command)) {
            selectionEntry = .native
        } else {
            selectionEntry = targets.entry(at: point, bounds: bounds)
        }
        mouseDownClickCount = event.clickCount
        didBeginDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didBeginDrag,
              let start = mouseDownLocation,
              let item else {
            return
        }

        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= dragThreshold else {
            return
        }

        if selectionEntry != nil || targets.active {
            mouseDownLocation = nil
            return
        }
        didBeginDrag = onBeginDrag?(item, event, self) ?? false
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownLocation = nil
            selectionEntry = nil
            mouseDownClickCount = 0
            didBeginDrag = false
        }

        guard !didBeginDrag, mouseDownLocation != nil else { return }
        if let selectionEntry {
            if mouseDownClickCount == 1 { onToggle?(selectionEntry, extendsSelection) }
            return
        }
        guard !targets.active else { return }
        if mouseDownClickCount >= 2 {
            onDoubleClick?()
        } else {
            onSelect?()
        }
    }
}

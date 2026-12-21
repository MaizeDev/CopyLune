//
//  RichTextPreviewView.swift
//  CopyLune
//

import AppKit
import SwiftUI

struct RichTextPreviewView: View {
    @Environment(AppPreferences.self) private var preferences: AppPreferences?
    @State private var scrolling = PreviewScrollState()
    let attributedString: NSAttributedString

    var body: some View {
        RichTextScrollView(attributedString: attributedString, scrolling: scrolling,
                           horizontalInset: preferences?.previewLayout == .column ? 0 : 16)
            .overlay(alignment: .trailing) {
                PanelScrollThumb(metrics: scrolling.metrics, onScroll: scrolling.scroll)
            }
    }
}

private struct RichTextScrollView: NSViewRepresentable {
    let attributedString: NSAttributedString
    let scrolling: PreviewScrollState
    let horizontalInset: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(scrolling: scrolling) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = PreviewTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 480,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.documentView = textView
        context.coordinator.observe(scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else {
            return
        }

        let inset = NSSize(width: horizontalInset, height: 16)
        if textView.textContainerInset != inset { textView.textContainerInset = inset }
        let contentWidth = max(scrollView.contentSize.width, 1)
        textView.setFrameSize(NSSize(width: contentWidth, height: textView.frame.height))
        textView.textContainer?.containerSize = NSSize(
            width: max(1, contentWidth - horizontalInset * 2),
            height: CGFloat.greatestFiniteMagnitude
        )

        if !textView.attributedString().isEqual(to: attributedString) {
            textView.textStorage?.setAttributedString(attributedString)
            textView.scrollToBeginningOfDocument(nil)
        }
        context.coordinator.refresh()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.scrolling.scrollView = nil
    }

    final class Coordinator: NSObject {
        let scrolling: PreviewScrollState

        init(scrolling: PreviewScrollState) { self.scrolling = scrolling }

        func observe(_ scrollView: NSScrollView) {
            scrolling.scrollView = scrollView
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            scrollView.documentView?.postsFrameChangedNotifications = true
            for (name, view) in [
                (NSView.boundsDidChangeNotification, clip),
                (NSView.frameDidChangeNotification, clip),
                (NSView.frameDidChangeNotification, scrollView.documentView)
            ] {
                NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: name, object: view)
            }
        }

        @objc func refresh() {
            // AppKit 布局期间也会通知；延后读取以免在 SwiftUI 更新中写状态。
            Task { @MainActor [weak self] in
                guard let self, let scrollView = scrolling.scrollView else { return }
                scrolling.metrics = PanelScrollMetrics(
                    content: scrollView.documentView?.frame.height ?? 0,
                    viewport: scrollView.contentView.bounds.height,
                    offset: scrollView.contentView.bounds.minY
                )
            }
        }
    }
}

@Observable
private final class PreviewScrollState {
    var metrics = PanelScrollMetrics(content: 0, viewport: 0, offset: 0)
    @ObservationIgnored weak var scrollView: NSScrollView?

    func scroll(to offset: CGFloat) {
        guard let scrollView else { return }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

private final class PreviewTextView: NSTextView {
    override var acceptsFirstResponder: Bool { false }
}

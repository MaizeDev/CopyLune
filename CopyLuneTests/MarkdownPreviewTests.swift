import AppKit
import SwiftUI
import XCTest
@testable import CopyLune

@MainActor
final class MarkdownPreviewTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
    }

    func testRenderedFencePreservesLiteralCharactersAndMonospacedFont() async throws {
        let code = [
            "let token = \"**value**\"",
            "let inline = \"`literal`\"",
            "let link = \"[title](https://example.invalid/path)\"",
            #"escaped: \*literal\* and \\path"#
        ].joined(separator: "\n")
        let source = "```swift\n" + code + "\n```"
        let (window, host) = makeHost(source: source, mode: .rendered)
        defer { window.contentView = nil }
        let text = try await previewText(in: host)

        XCTAssertEqual(text.string, code + "\n")
        for literal in code.components(separatedBy: .newlines) {
            let range = (text.string as NSString).range(of: literal)
            guard range.location != NSNotFound else {
                XCTFail("Fenced code line was changed: \(literal)")
                continue
            }
            assertFont(in: text.attributedString(), range: range,
                       matches: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular))
        }
        text.attributedString().enumerateAttribute(.link, in: NSRange(location: 0, length: text.string.utf16.count)) { value, _, _ in
            XCTAssertNil(value, "Links inside fenced code must remain literal")
        }
    }

    func testInlineMarkdownOutsideFenceStillRenders() async throws {
        let source = "# Heading\nBefore **bold** [link](https://example.invalid) and `inline`.\n```text\n**literal**\n```\nAfter **strong**."
        let (window, host) = makeHost(source: source, mode: .rendered)
        defer { window.contentView = nil }
        let text = try await previewText(in: host)
        let rendered = text.attributedString()

        XCTAssertEqual(text.string, "Heading\nBefore bold link and inline.\n**literal**\nAfter strong.")
        let linkRange = (text.string as NSString).range(of: "link")
        guard linkRange.location != NSNotFound else { return XCTFail("Missing rendered link") }
        let link = rendered.attribute(.link, at: linkRange.location, effectiveRange: nil)
        XCTAssertEqual((link as? URL)?.absoluteString ?? (link as? String), "https://example.invalid")
        let codeRange = (text.string as NSString).range(of: "**literal**")
        guard codeRange.location != NSNotFound else { return XCTFail("Fenced Markdown markers were removed") }
        assertFont(in: rendered, range: codeRange, matches: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular))
        let heading = try XCTUnwrap(rendered.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(heading.pointSize, 20)
    }

    func testSourceModeAndCopyKeepOriginalMarkdown() async throws {
        let source = "# Sample\n```text\n**literal** [title](https://example.invalid) `code` \\*escape\\*\n```"
        let (window, host) = makeHost(source: source, mode: .source)
        defer { window.contentView = nil }
        let sourceText = try await previewText(in: host)
        XCTAssertEqual(sourceText.string, source)
        assertFont(in: sourceText.attributedString(), range: NSRange(location: 0, length: source.utf16.count),
                   matches: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular))

        host.rootView = MarkdownPreviewView(source: source, mode: .constant(.rendered))
        let renderedText = try await previewText(in: host)
        XCTAssertEqual(renderedText.string, "Sample\n**literal** [title](https://example.invalid) `code` \\*escape\\*\n")

        let pasteboard = NSPasteboard(name: .init("CopyLune.MarkdownPreviewTests." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let item = HistoryItem(contentData: Data(source.utf8), contentType: .text)
        XCTAssertTrue(PasteService(pasteboard: pasteboard).copy(item: item, mode: .original))
        XCTAssertEqual(pasteboard.string(forType: .string), source)
        XCTAssertEqual(item.contentData, Data(source.utf8))
    }

    private func makeHost(source: String, mode: MarkdownPreviewMode) -> (NSWindow, NSHostingView<MarkdownPreviewView>) {
        let host = NSHostingView(rootView: MarkdownPreviewView(source: source, mode: .constant(mode)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        return (window, host)
    }

    private func previewText(in host: NSView) async throws -> NSTextView {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        return try XCTUnwrap(findText(in: host))
    }

    private func findText(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap { self.findText(in: $0) }.first
    }

    private func assertFont(in text: NSAttributedString, range: NSRange, matches expected: NSFont,
                            file: StaticString = #filePath, line: UInt = #line) {
        text.enumerateAttribute(.font, in: range) { value, _, _ in
            guard let font = value as? NSFont else {
                XCTFail("Preview run is missing its font", file: file, line: line)
                return
            }
            XCTAssertEqual(font.fontName, expected.fontName, file: file, line: line)
            XCTAssertEqual(font.pointSize, expected.pointSize, file: file, line: line)
        }
    }
}

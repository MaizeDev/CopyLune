//
//  RichTextPreviewConverter.swift
//  CopyLune
//

import AppKit
import Foundation

struct RichTextPreviewContent: @unchecked Sendable {
    let attributedString: NSAttributedString
}

enum RichTextPreviewConverter {

    // 限制富文本解析输入，避免超大 RTF/RTFD 在后台解析时占用过多内存。
    nonisolated private static let maximumRichTextBytes = 2 * 1024 * 1024
    nonisolated static let maximumCharacters = 20_000

    nonisolated private static let targetBodyFontSize: CGFloat = 13

    static func convert(
        primaryType: ClipboardContentType,
        primaryData: Data,
        formats: [StoredFormat]
    ) async -> RichTextPreviewContent? {
        if let source = richTextSource(
            primaryType: primaryType,
            primaryData: primaryData,
            formats: formats
        ) {
            return await convertRichText(source)
        }

        guard let html = formats.first(where: { $0.type == "public.html" }) else {
            return nil
        }

        let htmlData = html.data
        return await Task { @MainActor in
            convertHTML(htmlData)
        }.value
    }

    private enum RichTextSource: Sendable {
        case rtf(Data)
        case rtfd(Data)
    }

    nonisolated private static func richTextSource(
        primaryType: ClipboardContentType,
        primaryData: Data,
        formats: [StoredFormat]
    ) -> RichTextSource? {
        if primaryType == .rtf {
            return .rtf(primaryData)
        }

        if let rtf = formats.first(where: { $0.type == "public.rtf" }) {
            return .rtf(rtf.data)
        }

        if let rtfd = formats.first(where: {
            $0.type == "public.rtfd"
                || $0.type == "com.apple.rtfd"
                || $0.type == "com.apple.flat-rtfd"
        }) {
            return .rtfd(rtfd.data)
        }

        return nil
    }

    nonisolated private static func convertRichText(
        _ source: RichTextSource
    ) async -> RichTextPreviewContent? {
        switch source {
        case .rtf(let data), .rtfd(let data):
            guard data.count <= maximumRichTextBytes else {
                return nil
            }
        }

        return await Task.detached(priority: .userInitiated) {
            let parsed: NSAttributedString?
            switch source {
            case .rtf(let data): parsed = NSAttributedString(rtf: data, documentAttributes: nil)
            case .rtfd(let data): parsed = NSAttributedString(rtfd: data, documentAttributes: nil)
            }
            return parsed.flatMap { makePreview(attributedString: $0) }
        }.value
    }

    @MainActor
    private static func convertHTML(_ data: Data) -> RichTextPreviewContent? {
        let limitedData = limitedHTMLData(data)

        guard let parsed = try? NSAttributedString(
            data: limitedData,
            options: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue
            ],
            documentAttributes: nil
        ) else {
            return nil
        }

        return makePreview(attributedString: parsed)
    }

    private static func limitedHTMLData(_ data: Data) -> Data {
        guard let html = String(data: data, encoding: .utf8) else {
            return Data(data.prefix(maximumCharacters * 8))
        }

        let inputLimit = maximumCharacters * 8
        guard html.count > inputLimit else {
            return data
        }

        let prefix = String(html.prefix(inputLimit))
        let safePrefix: String
        if let lastTagStart = prefix.lastIndex(of: "<"),
           prefix[lastTagStart...].contains(where: { !$0.isWhitespace && $0 != "<" && $0 != "/" }) {
            safePrefix = String(prefix[..<lastTagStart])
        } else {
            safePrefix = prefix
        }
        return Data(safePrefix.utf8)
    }

    nonisolated private static func makePreview(
        attributedString: NSAttributedString
    ) -> RichTextPreviewContent? {
        guard attributedString.length > 0 else {
            return nil
        }

        let visibleLength = min(attributedString.length, maximumCharacters)
        let limited = NSMutableAttributedString(
            attributedString: attributedString.attributedSubstring(
                from: NSRange(location: 0, length: visibleLength)
            )
        )

        normalizeFontSizes(in: limited)

        // Cache semantic colors only. A source document's page color is not a highlight.
        let full = NSRange(location: 0, length: limited.length)
        limited.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
        limited.removeAttribute(.strokeColor, range: full)
        limited.removeAttribute(.shadow, range: full)
        limited.enumerateAttribute(.backgroundColor, in: full) { attribute, range, _ in
            guard let color = attribute as? NSColor else { return }
            if range.length == full.length || color.alphaComponent == 0 {
                limited.removeAttribute(.backgroundColor, range: range)
            } else {
                limited.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.22), range: range)
            }
        }
        limited.enumerateAttribute(.link, in: full) { link, range, _ in
            if link != nil { limited.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range) }
        }
        return RichTextPreviewContent(attributedString: limited)
    }

    nonisolated private static func normalizeFontSizes(in value: NSMutableAttributedString) {
        let fullRange = NSRange(location: 0, length: value.length)
        var weightedSize: CGFloat = 0
        var weightedCount: CGFloat = 0

        value.enumerateAttribute(.font, in: fullRange) { attribute, range, _ in
            guard let font = attribute as? NSFont else {
                return
            }
            weightedSize += font.pointSize * CGFloat(range.length)
            weightedCount += CGFloat(range.length)
        }

        let representativeSize = weightedCount > 0
            ? weightedSize / weightedCount
            : NSFont.systemFontSize
        let scale = targetBodyFontSize / max(representativeSize, 1)

        value.enumerateAttribute(.font, in: fullRange) { attribute, range, _ in
            guard let font = attribute as? NSFont else {
                value.addAttribute(
                    .font,
                    value: NSFont.systemFont(ofSize: targetBodyFontSize),
                    range: range
                )
                return
            }

            let newSize = max(9, min(font.pointSize * scale, 30))
            let resized = NSFontManager.shared.convert(font, toSize: newSize)
            value.addAttribute(.font, value: resized, range: range)
        }
    }
}

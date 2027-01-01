//
//  MarkdownPreviewView.swift
//  CopyLune
//

import AppKit
import SwiftUI

@MainActor
enum MarkdownPreviewMode: String, CaseIterable {
    case rendered = "渲染"
    case source = "源码"
}

struct MarkdownPreviewView: View {

    let source: String
    @Binding var mode: MarkdownPreviewMode

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer()
                Picker("Markdown 预览", selection: $mode) {
                    ForEach(MarkdownPreviewMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }.padding(.top, 12).padding(.horizontal, 16)

            RichTextPreviewView(attributedString: displayedContent)
        }
    }

    private var displayedContent: NSAttributedString {
        switch mode {
        case .rendered:
            return renderMarkdown(String(source.prefix(20_000)))
        case .source:
            return NSAttributedString(
                string: String(source.prefix(20_000)),
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: NSColor.labelColor
                ]
            )
        }
    }

    private func renderMarkdown(_ markdown: String) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let lines = markdown.components(separatedBy: .newlines)
        var inCodeFence = false

        for (index, line) in lines.enumerated() {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inCodeFence.toggle()
                continue
            }

            var renderedLine = line
            var prefix = ""
            var font = NSFont.systemFont(ofSize: 13)

            if !inCodeFence {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if let match = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                    renderedLine = String(trimmed[match.upperBound...])
                    font = NSFont.systemFont(ofSize: 20, weight: .semibold)
                } else if trimmed.range(of: #"^[-*+]\s+"#, options: .regularExpression) != nil {
                    renderedLine = String(trimmed.dropFirst(2))
                    prefix = "•  "
                } else if let match = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                    renderedLine = String(trimmed[match.upperBound...])
                    prefix = String(trimmed[..<match.upperBound])
                }
            } else {
                font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            }

            if !prefix.isEmpty {
                output.append(NSAttributedString(
                    string: prefix,
                    attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
                ))
            }

            // Fenced code is literal text, including Markdown markers and escapes.
            let inline = inCodeFence ? NSAttributedString(string: renderedLine) : parseInline(renderedLine)
            let lineText = NSMutableAttributedString(attributedString: inline)
            lineText.enumerateAttribute(.font, in: NSRange(location: 0, length: lineText.length)) { value, range, _ in
                let existing = value as? NSFont
                let resolved = existing.map {
                    NSFontManager.shared.convert($0, toSize: font.pointSize)
                } ?? font
                lineText.addAttribute(.font, value: resolved, range: range)
                lineText.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            }
            output.append(lineText)

            if index < lines.count - 1 {
                output.append(NSAttributedString(string: "\n"))
            }
        }

        return output
    }

    private func parseInline(_ line: String) -> NSAttributedString {
        guard let parsed = try? AttributedString(
            markdown: line,
            options: .init(interpretedSyntax: .inlineOnly)
        ) else {
            return NSAttributedString(string: line)
        }
        return NSAttributedString(parsed)
    }
}

//
//  HistoryPanelListRow.swift
//  CopyLune
//

import SwiftUI

struct HistoryPanelListRow: View {

    @Environment(HistoryStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppPreferences.self) private var preferences

    let item: HistoryRow
    let isSelected: Bool
    let isMultiSelecting: Bool
    let isCursor: Bool
    let onToggle: (Bool) -> Void
    let referenceDate: Date
    let shortcutNumber: Int?
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onBeginDrag: (HistoryRow, NSEvent, NSView) -> Bool

    // 悬停只刷新当前行，避免鼠标移动时重新执行整个列表的链接筛选。
    @State private var isHovered = false

    @State private var status = FileAvailability()
    private var missing: Set<Int> { status.missing }

    @Environment(\.panelColors) private var colors

    var body: some View {
        let lines = rowLines
        let title = lines.title
        let summary = lines.summary
        HStack(spacing: 14) {
            leadingVisual
                .frame(width: SpotlightTheme.iconSize, height: SpotlightTheme.iconSize)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if item.isPinned {
                        Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(colors.accent)
                    }
                    Text(title)
                        .truncationMode(item.originalURLs.isEmpty ? .tail : .middle)
                        .font(SpotlightTheme.titleFont)
                        .foregroundStyle(colors.ink)
                        .lineLimit(1)
                    if item.isFavorite {
                        Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(colors.favorite)
                    }
                }

                if !summary.isEmpty {
                    Text(summary)
                        .font(SpotlightTheme.subtitleFont)
                        .foregroundStyle(!missing.isEmpty ? .orange : colors.secondary)
                        .lineLimit(1)
                        .truncationMode(item.originalURLs.isEmpty || !missing.isEmpty ? .tail : .middle)
                        .help(displayPath ?? summary)
                }

                HStack(spacing: 5) {
                    Text(item.sourceAppName.isEmpty ? "未知来源" : item.sourceAppName)
                    Text("·")
                    Text(HistoryRelativeTimeFormatter.string(from: item.timestamp, relativeTo: referenceDate))
                }
                .font(.system(size: 11))
                .foregroundStyle(colors.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !isMultiSelecting, let shortcutNumber {
                Text("⌘\(shortcutNumber)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(colors.secondary)
                    .frame(width: 24)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: SpotlightTheme.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: SpotlightTheme.rowRadius, style: .continuous)
                .fill(isSelected ? colors.rowSelected : isHovered ? SpotlightTheme.rowHover : .clear)
        }
        .overlay {
            if isCursor && isMultiSelecting {
                RoundedRectangle(cornerRadius: SpotlightTheme.rowRadius).strokeBorder(colors.accent, lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .overlay {
            RowDragSourceView(
                item: item,
                nativeMultiSelect: preferences.nativeMultiSelect,
                isMultiSelecting: isMultiSelecting,
                onHover: { isHovered = $0 },
                onToggle: onToggle,
                onSelect: onSelect,
                onDoubleClick: onDoubleClick,
                onBeginDrag: onBeginDrag
            )
        }
        .onDisappear { isHovered = false }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([title, item.sourceAppName, item.type.displayName, summary].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(OriginalFileCheck(item: item, date: referenceDate, status: $status))
    }

    private var displayPath: String? {
        if item.type == .image && !preferences.showImagePaths { return nil }
        return item.originalURLs.first?.path
    }

    private var leadingVisual: some View {
        Image(nsImage: HistoryPreviewCache.shared.sourceIcon(bundleID: item.sourceBundleID, fallbackDescription: item.sourceAppName))
            .resizable()
            .scaledToFit()
            .padding(3)
    }

    private var rowLines: (title: String, summary: String) {
        let concise = preferences.conciseRows
        switch item.type {
        case .text, .rtf:
            return Self.textLines(store.previewText(for: item) ?? "", concise: concise)
        case .image:
            let title = concise && preferences.showImagePaths ? item.imageURL?.lastPathComponent ?? "图片" : "图片"
            if !missing.isEmpty { return (title, "原图已移走或删除 · 仍可复制") }
            if concise {
                // Never decode image data just to populate a row.
                return (title, ImageThumbnailService.shared.dimensions(forKey: item.contentHash) ?? "")
            }
            return (title, displayPath ?? "图片记录 · 选择以预览")
        case .fileURL:
            let name = item.fileURLs.first?.lastPathComponent ?? "文件"
            let title = item.fileURLs.count > 1 ? "\(name) 等 \(item.fileURLs.count) 个文件" : name
            return (title, fileSummary)
        case .unknown: return ("剪贴板内容", concise ? "" : "其他剪贴板内容")
        }
    }

    static func textLines(_ preview: String, concise: Bool) -> (title: String, summary: String) {
        let lines = preview.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let title = lines.first ?? "文字内容"
        let summary = lines.dropFirst().first { !concise || $0 != title }
        return (title, summary ?? (concise ? "" : "文字记录"))
    }

    private var fileSummary: String {
        if item.hasPreviousCopies { return "保留上次副本 · 可能与当前文件不同" }
        if !status.uncertain.isEmpty { return "暂时无法确认 · 稍后重试" }
        if status.isInvalid { return item.isProtected ? "文件已失效 · 受保护" : "文件已失效 · 无副本" }
        guard !missing.isEmpty else {
            if preferences.conciseRows { return item.fileURL?.deletingLastPathComponent().path ?? "" }
            return displayPath ?? "文件记录"
        }
        let count = item.fileURLs.count - missing.subtracting(item.copiedFileIndices).count
        let prefix = item.fileURLs.count == 1 ? "原件不可用" : "\(missing.count) 项原件不可用"
        if count == 0 { return "暂时无法确认" }
        return prefix + (count == item.fileURLs.count ? " · 可用副本" : " · 可复制 \(count) 项")
    }
}

private extension ClipboardContentType {
    var displayName: String {
        switch self {
        case .text: "文字"
        case .rtf: "富文本"
        case .image: "图片"
        case .fileURL: "文件"
        case .unknown: "其他"
        }
    }
}

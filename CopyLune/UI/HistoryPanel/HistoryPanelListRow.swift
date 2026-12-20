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
    let entry: HistoryMultiSelection.Entry?
    let isCursor: Bool
    let onToggle: (HistoryMultiSelection.Entry, Bool) -> Void
    let referenceDate: Date
    let shortcutNumber: Int?
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onBeginDrag: (HistoryRow, NSEvent, NSView) -> Bool

    // 悬停只刷新当前行，避免鼠标移动时重新执行整个列表的链接筛选。
    @State private var isHovered = false
    @State private var hoveredTarget: HistoryMultiSelection.Entry?

    private var indicator: HistoryMultiSelection.Entry? { entry ?? hoveredTarget }
    private var checkmark: some View {
        Image(systemName: entry != nil && isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(entry != nil && isSelected ? Color.accentColor : Color.secondary)
            .accessibilityHidden(true)
    }

    @State private var status = FileAvailability()
    private var missing: Set<Int> { status.missing }

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if indicator == .icon { checkmark } else { leadingVisual }
            }
            .frame(width: SpotlightTheme.iconSize, height: SpotlightTheme.iconSize)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if item.isPinned {
                        Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Color.accentColor)
                    }
                    Text(title)
                        .font(SpotlightTheme.titleFont)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if item.isFavorite {
                        Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.yellow)
                    }
                }

                Text(summary)
                    .font(SpotlightTheme.subtitleFont)
                    .foregroundStyle(!missing.isEmpty ? .orange : SpotlightTheme.secondary)
                    .lineLimit(1)
                    .truncationMode(item.originalURLs.isEmpty || !missing.isEmpty ? .tail : .middle)
                    .help(displayPath ?? summary)

                HStack(spacing: 5) {
                    Text(item.sourceAppName.isEmpty ? "未知来源" : item.sourceAppName)
                    Text("·")
                    Text(HistoryRelativeTimeFormatter.string(from: item.timestamp, relativeTo: referenceDate))
                }
                .font(.system(size: 11))
                .foregroundStyle(SpotlightTheme.tertiary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if indicator == .trailing {
                checkmark.frame(width: 24)
            } else if entry == nil, let shortcutNumber {
                Text("⌘\(shortcutNumber)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SpotlightTheme.tertiary)
                    .frame(width: 24)
            } else if preferences.selectFromTrailingEdge && entry == nil {
                Color.clear.frame(width: 24, height: 1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: SpotlightTheme.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: SpotlightTheme.rowRadius, style: .continuous)
                .fill(isSelected ? SpotlightTheme.rowSelected : isHovered ? SpotlightTheme.rowHover : .clear)
        }
        .overlay {
            if isCursor && entry != nil {
                RoundedRectangle(cornerRadius: SpotlightTheme.rowRadius).strokeBorder(Color.accentColor, lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .overlay {
            RowDragSourceView(
                item: item,
                targets: RowSelectionTargets(icon: preferences.selectFromIcon, trailing: preferences.selectFromTrailingEdge,
                                             native: preferences.nativeMultiSelect, active: entry != nil),
                onHover: { inside, target in
                    if inside != isHovered { isHovered = inside }
                    if target != hoveredTarget { hoveredTarget = target }
                },
                onToggle: onToggle,
                onSelect: onSelect,
                onDoubleClick: onDoubleClick,
                onBeginDrag: onBeginDrag
            )
        }
        .onDisappear { isHovered = false; hoveredTarget = nil }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，\(item.sourceAppName)，\(item.type.displayName)，\(summary)")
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

    private var title: String {
        switch item.type {
        case .text, .rtf:
            let firstLine = store.previewText(for: item)?
                .components(separatedBy: .newlines)
                .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return firstLine.flatMap { $0.isEmpty ? nil : $0 } ?? "文字内容"
        case .image: return "图片"
        case .fileURL:
            guard let fileName = item.fileURLs.first?.lastPathComponent else { return "文件" }
            return item.fileURLs.count > 1 ? "\(fileName) 等 \(item.fileURLs.count) 个文件" : fileName
        case .unknown: return "剪贴板内容"
        }
    }

    private var summary: String {
        switch item.type {
        case .text, .rtf:
            let text = store.previewText(for: item) ?? ""
            let firstLine = text.components(separatedBy: .newlines).first ?? ""
            if firstLine == title {
                return text.components(separatedBy: .newlines).dropFirst().first ?? "文字记录"
            }
            return firstLine
        case .image:
            if !missing.isEmpty { return "原图已移走或删除 · 仍可复制" }
            return displayPath ?? "图片记录 · 选择以预览"
        case .fileURL:
            if item.hasPreviousCopies { return "保留上次副本 · 可能与当前文件不同" }
            if !status.uncertain.isEmpty { return "暂时无法确认 · 稍后重试" }
            if status.isInvalid { return item.isProtected ? "文件已失效 · 受保护" : "文件已失效 · 无副本" }
            guard !missing.isEmpty else { return displayPath ?? "文件记录" }
            let count = item.fileURLs.count - missing.subtracting(item.copiedFileIndices).count
            let prefix = item.fileURLs.count == 1 ? "原件不可用" : "\(missing.count) 项原件不可用"
            if count == 0 { return "暂时无法确认" }
            return prefix + (count == item.fileURLs.count ? " · 可用副本" : " · 可复制 \(count) 项")
        case .unknown: return "其他剪贴板内容"
        }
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

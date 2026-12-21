//
//  HistoryPanelDetailPane.swift
//  CopyLune
//

import AppKit
import SwiftUI

struct HistoryPanelDetailPane: View {

    @Environment(HistoryStore.self)
    private var store

    @Environment(HistoryPanelViewState.self) private var panel
    @Environment(AppPreferences.self) private var preferences
    @State private var status = FileAvailability()
    private var missing: Set<Int> { status.missing }

    let item: HistoryRow?
    let referenceDate: Date
    let defaultCopyMode: ClipboardCopyMode
    let onCopyDefault: () -> Void
    let onCopyAlternative: () -> Void
    let onTogglePin: () -> Void
    let onToggleFavorite: () -> Void
    let onDelete: () -> Void

    @State
    private var imageThumbnail: NSImage?

    @State
    private var imageLoadFailed = false

    @State
    private var fileThumbnails: [String: NSImage] = [:]

    @State
    private var richTextPreview: RichTextPreviewContent?

    @State
    private var markdownPreviewMode: MarkdownPreviewMode = .rendered

    @Environment(\.panelColors) private var colors

    private var column: Bool { preferences.previewLayout == .column }

    var body: some View {
        Group {
            if let item {
                detail(for: item)
            } else {
                ContentUnavailableView {
                    Label("选择一条记录", systemImage: "doc.on.clipboard")
                } description: {
                    Text("完整内容和操作会显示在这里")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(ReadingSurface(enabled: !column))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, column ? 16 : 18)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .modifier(ReadingSurface(enabled: column))
        .padding(.leading, column ? 6 : 0)
    }

    private func detail(for item: HistoryRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            detailHeader(item)
                .padding(.bottom, column ? 9 : 16)
            if column {
                sourceLine(item).padding(.bottom, 10)
                Divider()
            }

            contentPreview(item)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(ReadingSurface(enabled: !column))

            if let url = item.imageURL {
                if !missing.isEmpty {
                    Label("原图不可用，仍可复制图片", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange).padding(.top, 8)
                }
                if preferences.showImagePaths {
                    HStack {
                        Text(url.path).font(.caption).lineLimit(1).truncationMode(.middle).help(url.path)
                        Spacer(minLength: 0)
                        ImagePathActions(url: url, canReveal: missing.isEmpty)
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }.padding(.top, 8)
                }
            }
            if !column {
                sourceLine(item).padding(.vertical, 14)
            }

            Divider().padding(.top, column && item.imageURL != nil ? 8 : 0)

            actionBar(item)
                .padding(.top, 12)
        }
        .modifier(OriginalFileCheck(item: item, date: referenceDate, status: $status))
        .task(id: item.previewKey) {
            imageLoadFailed = false
            imageThumbnail = nil
            richTextPreview = HistoryPreviewCache.shared.richTextPreview(
                forKey: item.previewKey
            )
            markdownPreviewMode = .rendered

            if item.type == .image, store.cachedThumbnail(for: item) == nil {
                let image = await store.thumbnail(for: item)
                guard isCurrent(item) else { return }
                imageThumbnail = image
                imageLoadFailed = image == nil
                return
            }

            guard item.type == .text || item.type == .rtf,
                  richTextPreview == nil,
                  let record = store.item(id: item.id) else {
                return
            }

            let preview = await RichTextPreviewConverter.convert(
                primaryType: record.type,
                primaryData: record.contentData,
                formats: record.formats
            )

            guard let preview, isCurrent(item) else {
                return
            }

            HistoryPreviewCache.shared.storeRichTextPreview(
                preview,
                forKey: item.previewKey
            )
            richTextPreview = preview
        }
    }

    private func isCurrent(_ item: HistoryRow) -> Bool {
        !Task.isCancelled && store.rows.contains { $0.id == item.id && $0.previewKey == item.previewKey }
    }

    private func detailHeader(_ item: HistoryRow) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: item.type.symbolName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(colors.accent)
                .frame(width: 32, height: 32)
                .background(colors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.type.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(colors.ink)
                Text(detailSubtitle(item))
                    .font(.caption)
                    .foregroundStyle(colors.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .foregroundStyle(colors.accent)
                    .help("已固定")
            }
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(colors.favorite)
                    .help("已收藏")
            }
        }
    }

    @ViewBuilder
    private func contentPreview(_ item: HistoryRow) -> some View {
        switch item.type {
        case .text, .rtf:
            textPreview(item)

        case .image:
            imagePreview(item)

        case .fileURL:
            filePreview(item.fileURLs, copies: item.copiedFileIndices)

        case .unknown:
            ContentUnavailableView(
                "无法预览此内容",
                systemImage: "questionmark.square.dashed",
                description: Text("仍可尝试复制这条剪贴板记录")
            )
        }
    }

    @ViewBuilder
    private func textPreview(_ item: HistoryRow) -> some View {
        let content = store.fullText(for: item) ?? "无法读取文字内容"
        let previewContent = String(content.prefix(RichTextPreviewConverter.maximumCharacters))

        if let richTextPreview = richTextPreview ?? HistoryPreviewCache.shared.richTextPreview(forKey: item.previewKey) {
            RichTextPreviewView(
                attributedString: richTextPreview.attributedString
            )
        } else if MarkdownDetector.resemblesMarkdown(previewContent) {
            MarkdownPreviewView(
                source: previewContent,
                mode: $markdownPreviewMode
            )
        } else {
            RichTextPreviewView(
                attributedString: plainPreviewText(
                    previewContent,
                    sourceApp: item.sourceAppName
                )
            )
        }
    }

    @ViewBuilder
    private func imagePreview(_ item: HistoryRow) -> some View {
        let thumbnail = store.cachedThumbnail(for: item) ?? imageThumbnail

        ZStack {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
            } else if imageLoadFailed {
                ContentUnavailableView(
                    "图片无法预览",
                    systemImage: "photo",
                    description: Text("图片记录仍保存在历史中")
                )
            } else {
                ProgressView()
                    .controlSize(.regular)
            }
        }
    }

    private func filePreview(_ fileURLs: [URL], copies: Set<Int>) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(fileURLs.enumerated()), id: \.offset) { index, url in
                    HStack(spacing: 12) {
                        fileThumbnail(for: url).frame(width: 48, height: 42)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(url.lastPathComponent)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text(url.deletingLastPathComponent().path)
                                .truncationMode(.middle).help(url.path)
                                .font(.caption)
                                .foregroundStyle(colors.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)

                        if item?.hasPreviousCopies == true, copies.contains(index) {
                            Text("上次副本").font(.caption).foregroundStyle(.orange)
                        } else if let item, status.isInvalid || status.uncertain.contains(index) && !copies.contains(index) {
                            Button(status.isInvalid ? "已失效" : "重新检查") {
                                panel.inspectFile(item, explicit: true)
                            }.controlSize(.small).help("检查这条记录的文件状态")
                        } else if status.uncertain.contains(index) {
                            Text(copies.contains(index) ? "可用副本" : "暂无法确认").font(.caption).foregroundStyle(colors.secondary)
                        } else if missing.contains(index) {
                            Text(copies.contains(index) ? "仅副本" : "已失效").font(.caption)
                                .foregroundStyle(.orange)
                                .help("原件已移动、删除或暂时无法访问")
                        }
                    }
                    .padding(.vertical, 9)

                    if url != fileURLs.last {
                        Divider()
                    }
                }
            }
            .padding(.horizontal, column ? 0 : 16)
            .padding(.vertical, 7)
        }
        .modifier(PanelScrollIndicator())
        .task(id: item?.previewKey) {
            fileThumbnails.removeAll()
            await loadFileThumbnails(for: fileURLs)
        }
    }

    @ViewBuilder
    private func fileThumbnail(for url: URL) -> some View {
        if let thumbnail = fileThumbnails[url.path] {
            Image(nsImage: thumbnail)
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 42)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .scaledToFit()
                .frame(width: 38, height: 38)
        }
    }

    private func loadFileThumbnails(for fileURLs: [URL]) async {
        for url in fileURLs.prefix(12) where fileThumbnails[url.path] == nil {
            guard let item, isCurrent(item) else { return }
            if let thumbnail = await FileThumbnailService.shared.thumbnail(for: url) {
                guard isCurrent(item) else { return }
                fileThumbnails[url.path] = thumbnail
            }
        }
    }

    private func sourceLine(_ item: HistoryRow) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: HistoryPreviewCache.shared.sourceIcon(
                bundleID: item.sourceBundleID,
                fallbackDescription: item.sourceAppName
            ))
            .resizable()
            .scaledToFit()
            .frame(width: 18, height: 18)

            Text(item.sourceAppName.isEmpty ? "未知来源" : item.sourceAppName)
                .lineLimit(1)

            Spacer()

            Text(
                HistoryRelativeTimeFormatter.string(
                    from: item.timestamp,
                    relativeTo: referenceDate
                )
            )
            .foregroundStyle(colors.secondary)
        }
        .font(.caption)
    }

    private func actionBar(_ item: HistoryRow) -> some View {
        HStack(spacing: 8) {
            Button(action: onCopyDefault) {
                Label("复制", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            if item.supportsPlainText {
                let alternativeMode = defaultCopyMode.alternative
                Button(action: onCopyAlternative) {
                    Label(alternativeMode.title, systemImage: alternativeMode == .plainText ? "textformat" : "doc.richtext")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            Spacer(minLength: 2)

            Button(action: onTogglePin) {
                Label(item.isPinned ? "取消固定" : "固定", systemImage: item.isPinned ? "pin.fill" : "pin")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .help(item.isPinned ? "取消固定" : "固定到历史顶部")

            Button(action: onToggleFavorite) {
                Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "star.fill" : "star")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .foregroundStyle(item.isFavorite ? colors.favorite : colors.secondary)
            .help(item.isFavorite ? "取消收藏" : "收藏这条记录")

            Button(role: .destructive, action: onDelete) {
                Label("删除", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .help("删除记录")
        }
    }

    private func detailSubtitle(_ item: HistoryRow) -> String {
        switch item.type {
        case .text, .rtf:
            let count = store.fullText(for: item)?.count ?? 0
            return "\(count) 个字符"
        case .image:
            return "剪贴板图片"
        case .fileURL:
            return "\(item.fileURLs.count) 个文件"
        case .unknown:
            return "剪贴板内容"
        }
    }

    private func plainPreviewText(
        _ content: String,
        sourceApp: String
    ) -> NSAttributedString {
        let appName = sourceApp.localizedLowercase
        let firstLines = content.prefix(20_000).components(separatedBy: .newlines).prefix(12)
        let codeMarkers = ["func ", "class ", "struct ", "import ", "let ", "var "]
        let resemblesCode = appName.contains("xcode")
            || firstLines.contains { line in
                codeMarkers.contains(where: line.contains)
                    || line.contains("{")
                    || line.contains("};")
            }
        let font = resemblesCode
            ? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            : NSFont.systemFont(ofSize: 13)

        return NSAttributedString(
            string: content,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor
            ]
        )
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

    var symbolName: String {
        switch self {
        case .text, .rtf: "text.alignleft"
        case .image: "photo"
        case .fileURL: "doc.on.doc"
        case .unknown: "questionmark.square"
        }
    }
}

private struct ReadingSurface: ViewModifier {
    @Environment(\.panelColors) private var colors
    let enabled: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: enabled ? 13 : 0, style: .continuous)
        content
            .background(enabled ? colors.reading : .clear, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(enabled ? colors.border : .clear, lineWidth: 0.75)
                .allowsHitTesting(false))
    }
}

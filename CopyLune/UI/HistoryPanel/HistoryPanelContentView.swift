//
//  HistoryPanelContentView.swift
//  CopyLune
//

import AppKit
import SwiftData
import SwiftUI

enum HistoryPanelLayout {
    static let width: CGFloat = 680
    static let height: CGFloat = 620
    static let focusedListWidth: CGFloat = 276
    static let contentWidth = width - 2 * SpotlightTheme.panelPadding
    static let detailWidth = contentWidth - focusedListWidth
    static let detailDividerWidth: CGFloat = 1
    static let searchHeight: CGFloat = 40
    static let searchInset: CGFloat = 10
    static let clearButtonSize: CGFloat = 28
    static let searchBottomGap: CGFloat = 10

    enum HeaderTarget { case edge, search, clear, content }

    static func headerTarget(at point: CGPoint, size: CGSize, hasQuery: Bool) -> HeaderTarget {
        let top = size.height - point.y
        let padding = SpotlightTheme.panelPadding
        if top < padding { return .edge }
        if top >= padding + searchHeight + searchBottomGap { return .content }
        let clear = CGRect(x: size.width - padding - searchInset - clearButtonSize,
                           y: padding + (searchHeight - clearButtonSize) / 2,
                           width: clearButtonSize, height: clearButtonSize)
        return hasQuery && clear.contains(CGPoint(x: point.x, y: top)) ? .clear : .search
    }
}

struct HistoryPanelContentView: View {

    @Bindable var viewState: HistoryPanelViewState

    let preferences: AppPreferences
    let onDelete: (HistoryRow) -> Void
    let onUndoDelete: () -> Void
    let onTogglePin: (HistoryRow) -> Void
    let onToggleFavorite: (HistoryRow) -> Void
    let onChoose: (HistoryRow, ClipboardCopyMode) -> Bool
    let onClose: () -> Void
    let onBeginDrag: (HistoryRow, NSEvent, NSView) -> Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var colors: PanelColors { PanelColors(preferences.panelPalette, scheme: scheme, contrast: contrast) }
    @Environment(HistoryStore.self) private var store

    private var showsGrid: Bool {
        viewState.selectedTypeFilter == .app && viewState.selectedAppBundleID == nil
    }

    private var showsPreview: Bool { viewState.showsPreview(preferences.previewMode) }

    var body: some View {
        GeometryReader { geometry in
            panelContent(size: geometry.size)
        }
    }

    private func panelContent(size: CGSize) -> some View {
        SpotlightPanel {
            VStack(spacing: 0) {
                SearchBar(
                    text: $viewState.searchText,
                    focusRequest: viewState.searchFocusRequest,
                    searchingApps: showsGrid
                )

                ScrollView(.horizontal) {
                    SpotlightFilterBar(panel: viewState)
                        .frame(width: max(HistoryPanelLayout.contentWidth, size.width - 2 * SpotlightTheme.panelPadding))
                }
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                // Hidden windows must not keep rebuilding the list or fetching previews on copy.
                if !viewState.isPresented {
                    Spacer()
                } else if showsGrid {
                    SourceAppGrid()
                } else {
                    if viewState.selectedTypeFilter == .app {
                        appHeader
                    }
                    GeometryReader { geometry in
                        records(size: geometry.size)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .environment(\.panelColors, colors)
        .tint(colors.accent)
        .environment(viewState)
        .environment(preferences)
        .onChange(of: preferences.previewMode) { viewState.previewOverride = nil }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let noticeMessage = viewState.noticeMessage {
                    PanelNoticeBanner(message: noticeMessage)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if viewState.undoCount > 0 && !viewState.selection.active {
                    UndoDeleteBanner(count: viewState.undoCount, onUndo: onUndoDelete)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, viewState.selection.active ? 64 : 14)
        }
        .disabled(viewState.filePrompt != nil || viewState.deletePrompt != nil)
        .accessibilityHidden(viewState.filePrompt != nil || viewState.deletePrompt != nil)
        .overlay {
            if let prompt = viewState.deletePrompt {
                BatchDeleteDialog(prompt: prompt, panel: viewState)
            } else if let prompt = viewState.filePrompt, let cleanup = viewState.cleanup {
                FileCleanupDialog(prompt: prompt, panel: viewState, cleanup: cleanup).id(prompt.id)
            }
        }
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.25),
            value: viewState.undoCount > 0
        )
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.25),
            value: viewState.noticeMessage
        )
    }

    private func records(size: CGSize) -> some View {
        let horizontal = size.width >= HistoryPanelLayout.contentWidth
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let detailWidth = horizontal ? HistoryPanelLayout.detailWidth : size.width
        let detailHeight = horizontal ? size.height : min(280, size.height * 0.55)
        let listWidth = horizontal && showsPreview ? HistoryPanelLayout.focusedListWidth : size.width
        let listHeight = !horizontal && showsPreview ? size.height - detailHeight : size.height

        return layout {
            HistoryListView(
                searchText: viewState.searchText,
                section: viewState.selectedSection,
                typeFilter: viewState.selectedTypeFilter,
                selectedAppBundleID: viewState.selectedAppBundleID,
                selectedItemID: $viewState.selectedItemID,
                commandRequest: viewState.commandRequest,
                defaultCopyMode: preferences.defaultCopyMode,
                onDelete: onDelete,
                onTogglePin: onTogglePin,
                onToggleFavorite: onToggleFavorite,
                onChoose: onChoose,
                onCopyFailure: { item in
                    copyFailed(item)
                },
                onClose: onClose,
                onBeginDrag: onBeginDrag,
                isListFocused: viewState.isListFocused,
                onFocusList: { viewState.focusList() }
            )
            .id(viewState.presentationID)
            .frame(width: listWidth, height: listHeight)

            // 横向分栏保持预览宽度；窄窗口改为上下排列，避免操作按钮越界。
            ZStack(alignment: .trailing) {
                if showsPreview {
                    previewPane(horizontal: horizontal)
                        .frame(width: detailWidth, height: detailHeight)
                        .transition(.opacity)
                }
            }
            .frame(width: horizontal && !showsPreview ? 0 : detailWidth,
                   height: !horizontal && !showsPreview ? 0 : detailHeight, alignment: .trailing)
            .clipped()
            .overlay(alignment: horizontal ? .leading : .top) {
                Rectangle()
                    .fill(SpotlightTheme.separator)
                    .frame(width: horizontal ? HistoryPanelLayout.detailDividerWidth : nil,
                           height: horizontal ? nil : HistoryPanelLayout.detailDividerWidth)
                    .opacity(showsPreview && preferences.previewLayout == .card ? 1 : 0)
            }
            .allowsHitTesting(showsPreview)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: showsPreview ? 0.20 : 0.16), value: showsPreview)
    }

    private func previewPane(horizontal: Bool) -> some View {
        TimelineView(.everyMinute) { context in
            let detail = selectedDetailItem
            HistoryPanelDetailPane(
                item: detail,
                referenceDate: context.date,
                defaultCopyMode: preferences.defaultCopyMode,
                onCopyDefault: {
                    chooseSelected(mode: preferences.defaultCopyMode)
                },
                onCopyAlternative: {
                    chooseSelected(mode: preferences.defaultCopyMode.alternative)
                },
                onTogglePin: {
                    if let selectedDetailItem {
                        onTogglePin(selectedDetailItem)
                    }
                },
                onToggleFavorite: {
                    if let selectedDetailItem {
                        onToggleFavorite(selectedDetailItem)
                    }
                },
                onDelete: {
                    if let selectedDetailItem {
                        onDelete(selectedDetailItem)
                    }
                }
            )
            // Isolate all async preview state, including file status and Markdown mode, by content.
            .id(detail.map { $0.id.uuidString + ":" + $0.previewKey })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(horizontal ? .leading : .top, HistoryPanelLayout.detailDividerWidth)
    }

    private var appHeader: some View {
        let app = sourceApps.first { $0.id == viewState.selectedAppBundleID }
        return HStack(spacing: 8) {
            Button("全部应用", systemImage: "chevron.left") { viewState.openApp(nil) }
                .buttonStyle(.plain).foregroundStyle(colors.accent).help("返回应用网格 (Esc)")
            if let app {
                Image(nsImage: app.icon).resizable().frame(width: 22, height: 22)
                Text(app.name).fontWeight(.medium).lineLimit(1)
                Text("\(app.count) 条").foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(.horizontal, 12).frame(height: 38)
    }

    private var sourceApps: [SourceApp] { SourceApp.grouped(viewState.selectedSection.rows(in: store.rows)) }

    private var selectedDetailItem: HistoryRow? {
        guard let selectedItemID = viewState.selectedItemID else {
            return nil
        }

        return store.rows.first { row in
            row.id == selectedItemID
                && viewState.selectedSection.includes(row, type: viewState.selectedTypeFilter,
                                                      app: viewState.selectedAppBundleID)
                && (viewState.selectedTypeFilter != .link || store.linkFlag(for: row) == true)
                && (viewState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || HistorySearch.matches(
                        row,
                        query: viewState.searchText.trimmingCharacters(in: .whitespacesAndNewlines),
                        fullText: store.fullText(for:)
                    ))
        }
    }

    private func chooseSelected(mode: ClipboardCopyMode) {
        guard let selectedDetailItem else {
            return
        }

        guard onChoose(selectedDetailItem, mode) else {
            copyFailed(selectedDetailItem)
            return
        }

        onClose()
    }

    private func copyFailed(_ item: HistoryRow) {
        if item.type == .fileURL, viewState.cleanup?.available == true {
            viewState.inspectFile(item, explicit: true)
        } else {
            viewState.showNotice(copyFailureMessage(for: item))
        }
    }

    private func copyFailureMessage(for item: HistoryRow) -> String {
        switch item.type {
        case .fileURL: "复制失败：文件可能已被移动或删除。"
        case .image: "复制失败：图片内容可能已损坏。"
        case .text, .rtf, .unknown: "复制失败：内容可能已失效。"
        }
    }
}

private struct BatchDeleteDialog: View {
    let prompt: HistoryManager.DeleteConfirmation
    let panel: HistoryPanelViewState

    var body: some View {
        ZStack {
            Color.black.opacity(0.24).contentShape(Rectangle()).onTapGesture {}
            VStack(alignment: .leading, spacing: 12) {
                Label("删除所选的 \(prompt.ids.count) 条记录？", systemImage: "trash").font(.headline)
                if prompt.protectedCount > 0 {
                    Text("其中有 \(prompt.protectedCount) 条已固定或收藏。")
                }
                if !prompt.canUndo {
                    Text("超过撤销上限（20 条或 64 MiB），这次删除无法撤销。")
                        .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                Text("只删除历史记录，不清空系统剪贴板、备份或原文件。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("取消") { panel.deletePrompt = nil }.keyboardShortcut(.defaultAction)
                    Spacer()
                    Button("删除 \(prompt.ids.count) 条", role: .destructive) { panel.removeSelected(confirmed: prompt) }
                }
            }
            .padding(22).frame(maxWidth: 408)
            .background(.regularMaterial, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.2), radius: 20, y: 6)
            .padding(.horizontal, 16)
        }
    }
}

private struct PanelNoticeBanner: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.callout)
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().stroke(.primary.opacity(0.12), lineWidth: 1) }
    }
}

#Preview {
    let container = try! ModelContainer(
        for: HistoryItem.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )

    HistoryPanelContentView(
        viewState: HistoryPanelViewState(),
        preferences: AppPreferences(),
        onDelete: { _ in },
        onUndoDelete: {},
        onTogglePin: { _ in },
        onToggleFavorite: { _ in },
        onChoose: { _, _ in true },
        onClose: {},
        onBeginDrag: { _, _, _ in false }
    )
    .environment(HistoryStore(modelContext: container.mainContext))
    .padding(40)
}

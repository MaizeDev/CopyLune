//
//  HistoryStore.swift
//  CopyLune
//

import AppKit
import Foundation
import Observation
import OSLog
import SwiftData

private let storeLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "CopyLune",
    category: "HistoryStore"
)

/// 界面读取历史记录的唯一入口。
///
/// 它持有一份轻量的 `HistoryRow` 列表（按时间从新到旧），
/// 界面只观察这份列表，不再直接使用 SwiftData 的 `@Query` 和 `HistoryItem`。
/// 列表只由 `HistoryManager` 在数据库修改成功之后通过下面的方法更新。
///
/// 需要文字预览、缩略图或原始记录时，才用 `id` 回到数据库里按需读取。
@Observable
@MainActor
final class HistoryStore {

    /// 全部历史记录，按时间从新到旧。
    private(set) var rows: [HistoryRow] = [] {
        didSet { revision &+= 1 }
    }
    private(set) var revision = 0

    @ObservationIgnored
    private let modelContext: ModelContext

    @ObservationIgnored var onChange: ((Set<UUID>) -> Void)?
    @ObservationIgnored private var links: [String: Bool] = [:]

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Updating rows (called by HistoryManager)

    /// 从数据库重新读取全部记录。只在启动时使用。
    @discardableResult
    func reload() -> Bool {
        let descriptor = FetchDescriptor<HistoryItem>(
            sortBy: [
                SortDescriptor(
                    \HistoryItem.timestamp,
                    order: .reverse
                )
            ]
        )

        do {
            links.removeAll()
            // Keep the complete row index, but don't retain an array of every model and
            // its external data while decoding paths and indexing legacy file copies.
            var loaded: [HistoryRow] = []
            let canIndexFiles = !modelContext.hasChanges
            try modelContext.enumerate(descriptor, batchSize: 128, allowEscapingMutations: true) { item in
                if canIndexFiles, item.type == .fileURL, HistoryFiles.Index.decode(item.fileCopyIndex) == nil {
                    item.fileCopyIndex = HistoryFiles.Index(item.formatsData).encoded
                }
                loaded.append(indexedRow(item))
            }
            rows = loaded
            if canIndexFiles && modelContext.hasChanges {
                do { try modelContext.save() } catch { modelContext.rollback() }
            }
            scheduleBackfill()
            return true
        } catch {
            storeLogger.error(
                "读取剪贴板历史失败：\(error.localizedDescription, privacy: .private)"
            )
            rows = []
            return false
        }
    }

    /// 新增或更新一条记录，并放到按时间排序的正确位置。
    func upsert(_ item: HistoryItem) {
        let row = indexedRow(item)

        if let old = rows.first(where: { $0.id == row.id }), old.previewKey != row.previewKey {
            HistoryPreviewCache.shared.remove(old)
        }
        rows.removeAll { $0.id == row.id }

        let index = rows.firstIndex { $0.timestamp < row.timestamp }
            ?? rows.endIndex

        rows.insert(row, at: index)
        onChange?([row.id])
    }

    func appendImported(_ items: [HistoryItem]) {
        rows = (rows + items.map(indexedRow)).sorted { $0.timestamp > $1.timestamp }
        onChange?(Set(items.map(\.id)))
    }

    func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else {
            return
        }

        var removedFiles = false
        for row in rows where ids.contains(row.id) {
            links[row.contentHash] = nil
            HistoryPreviewCache.shared.remove(row)
            if row.type == .image { ImageThumbnailService.shared.remove(row.contentHash) }
            if row.type == .fileURL { removedFiles = true }
        }
        if removedFiles { FileThumbnailService.shared.removeAll() }
        rows.removeAll { ids.contains($0.id) }
        onChange?(ids)
    }

    func removeAll() {
        backfill?.cancel()
        links.removeAll()
        HistoryPreviewCache.shared.removeAll()
        ImageThumbnailService.shared.removeAll()
        FileThumbnailService.shared.removeAll()
        let ids = Set(rows.map(\.id))
        rows = []
        onChange?(ids)
    }

    /// 重新读取指定记录的状态（比如固定、收藏发生了变化）。时间没变，所以不需要重新排序。
    func refresh(ids: [UUID]) {
        defer { if !ids.isEmpty { onChange?(Set(ids)) } }
        for id in ids {
            guard let index = rows.firstIndex(where: { $0.id == id }) else {
                continue
            }

            do {
                if let item = try fetchItem(id: id) {
                    rows[index] = HistoryRow(item: item)
                } else {
                    remove(ids: [id])
                }
            } catch {
                storeLogger.error("刷新历史记录失败，保留原列表")
            }
        }
    }

    // MARK: - On-demand access

    /// 按 id 取回原始记录。只在需要读取内容或执行操作时使用，不要长期持有。
    func item(id: UUID) -> HistoryItem? {
        try? fetchItem(id: id)
    }

    func fetchItem(id: UUID) throws -> HistoryItem? {
        let targetID = id

        var descriptor = FetchDescriptor<HistoryItem>(
            predicate: #Predicate<HistoryItem> { item in
                item.id == targetID
            }
        )

        descriptor.fetchLimit = 1

        return try modelContext.fetch(descriptor).first
    }

    /// 卡片上显示的文字预览。只有文字和富文本有预览。
    func previewText(for row: HistoryRow) -> String? {
        guard row.supportsPlainText else {
            return nil
        }

        return HistoryPreviewCache.shared.previewText(
            forKey: row.contentHash
        ) {
            item(id: row.id)?.textContent
        }
    }

    private func indexedRow(_ item: HistoryItem) -> HistoryRow {
        if let flag = item.linkIndex, flag == HistorySearch.linkVersion || flag == -HistorySearch.linkVersion {
            links[item.contentHash] = flag > 0
        }
        return HistoryRow(item: item)
    }

    @ObservationIgnored private var backfill: Task<Void, Never>?

    private func scheduleBackfill() {
        backfill?.cancel()
        let pending = rows.filter { $0.supportsPlainText && links[$0.contentHash] == nil }
        guard !pending.isEmpty else { return }
        backfill = Task(priority: .utility) { [weak self] in
            for start in stride(from: 0, to: pending.count, by: 32) {
                guard !Task.isCancelled, let self else { return }
                let batch = pending[start..<min(start + 32, pending.count)]
                await self.fillLinkIndices(batch)
                await Task.yield()
            }
        }
    }

    func waitForIndexing() async { await backfill?.value }

    private func fillLinkIndices(_ batch: ArraySlice<HistoryRow>) async {
        let ids = batch.map(\.id)
        let descriptor = FetchDescriptor<HistoryItem>(predicate: #Predicate { ids.contains($0.id) })
        guard let items = try? modelContext.fetch(descriptor) else { return }
        let inputs = items.compactMap { item in item.textContent.map { (item.id, item.contentHash, $0) } }
        let indices = await HistorySearch.indexBatch(inputs.map { $0.2 })
        // Never retain a deleted model or commit unrelated changes across the suspension.
        guard !Task.isCancelled, !modelContext.hasChanges,
              let current = try? modelContext.fetch(descriptor) else { return }
        let results = Dictionary(uniqueKeysWithValues: zip(inputs, indices).map { ($0.0.0, ($0.0.1, $0.1)) })
        for item in current {
            guard let (hash, index) = results[item.id], hash == item.contentHash else { continue }
            item.linkIndex = index
            links[hash] = index > 0
        }
        do { try modelContext.save() } catch { modelContext.rollback() }
    }

    func linkFlag(for row: HistoryRow) -> Bool? { links[row.contentHash] }

    func containsLink(_ row: HistoryRow) -> Bool {
        if let flag = linkFlag(for: row) { return flag }
        guard row.supportsPlainText, let text = fullText(for: row) else { return false }
        let found = HistorySearch.containsLink(text)
        links[row.contentHash] = found
        return found
    }

    func prefetchText(_ rows: [HistoryRow]) {
        let cache = HistoryPreviewCache.shared
        let ids = rows.filter { !cache.hasFullText($0.contentHash) }.map(\.id)
        guard !ids.isEmpty else { return }
        let descriptor = FetchDescriptor<HistoryItem>(predicate: #Predicate { ids.contains($0.id) })
        guard let items = try? modelContext.fetch(descriptor) else { return }
        for item in items {
            _ = cache.fullText(forKey: item.contentHash) { item.textContent }
        }
    }

    /// 搜索用的完整文字。文字、富文本和文件类型都有。
    func fullText(for row: HistoryRow) -> String? {
        if row.type == .fileURL { return row.fileURLs.map(\.path).joined(separator: "\n") }
        guard row.type != .image, row.type != .unknown else {
            return nil
        }

        return HistoryPreviewCache.shared.fullText(
            forKey: row.contentHash
        ) {
            item(id: row.id)?.textContent
        }
    }

    /// 只查缓存里已经生成好的缩略图。
    func cachedThumbnail(for row: HistoryRow) -> NSImage? {
        ImageThumbnailService.shared.cachedThumbnail(
            forKey: row.contentHash
        )
    }

    /// 取图片缩略图，没有缓存时在后台生成。
    func thumbnail(for row: HistoryRow) async -> NSImage? {
        if let cached = cachedThumbnail(for: row) {
            return cached
        }

        guard let data = item(id: row.id)?.contentData else {
            return nil
        }

        return await ImageThumbnailService.shared.thumbnail(
            forKey: row.contentHash,
            data: data
        )
    }
}

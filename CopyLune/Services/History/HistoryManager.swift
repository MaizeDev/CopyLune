//
//  HistoryManager.swift
//  CopyLune
//
//  Created by wheat on 8/6/26.
//


import Foundation
import OSLog
import SwiftData

private let historyLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "CopyLune",
    category: "History"
)

/// 负责修改数据库（增、删、固定、收藏、清理）。
///
/// 每次修改成功后，会同步更新 `store` 里的轻量记录列表，
/// 界面只观察 `store`，不直接接触数据库里的对象。
@MainActor
final class HistoryManager {

    static let maximumPinnedItemCount = 3

    enum AddResult {
        case inserted(HistoryItem)
        case updatedExisting(HistoryItem)
        case failed
    }

    // MARK: - Properties

    /// 界面读取历史记录的数据来源。
    let store: HistoryStore
    let initialLoadSucceeded: Bool
    let storeURL: URL?

    private let modelContext: ModelContext
    private let maximumUnpinnedItemCount: () -> Int
    private let retentionDays: () -> Int

    // MARK: - Initialization

    init(
        modelContainer: ModelContainer,
        maximumUnpinnedItemCount: @escaping () -> Int = { 1_000 },
        retentionDays: @escaping () -> Int = { 0 },
        saveImportLimit: ((Int) -> Bool)? = nil
    ) {
        let context = modelContainer.mainContext

        let configuration = modelContainer.configurations.first
        self.storeURL = configuration?.isStoredInMemoryOnly == false ? configuration?.url : nil
        self.modelContext = context
        self.maximumUnpinnedItemCount = maximumUnpinnedItemCount
        self.retentionDays = retentionDays
        self.saveImportLimit = saveImportLimit
        self.store = HistoryStore(modelContext: context)

        self.initialLoadSucceeded = store.reload()
        if initialLoadSucceeded {
            recoverLimit()
            normalizePinnedItems()
        }
    }

    private let saveImportLimit: ((Int) -> Bool)?
    private var importing = false
    private(set) var limitRecoveryPending = false

    private func recoverLimit() {
        guard let storeURL else { return }
        let url = PendingImportLimit.url(for: storeURL)
        do {
            let data = try Data(contentsOf: url)
            let receipt = try JSONDecoder().decode(PendingImportLimit.self, from: data)
            let evidenceIDs = receipt.evidenceIDs
            // Absence is ambiguous: the save may not have committed, or its records
            // may have been deleted later. Never discard the receipt in that case.
            guard store.rows.contains(where: { evidenceIDs.contains($0.id) }),
                  saveImportLimit?(max(receipt.limit, maximumUnpinnedItemCount())) == true else {
                throw LegacyImportError.pending
            }
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileReadNoSuchFile { return }
        catch { limitRecoveryPending = true }
    }

    func reviewImport(from source: URL) async throws -> LegacyImportReview {
        try await prepareImport(from: source, canImport: { true }).review
    }

    private func prepareImport(from source: URL, canImport: () -> Bool) async throws
        -> (items: [HistoryItemSnapshot], review: LegacyImportReview) {
        guard !limitRecoveryPending else { throw LegacyImportError.pending }
        guard !importing, initialLoadSucceeded, let storeURL, storeURL != source, canImport()
        else { throw LegacyImportError.unavailable }
        importing = true
        defer { importing = false }
        let revision = store.revision
        let limit = maximumUnpinnedItemCount()
        let days = retentionDays()
        let records = try await LegacyHistoryImport.load(from: source, destination: storeURL, rows: store.rows)
        try Task.checkCancellation()
        guard revision == store.revision, !modelContext.hasChanges, canImport(),
              limit == maximumUnpinnedItemCount(), days == retentionDays() else { throw LegacyImportError.changed }
        return try LegacyHistoryImport.batch(records: records, rows: store.rows, revision: revision, limit: limit, days: days)
    }

    func importLegacyHistory(
        from source: URL, approval: (review: LegacyImportReview, limit: Int)? = nil,
        canImport: () -> Bool = { true }
    ) async throws -> Int {
        let batch = try await prepareImport(from: source, canImport: canImport)
        guard let storeURL, batch.review.revision == store.revision, !modelContext.hasChanges,
              batch.review.limit == maximumUnpinnedItemCount(), batch.review.days == retentionDays()
        else { throw LegacyImportError.changed }
        let limit = batch.review.limit
        if let approval, approval.review != batch.review { throw LegacyImportError.changed }
        guard let first = batch.items.first else { return 0 }
        try Task.checkCancellation()
        guard canImport() else { throw LegacyImportError.changed }
        if limit >= 0 && batch.review.count > limit {
            guard let approval, batch.review.options(from: HistoryRetention.countOptions).contains(approval.limit),
                  saveImportLimit != nil
            else { throw LegacyImportError.limit(batch.review) }
            try PendingImportLimit(insertedID: first.id, limit: approval.limit,
                                   insertedIDs: batch.items.map(\.id)).stage(for: storeURL)
        }
        let imported = batch.items.map { $0.makeItem() }
        do {
            for item in imported { modelContext.insert(item) }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            if approval != nil { try? FileManager.default.removeItem(at: PendingImportLimit.url(for: storeURL)) }
            throw error
        }
        store.appendImported(imported)
        if approval != nil {
            recoverLimit()
            if limitRecoveryPending { throw LegacyImportError.pending }
        }
        return imported.count
    }

    // MARK: - Add

    @discardableResult
    func add(capture: ClipboardCapture) -> AddResult {
        do {
            if let existingItem = try fetchItem(
                contentHash: capture.contentHash
            ) {
                existingItem.timestamp = capture.capturedAt
                existingItem.sourceAppName = capture.sourceAppName
                existingItem.sourceBundleID = capture.sourceBundleID

                // 再次复制同样的内容时，用这次的附加格式覆盖旧快照。
                // 否则从另一个应用复制相同文字时，粘贴出来还是上一次的格式。
                if existingItem.type == .fileURL {
                    let types = StoredFormats.types(existingItem.formatsData)
                    if !types.isEmpty, !types.contains(HistoryFiles.previousBatch) {
                        let old = existingItem.formats
                        guard !old.isEmpty, let marked = StoredFormats.encode(old + [
                            StoredFormat(type: HistoryFiles.previousBatch, data: Data())
                        ]) else { throw CocoaError(.fileWriteUnknown) }
                        existingItem.replaceFormats(marked)
                    }
                } else if existingItem.formatsData != capture.formatsData {
                    existingItem.replaceFormats(capture.formatsData)
                }

                try modelContext.save()
                store.upsert(existingItem)
                cleanupIfNeeded()

                return .updatedExisting(existingItem)
            }

            let item = HistoryItem(
                contentData: capture.contentData,
                contentType: capture.contentType,
                timestamp: capture.capturedAt,
                sourceAppName: capture.sourceAppName,
                sourceBundleID: capture.sourceBundleID,
                contentHash: capture.contentHash,
                formatsData: capture.formatsData
            )

            modelContext.insert(item)
            try modelContext.save()
            store.upsert(item)

            cleanupIfNeeded()

            return .inserted(item)
        } catch {
            historyLogger.error(
                "添加剪贴板记录失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
            return .failed
        }
    }

    /// A delayed match must never resurrect a deleted item or change a newer copy.
    func attachMetadata(_ formats: [StoredFormat], id: UUID, capturedAt: Date, source: (name: String, id: String)? = nil) {
        guard let item = store.item(id: id), item.type == .image || item.type == .fileURL,
              item.timestamp == capturedAt, let encoded = StoredFormats.encode(formats) else { return }
        if let previous = item.formatsData {
            // 超限、部分读取失败或任务中断时，整组保留上次成功保存的版本。
            let types = StoredFormats.types(previous)
            guard item.type == .fileURL, types.contains(HistoryFiles.previousBatch),
                  Set(types).subtracting([HistoryFiles.previousBatch]).isSubset(of: formats.map(\.type)) else { return }
        }
        item.replaceFormats(encoded)
        if let source {
            item.sourceAppName = source.name
            item.sourceBundleID = source.id
        }
        do {
            try modelContext.save()
            store.refresh(ids: [id])
        } catch { modelContext.rollback() }
    }

    // MARK: - Fetch

    func fetchItem(contentHash: String) throws -> HistoryItem? {
        let hash = contentHash

        var descriptor = FetchDescriptor<HistoryItem>(
            predicate: #Predicate<HistoryItem> { item in
                item.contentHash == hash
            }
        )

        descriptor.fetchLimit = 1

        return try modelContext.fetch(descriptor).first
    }

    var hasPendingCopies: Bool { !pendingCopies.isEmpty }
    private var pendingCopies: [UUID: Date] = [:]

    func beginCopy(id: UUID, date: Date) { pendingCopies[id] = date }

    func finishCopy(id: UUID, date: Date) {
        if pendingCopies[id] == date { pendingCopies[id] = nil }
    }

    func isSavingCopy(_ row: HistoryRow) -> Bool { pendingCopies[row.id] != nil }

    /// A single save with no suspension between the final model checks and commit.
    func deleteInvalid(_ rows: [HistoryRow], single: Bool,
                       save: (ModelContext) throws -> Void = { try $0.save() }) throws -> (Int, HistoryItemSnapshot?) {
        guard initialLoadSucceeded, !rows.isEmpty, !single || rows.count == 1 else { return (0, nil) }
        let expected = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let type = ClipboardContentType.fileURL.rawValue
        let descriptor = FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.contentType == type })
        var removed = Set<UUID>()
        var snapshot: HistoryItemSnapshot?
        do {
            for item in try modelContext.fetch(descriptor) {
                guard let row = expected[item.id], row.canBeInvalid, !isSavingCopy(row),
                      single || !row.isProtected, item.formatsData == nil, HistoryRow(item: item) == row else { continue }
                if single { snapshot = HistoryItemSnapshot(item: item) }
                removed.insert(item.id)
                modelContext.delete(item)
            }
            guard !removed.isEmpty else { return (0, nil) }
            try save(modelContext)
            store.remove(ids: removed)
            return (removed.count, snapshot)
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    // MARK: - Delete

    /// 删除一条记录。
    /// 成功时返回删除前的完整副本，调用方可以用它来“撤销删除”；失败时返回 nil。
    @discardableResult
    func delete(id: UUID) -> HistoryItemSnapshot? {
        do {
            guard let item = try store.fetchItem(id: id) else {
                store.remove(ids: [id])
                return nil
            }
            let snapshot = HistoryItemSnapshot(item: item)
            modelContext.delete(item)
            try modelContext.save()
            store.remove(ids: [id])

            return snapshot
        } catch {
            historyLogger.error(
                "删除剪贴板记录失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
            return nil
        }
    }

    struct DeleteConfirmation: Equatable {
        let ids: Set<UUID>
        let revision: Int
        let protectedCount: Int
        let canUndo: Bool
    }

    enum DeleteResult {
        case confirm(DeleteConfirmation)
        case deleted([HistoryItemSnapshot])
        case failed
    }

    /// Freeze the selected IDs, not the live search results. Never keep a partial undo group.
    func deleteSelection(_ ids: Set<UUID>, confirmed: DeleteConfirmation? = nil,
                         save: (ModelContext) throws -> Void = { try $0.save() }) -> DeleteResult {
        guard initialLoadSucceeded, !ids.isEmpty, !modelContext.hasChanges else { return .failed }
        if let confirmed, confirmed.revision != store.revision || confirmed.ids != ids { return .failed }
        let targets = store.rows.lazy.filter { ids.contains($0.id) }
        guard targets.count == ids.count else { return .failed }
        let protectedCount = targets.filter(\.isProtected).count
        var canUndo = ids.count <= HistoryItemSnapshot.maximumUndoCount
        var snapshots = [HistoryItemSnapshot]()
        do {
            // Large selections skip payload reads for undo entirely.
            if canUndo && confirmed?.canUndo != false {
                var bytes = 0
                for id in ids {
                    guard let item = try store.fetchItem(id: id) else { return .failed }
                    let snapshot = HistoryItemSnapshot(item: item)
                    bytes += snapshot.byteCount
                    if bytes > HistoryItemSnapshot.maximumUndoBytes {
                        canUndo = false
                        snapshots.removeAll()
                        break
                    }
                    snapshots.append(snapshot)
                }
            } else {
                canUndo = false
            }
            let request = DeleteConfirmation(ids: ids, revision: store.revision,
                                             protectedCount: protectedCount, canUndo: canUndo)
            if (!canUndo || protectedCount > 0) && confirmed != request { return .confirm(request) }

            let ordered = Array(ids)
            for start in stride(from: 0, to: ordered.count, by: 128) {
                let chunk = Array(ordered[start..<min(start + 128, ordered.count)])
                let descriptor = FetchDescriptor<HistoryItem>(predicate: #Predicate { chunk.contains($0.id) })
                let items = try modelContext.fetch(descriptor)
                guard items.count == chunk.count else {
                    modelContext.rollback()
                    return .failed
                }
                for item in items { modelContext.delete(item) }
            }
            try save(modelContext)
            store.remove(ids: ids)
            return .deleted(snapshots)
        } catch {
            modelContext.rollback()
            return .failed
        }
    }

    @discardableResult
    func deleteAll() -> Bool {
        guard initialLoadSucceeded else { return false }
        do {
            let items = try modelContext.fetch(
                FetchDescriptor<HistoryItem>()
            )

            for item in items {
                modelContext.delete(item)
            }

            try modelContext.save()
            store.removeAll()
            return true
        } catch {
            historyLogger.error(
                "清空剪贴板历史失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
            return false
        }
    }

    // MARK: - Restore

    enum RestoreFailure: LocalizedError, Equatable {
        case pins, save

        var errorDescription: String? {
            switch self {
            case .pins: "恢复后会超过 3 条固定记录。请先取消部分固定，再重试撤销。"
            case .save: "恢复失败，已保留撤销记录，请重试。"
            }
        }
    }

    private(set) var restoreFailure: RestoreFailure?

    /// 用删除前的副本恢复一条记录。
    @discardableResult
    func restore(snapshot: HistoryItemSnapshot) -> Bool {
        restore(snapshots: [snapshot])
    }

    /// Commit the whole gesture before publishing any of the restored rows.
    func restore(snapshots: [HistoryItemSnapshot],
                 save: (ModelContext) throws -> Void = { try $0.save() }) -> Bool {
        restoreFailure = nil
        guard initialLoadSucceeded, !snapshots.isEmpty, !modelContext.hasChanges else {
            restoreFailure = .save
            return false
        }
        do {
            let pinnedCount = try modelContext.fetchCount(
                FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.isPinned }))
            var additionalPins = Set<String>()
            for snapshot in snapshots where snapshot.isPinned {
                if try fetchItem(contentHash: snapshot.contentHash)?.isPinned != true {
                    additionalPins.insert(snapshot.contentHash)
                }
            }
            guard pinnedCount + additionalPins.count <= Self.maximumPinnedItemCount else {
                restoreFailure = .pins
                return false
            }

            var restored: [HistoryItem] = []
            for snapshot in snapshots {
                // Merge flags into a newer copy without overwriting its data or timestamp.
                let existing = try fetchItem(contentHash: snapshot.contentHash)
                let item = existing ?? snapshot.makeItem()
                if snapshot.isPinned && existing?.isPinned != true {
                    item.isPinned = true
                    item.pinnedAt = snapshot.pinnedAt ?? .now
                }
                if snapshot.isFavorite && !item.isFavorite {
                    item.isFavorite = true
                    item.favoritedAt = snapshot.favoritedAt ?? .now
                }
                if existing == nil { modelContext.insert(item) }
                restored.append(item)
            }
            try save(modelContext)
            for item in restored { store.upsert(item) }
            return true
        } catch {
            restoreFailure = .save
            historyLogger.error(
                "恢复剪贴板记录失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
            return false
        }
    }

    // MARK: - Pin

    func setPinned(
        _ isPinned: Bool,
        id: UUID
    ) {
        guard let item = store.item(id: id) else {
            return
        }

        do {
            var changedIDs = [id]

            if isPinned && !item.isPinned {
                changedIDs += try trimPinnedItems(
                    keeping: Self.maximumPinnedItemCount - 1
                )
            }

            item.isPinned = isPinned
            item.pinnedAt = isPinned ? .now : nil
            try modelContext.save()

            store.refresh(ids: changedIDs)
        } catch {
            historyLogger.error(
                "修改固定状态失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
        }
    }

    func togglePinned(id: UUID) {
        guard let item = store.item(id: id) else {
            return
        }

        setPinned(!item.isPinned, id: id)
    }

    // MARK: - Favorite

    func setFavorite(
        _ isFavorite: Bool,
        id: UUID
    ) {
        guard let item = store.item(id: id) else {
            return
        }

        do {
            item.isFavorite = isFavorite
            item.favoritedAt = isFavorite ? .now : nil
            try modelContext.save()

            store.refresh(ids: [id])
        } catch {
            historyLogger.error(
                "修改收藏状态失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
        }
    }

    func toggleFavorite(id: UUID) {
        guard let item = store.item(id: id) else {
            return
        }

        setFavorite(!item.isFavorite, id: id)
    }

    // MARK: - Cleanup

    /// 清理多余和过期的普通记录（固定和收藏的永远不会被清理）。
    func cleanupIfNeeded() {
        guard initialLoadSucceeded, !limitRecoveryPending else { return }
        removeExpiredItems()
        removeItemsOverLimit()
    }

    private func removeExpiredItems() {
        let days = retentionDays()

        guard days > 0 else {
            return
        }

        let cutoff = HistoryRetention.cutoff(days: days)

        let predicate = #Predicate<HistoryItem> { item in
            item.isPinned == false
                && item.isFavorite == false
                && item.timestamp < cutoff
        }

        do {
            let expiredItems = try modelContext.fetch(
                FetchDescriptor<HistoryItem>(predicate: predicate)
            )

            guard !expiredItems.isEmpty else {
                return
            }

            let deletedIDs = Set(expiredItems.map(\.id))

            for item in expiredItems {
                modelContext.delete(item)
            }

            try modelContext.save()
            store.remove(ids: deletedIDs)
        } catch {
            historyLogger.error(
                "删除过期记录失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
        }
    }

    private func removeItemsOverLimit() {
        let itemLimit = maximumUnpinnedItemCount()

        guard itemLimit >= 0 else {
            return
        }

        let predicate = #Predicate<HistoryItem> { item in
            item.isPinned == false && item.isFavorite == false
        }

        do {
            // 先只数一下有多少条。没超过上限就直接结束，不需要把记录取出来。
            let totalCount = try modelContext.fetchCount(
                FetchDescriptor<HistoryItem>(predicate: predicate)
            )

            let excess = HistoryRetention.excess(total: totalCount, limit: itemLimit)
            guard excess > 0 else {
                return
            }

            // 超过上限时，只取出最旧的那几条（多出来的部分）。
            var oldestDescriptor = FetchDescriptor<HistoryItem>(
                predicate: predicate,
                sortBy: [
                    SortDescriptor(
                        \HistoryItem.timestamp,
                        order: .forward
                    )
                ]
            )
            oldestDescriptor.fetchLimit = excess

            let excessItems = try modelContext.fetch(oldestDescriptor)
            let deletedIDs = Set(excessItems.map(\.id))

            for item in excessItems {
                modelContext.delete(item)
            }

            try modelContext.save()
            store.remove(ids: deletedIDs)
        } catch {
            historyLogger.error(
                "自动清理历史失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
        }
    }

    private func normalizePinnedItems() {
        do {
            let changedIDs = try trimPinnedItems(
                keeping: Self.maximumPinnedItemCount
            )

            if !changedIDs.isEmpty {
                try modelContext.save()
                store.refresh(ids: changedIDs)
            }
        } catch {
            historyLogger.error(
                "整理固定记录失败：\(error.localizedDescription, privacy: .private)"
            )
            modelContext.rollback()
        }
    }

    /// 把固定记录裁剪到最多 `maximumCount` 条（取消最早固定的）。
    /// 返回被取消固定的记录 id，调用方据此刷新界面。
    @discardableResult
    private func trimPinnedItems(keeping maximumCount: Int) throws -> [UUID] {
        let pinnedItems = try modelContext.fetch(
            FetchDescriptor<HistoryItem>(
                predicate: #Predicate<HistoryItem> { item in
                    item.isPinned == true
                }
            )
        )
        .sorted {
            ($0.pinnedAt ?? $0.timestamp) <
                ($1.pinnedAt ?? $1.timestamp)
        }

        let itemsToUnpin = pinnedItems.prefix(
            max(0, pinnedItems.count - maximumCount)
        )

        for pinnedItem in itemsToUnpin {
            pinnedItem.isPinned = false
            pinnedItem.pinnedAt = nil
        }

        return itemsToUnpin.map(\.id)
    }
}

import Foundation
import CryptoKit
import SwiftData

enum LegacyImportError: LocalizedError {
    case unavailable, changed, expired, pins, limit(LegacyImportReview), pending

    var errorDescription: String? {
        switch self {
        case .unavailable: "无法验证导入文件，请保留原文件。"
        case .changed: "历史或保留策略已变化，请重新确认导入。"
        case .expired: "部分记录已超过保留期限，请先调整“自动删除旧记录”设置。"
        case .pins: "导入后会超过 3 条固定记录，请先减少固定记录。"
        case .limit: "导入后将超过普通记录上限。"
        case .pending: "保留设置未能保存，已暂停自动清理。请检查磁盘空间并重启。"
        }
    }
}

struct LegacyImportReview: Equatable, Identifiable {
    var id: Int { revision }
    let revision: Int
    let limit: Int
    let days: Int
    let count: Int
    let fingerprint: Data

    var additions = 0
    var sourceCount = 0

    func options(from presets: [Int]) -> [Int] { presets.filter { $0 >= count } }
}

/// 在一次 SwiftData 保存前写入。整批 ID 避免首条记录删除后丢失提交证据。
/// 旧凭据只有 insertedID；找不到提交证据时必须保留凭据并暂停清理。
struct PendingImportLimit: Codable {
    let insertedID: UUID
    let limit: Int
    let insertedIDs: [UUID]?

    init(insertedID: UUID, limit: Int, insertedIDs: [UUID]? = nil) {
        self.insertedID = insertedID
        self.limit = limit
        self.insertedIDs = insertedIDs
    }

    var evidenceIDs: Set<UUID> { Set((insertedIDs ?? []) + [insertedID]) }

    static func url(for store: URL) -> URL { store.appendingPathExtension("pending-limit") }

    func stage(for store: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.url(for: store), options: .atomic)
    }
}

enum LegacyHistoryImport {
    static func load(from source: URL, destination: URL, rows: [HistoryRow]) async throws
        -> (items: [HistoryItemSnapshot], count: Int) {
        var ids = Set(rows.map(\.id))
        var hashes = Set(rows.map(\.contentHash))
        func needsImport(_ id: UUID, _ hash: String) -> Bool {
            guard !ids.contains(id), !hashes.contains(hash) else { return false }
            ids.insert(id)
            hashes.insert(hash)
            return true
        }
        if source.pathExtension.lowercased() == HistoryArchive.suffix {
            let records = try await HistoryArchive.read(source, destination: destination)
            return (records.filter { needsImport($0.id, $0.contentHash) }, records.count)
        }
        let staging = try await verifiedCopy(of: source, destination: destination)
        defer { try? FileManager.default.removeItem(at: staging) }
        let copy = staging.appendingPathComponent(source.lastPathComponent)
        let old = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: copy))
        let descriptor = FetchDescriptor<HistoryItem>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        let records = try old.mainContext.fetch(descriptor)
        let items = records.compactMap { item -> HistoryItemSnapshot? in
            guard needsImport(item.id, item.contentHash) else { return nil }
            return HistoryItemSnapshot(item: item, detachExternalData: true)
        }
        return (items, records.count)
    }

    static func batch(records: (items: [HistoryItemSnapshot], count: Int), rows: [HistoryRow],
                      revision: Int, limit: Int, days: Int) throws -> (items: [HistoryItemSnapshot], review: LegacyImportReview) {
        let additions = records.items
        let cutoff = HistoryRetention.cutoff(days: days)
        var count = HistoryRetention.ordinaryCount(rows)
        var pins = rows.count { $0.isPinned }
        for item in additions {
            if item.isPinned { pins += 1 }
            if !item.isPinned && !item.isFavorite {
                count += 1
                if days > 0 && item.timestamp < cutoff { throw LegacyImportError.expired }
            }
        }
        guard pins <= HistoryManager.maximumPinnedItemCount else { throw LegacyImportError.pins }

        var digest = SHA256()
        for item in additions {
            guard let type = ClipboardContentType(rawValue: item.contentType), type != .unknown,
                  item.contentHash == HistoryItem.generateContentHash(data: item.contentData, type: type)
            else { throw LegacyImportError.unavailable }
            digest.update(data: try PropertyListEncoder().encode(item))
        }
        return (additions, LegacyImportReview(revision: revision, limit: limit, days: days,
                                              count: count, fingerprint: Data(digest.finalize()),
                                              additions: additions.count, sourceCount: records.count))
    }

    static var source: URL { ModelConfiguration(schema: Schema([HistoryItem.self])).url }

    @concurrent static func recognized(_ source: URL) async -> Bool {
        guard FileManager.default.fileExists(atPath: source.path) else { return false }
        return (try? HistoryStoreLocation.belongsToHistory(source, root: FileManager.default.temporaryDirectory)) == true
    }

    /// 旧版在迁移后可能重新创建同名文件。仅在用户确认后复制完整文件组。
    @concurrent static func verifiedCopy(of source: URL, destination: URL) async throws -> URL {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            guard try HistoryStoreLocation.belongsToHistory(source, root: folder) else { throw LegacyImportError.unavailable }
            try StoreBackup.copyVerified(source, to: folder)
            try StorageUsage.requireSpace(at: destination.deletingLastPathComponent(),
                                          bytes: 2 * StorageUsage.storeBytes(source))
            guard HistoryStoreLocation.isHistoryCopy(folder.appendingPathComponent(source.lastPathComponent)) else {
                throw LegacyImportError.unavailable
            }
            try Task.checkCancellation()
            return folder
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }
}

//
//  HistoryItemSnapshot.swift
//  CopyLune
//

import Foundation

/// 一条历史记录的完整副本，用于“撤销删除”。
///
/// SwiftData 的模型对象被删除后就失效了，不能再读取。
/// 所以删除之前先把所有字段复制出来，撤销时再用这份副本重新创建记录。
nonisolated struct HistoryItemSnapshot: Identifiable, Codable, Sendable {

    static let maximumUndoCount = 20
    static let maximumUndoBytes = 64 * 1024 * 1024
    var byteCount: Int { contentData.count + (formatsData?.count ?? 0) }

    let id: UUID
    let contentData: Data
    let contentType: String
    let timestamp: Date
    let sourceAppName: String
    let sourceBundleID: String
    let isPinned: Bool
    let pinnedAt: Date?
    let isFavorite: Bool
    let favoritedAt: Date?
    let contentHash: String
    let formatsData: Data?

    @MainActor init(item: HistoryItem, detachExternalData: Bool = false) {
        // An imported snapshot must not retain a file reference into a disposable SwiftData store.
        func owned(_ data: Data) -> Data {
            detachExternalData ? data.withUnsafeBytes { Data($0) } : data
        }
        id = item.id
        contentData = owned(item.contentData)
        contentType = item.contentType
        timestamp = item.timestamp
        sourceAppName = item.sourceAppName
        sourceBundleID = item.sourceBundleID
        isPinned = item.isPinned
        pinnedAt = item.pinnedAt
        isFavorite = item.isFavorite
        favoritedAt = item.favoritedAt
        contentHash = item.contentHash
        formatsData = item.formatsData.map(owned)
    }

    @MainActor func makeItem() -> HistoryItem {
        HistoryItem(
            id: id,
            contentData: contentData,
            contentType: ClipboardContentType(rawValue: contentType) ?? .unknown,
            timestamp: timestamp,
            sourceAppName: sourceAppName,
            sourceBundleID: sourceBundleID,
            isPinned: isPinned,
            pinnedAt: pinnedAt,
            isFavorite: isFavorite,
            favoritedAt: favoritedAt,
            contentHash: contentHash,
            formatsData: formatsData
        )
    }
}

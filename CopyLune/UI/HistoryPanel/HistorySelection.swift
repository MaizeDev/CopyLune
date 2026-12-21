//
//  HistorySelection.swift
//  CopyLune
//

import Foundation

enum HistorySelection {

    static func reconciled(
        _ selectedID: UUID?,
        in itemIDs: [UUID]
    ) -> UUID? {
        guard let selectedID,
              itemIDs.contains(selectedID) else {
            return itemIDs.first
        }

        return selectedID
    }

    static func moving(
        from selectedID: UUID?,
        offset: Int,
        in itemIDs: [UUID]
    ) -> UUID? {
        guard !itemIDs.isEmpty else {
            return nil
        }

        guard let selectedID,
              let currentIndex = itemIDs.firstIndex(of: selectedID) else {
            return itemIDs.first
        }

        let targetIndex = min(
            max(currentIndex + offset, itemIDs.startIndex),
            itemIDs.index(before: itemIDs.endIndex)
        )

        return itemIDs[targetIndex]
    }

    static func item(
        at index: Int,
        in itemIDs: [UUID]
    ) -> UUID? {
        guard itemIDs.indices.contains(index) else {
            return nil
        }

        return itemIDs[index]
    }

    static func afterRemoving(
        _ removedID: UUID,
        from itemIDs: [UUID]
    ) -> UUID? {
        guard let removedIndex = itemIDs.firstIndex(of: removedID) else {
            return reconciled(nil, in: itemIDs)
        }

        let remainingIDs = itemIDs.filter { $0 != removedID }

        guard !remainingIDs.isEmpty else {
            return nil
        }

        let lastRemainingIndex = remainingIDs.index(before: remainingIDs.endIndex)
        let nextIndex = min(removedIndex, lastRemainingIndex)
        return remainingIDs[nextIndex]
    }
}

struct HistoryMultiSelection {
    // 取消全选后仍停留在多选模式，直到用户退出。
    private(set) var active = false
    private(set) var ids: Set<UUID> = []
    private var anchor: UUID?
    private var rangeBase: Set<UUID>?

    mutating func toggle(_ id: UUID) {
        active = true
        if !ids.insert(id).inserted { ids.remove(id) }
        anchor = id
        rangeBase = nil
    }

    mutating func extend(from current: UUID?, to target: UUID, in order: [UUID]) {
        guard let end = order.firstIndex(of: target) else { return }
        active = true
        let start = (anchor ?? current).flatMap { order.firstIndex(of: $0) } ?? end
        anchor = order[start]
        if rangeBase == nil { rangeBase = ids }
        ids = (rangeBase ?? []).union(order[min(start, end)...max(start, end)])
    }

    mutating func selectAll(_ order: [UUID]) {
        active = true
        ids = Set(order)
        anchor = nil
        rangeBase = nil
    }

    mutating func reconcile(with order: [UUID]) {
        guard active else { return }
        guard !order.isEmpty else { self = Self(); return }
        let remaining = Set(order)
        ids.formIntersection(remaining)
        rangeBase?.formIntersection(remaining)
        if let anchor, !remaining.contains(anchor) { self.anchor = nil }
    }
}

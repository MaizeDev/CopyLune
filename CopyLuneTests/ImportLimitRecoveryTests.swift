import SwiftData
import XCTest
@testable import CopyLune

@MainActor
final class ImportLimitRecoveryTests: XCTestCase {
    private func withStore(_ body: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CopyLuneImportRecovery-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        // This sandbox and all of its contents are created only by this test.
        defer {
            if root.resolvingSymlinksInPath() == root { try? fm.removeItem(at: root) }
        }
        try autoreleasepool { try body(root.appendingPathComponent("history.store")) }
    }

    private func seed(_ count: Int, at url: URL) throws -> [UUID] {
        try autoreleasepool {
            let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
            let items = (0..<count).map {
                HistoryItem(contentData: Data("imported \($0)".utf8), contentType: .text,
                            timestamp: Date(timeIntervalSince1970: Double($0)))
            }
            for item in items { db.mainContext.insert(item) }
            try db.mainContext.save()
            return items.map(\.id)
        }
    }

    private func stage(ids: [UUID], at url: URL, legacy: Bool = false) throws {
        var receipt: [String: Any] = ["insertedID": ids[0].uuidString, "limit": 10]
        if !legacy { receipt["insertedIDs"] = ids.map(\.uuidString) }
        try JSONSerialization.data(withJSONObject: receipt)
            .write(to: PendingImportLimit.url(for: url), options: .atomic)
    }

    func testCommittedBatchRecoversAfterFirstImportedRecordWasDeleted() throws {
        for deleteFirst in [false, true] {
            try withStore { url in
                let ids = try seed(8, at: url)
                try stage(ids: ids, at: url)
                if deleteFirst {
                    try autoreleasepool {
                        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
                        let firstID = ids[0]
                        let item = try XCTUnwrap(db.mainContext.fetch(
                            FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.id == firstID })).first)
                        db.mainContext.delete(item)
                        try db.mainContext.save()
                    }
                }
                var limit = 5
                for _ in 0..<2 {
                    try autoreleasepool {
                        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
                        let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { limit },
                            saveImportLimit: { limit = $0; return true })
                        manager.cleanupIfNeeded()
                        XCTAssertEqual(limit, 10)
                        XCTAssertFalse(manager.limitRecoveryPending)
                        XCTAssertEqual(manager.store.rows.count, deleteFirst ? 7 : 8)
                    }
                }
            }
        }
    }

    func testMissingCommitEvidenceKeepsReceiptAndPausesCleanupWithoutRaisingLimit() throws {
        for legacy in [false, true] {
            try withStore { url in
                _ = try seed(7, at: url)
                try stage(ids: [UUID(), UUID()], at: url, legacy: legacy)
                for _ in 0..<2 {
                    try autoreleasepool {
                        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
                        let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { 5 },
                            retentionDays: { 1 }, saveImportLimit: { _ in XCTFail("Uncommitted imports must not raise the limit"); return true })
                        manager.cleanupIfNeeded()
                        XCTAssertTrue(manager.limitRecoveryPending)
                        XCTAssertEqual(manager.store.rows.count, 7)
                        XCTAssertTrue(FileManager.default.fileExists(atPath: PendingImportLimit.url(for: url).path))
                    }
                }
            }
        }
    }

    func testLegacyReceiptRecoversWhenItsRecordStillExists() throws {
        try withStore { url in
            let ids = try seed(8, at: url)
            try stage(ids: ids, at: url, legacy: true)
            let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
            var limit = 5
            let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { limit },
                saveImportLimit: { limit = $0; return true })
            manager.cleanupIfNeeded()
            XCTAssertEqual(limit, 10)
            XCTAssertFalse(manager.limitRecoveryPending)
            XCTAssertEqual(manager.store.rows.count, 8)
        }
    }

    func testFailedPreferenceWriteKeepsBatchProtectedUntilSuccessfulRestart() throws {
        try withStore { url in
            let ids = try seed(8, at: url)
            try stage(ids: ids, at: url)
            try autoreleasepool {
                let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
                let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { 5 },
                    retentionDays: { 1 }, saveImportLimit: { _ in false })
                manager.cleanupIfNeeded()
                XCTAssertTrue(manager.limitRecoveryPending)
                XCTAssertEqual(manager.store.rows.count, 8)
            }
            let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
            var limit = 5
            let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { limit },
                saveImportLimit: { limit = $0; return true })
            manager.cleanupIfNeeded()
            XCTAssertEqual(limit, 10)
            XCTAssertFalse(manager.limitRecoveryPending)
            XCTAssertEqual(manager.store.rows.count, 8)
        }
    }
}

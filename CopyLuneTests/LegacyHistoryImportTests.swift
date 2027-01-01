import SwiftData
import XCTest
@testable import CopyLune

@MainActor
final class LegacyHistoryImportTests: XCTestCase {
    private func write(_ items: [HistoryItem], to url: URL) throws {
        try autoreleasepool {
            let container = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: url))
            for item in items { container.mainContext.insert(item) }
            try container.mainContext.save()
        }
    }

    // Keep the writer alive until its saved files have been copied. Otherwise a
    // delayed SQLite checkpoint can change the WAL during byte verification.
    private func seedClosedStore(_ items: [HistoryItem], at url: URL) throws {
        let directory = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let seed = directory.appendingPathComponent(url.lastPathComponent)
        let writer = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: seed))
        for item in items { writer.mainContext.insert(item) }
        try writer.mainContext.save()
        try withExtendedLifetime(writer) {
            try StoreBackup.copyVerified(seed, to: url.deletingLastPathComponent())
        }
    }

    func testMigrationReusesArchiveOnlyForSameLaunchSchemaUpgrade() throws {
        let fm = FileManager.default
        let name = UUID().uuidString
        let root = fm.temporaryDirectory.appendingPathComponent(name)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name); try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let legacy = root.appendingPathComponent("default.store")
        let app = root.appendingPathComponent("ClipboardHistory")
        let backups = app.appendingPathComponent("Backups")
        try seedClosedStore([HistoryItem(contentData: Data(repeating: 42, count: 2_000_000), contentType: .image)], at: legacy)
        let store = try ModelContainerFactory.prepareStore(legacy: legacy, root: app, defaults: defaults)
        let copies = try fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        XCTAssertEqual(copies.count, 1)
        XCTAssertTrue(try StoreBackup.matches(store, in: XCTUnwrap(copies.first)))
        // A separate launch with an outstanding schema upgrade must still make a safety copy.
        _ = try ModelContainerFactory.prepareStore(legacy: legacy, root: app, defaults: defaults)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: backups.path).count, 2)
    }

    func testOlderAppRecreatesStoreAfterMigration() async throws {
        let fm = FileManager.default
        let name = UUID().uuidString
        let root = fm.temporaryDirectory.appendingPathComponent(name)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? fm.removeItem(at: root)
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let legacy = root.appendingPathComponent("default.store")
        let app = root.appendingPathComponent("ClipboardHistory")
        let existing = UUID()
        let duplicate = Data("duplicate".utf8)
        try seedClosedStore([HistoryItem(id: existing, contentData: duplicate, contentType: .text, isFavorite: true)], at: legacy)
        let current = try HistoryStoreLocation.prepare(legacy: legacy, root: app, defaults: defaults)
        let blob = Data(repeating: 99, count: 2 * 1024 * 1024)
        let added = UUID()
        try seedClosedStore([
            HistoryItem(contentData: duplicate, contentType: .text),
            HistoryItem(id: existing, contentData: Data([1]), contentType: .image),
            HistoryItem(id: added, contentData: blob, contentType: .image, isPinned: true, formatsData: blob)
        ], at: legacy)
        let original = try Data(contentsOf: legacy)
        XCTAssertEqual(try HistoryStoreLocation.prepare(legacy: legacy, root: app, defaults: defaults), current)
        let recognized = await LegacyHistoryImport.recognized(legacy)
        XCTAssertTrue(recognized)
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: current))
        let manager = HistoryManager(modelContainer: db)
        XCTAssertEqual(manager.store.rows.count, 1)
        let count = try await manager.importLegacyHistory(from: legacy)
        XCTAssertEqual(count, 1)
        let repeated = try await manager.importLegacyHistory(from: legacy)
        XCTAssertEqual(repeated, 0)
        XCTAssertEqual(manager.store.rows.count, 2)
        XCTAssertTrue(try XCTUnwrap(manager.store.item(id: existing)).isFavorite)
        let saved = try ModelContext(db).fetch(FetchDescriptor<HistoryItem>())
        let item = try XCTUnwrap(saved.first { $0.id == added })
        XCTAssertTrue(item.isPinned)
        XCTAssertTrue(item.contentData == blob && item.formatsData == blob)
        let reopened = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: current))
        let recovered = try XCTUnwrap(reopened.mainContext.fetch(FetchDescriptor<HistoryItem>()).first { $0.id == added })
        XCTAssertEqual(recovered.contentData, blob)
        XCTAssertEqual(recovered.formatsData, blob)
        XCTAssertTrue(try Data(contentsOf: legacy) == original)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: app.appendingPathComponent("Backups").path).count, 1)
    }

    func testImportRespectsRetentionAndRejectsInvalidSource() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let legacy = root.appendingPathComponent("default.store")
        let current = root.appendingPathComponent("current.store")
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: current))
        db.mainContext.insert(HistoryItem(contentData: Data([1]), contentType: .text))
        try db.mainContext.save()
        var limit = 1
        var days = 0
        let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { limit }, retentionDays: { days })
        try Data([1, 2, 3]).write(to: legacy)
        let recognized = await LegacyHistoryImport.recognized(legacy)
        XCTAssertFalse(recognized)
        do { _ = try await manager.importLegacyHistory(from: legacy); XCTFail() } catch LegacyImportError.unavailable {}
        XCTAssertEqual(try Data(contentsOf: legacy), Data([1, 2, 3]))
        try fm.removeItem(at: legacy)
        try write([HistoryItem(contentData: Data([2]), contentType: .text, timestamp: .distantPast)], to: legacy)
        do { _ = try await manager.importLegacyHistory(from: legacy); XCTFail() } catch LegacyImportError.limit(let review) { XCTAssertEqual(review.count, 2) }
        limit = 2
        days = 7
        do { _ = try await manager.importLegacyHistory(from: legacy); XCTFail() } catch LegacyImportError.expired {}
        XCTAssertEqual(manager.store.rows.count, 1)
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<HistoryItem>()), 1)
        days = 0
        let count = try await manager.importLegacyHistory(from: legacy)
        XCTAssertEqual(count, 1)
        manager.cleanupIfNeeded()
        XCTAssertEqual(manager.store.rows.count, 2)
    }

    func testBrokenBatchRollsBackEarlierInsertions() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let legacy = root.appendingPathComponent("default.store")
        let current = root.appendingPathComponent("current.store")
        try write([
            HistoryItem(contentData: Data([1]), contentType: .text),
            HistoryItem(contentData: Data([2]), contentType: .text, timestamp: .distantPast, contentHash: "mismatch")
        ], to: legacy)
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: current))
        let manager = HistoryManager(modelContainer: db)
        do { _ = try await manager.importLegacyHistory(from: legacy); XCTFail() } catch LegacyImportError.unavailable {}
        XCTAssertFalse(db.mainContext.hasChanges)
        XCTAssertTrue(manager.store.rows.isEmpty)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<HistoryItem>()), 0)
        let memory = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let temporary = HistoryManager(modelContainer: memory)
        XCTAssertNil(temporary.storeURL)
        do { _ = try await temporary.importLegacyHistory(from: legacy); XCTFail() } catch LegacyImportError.unavailable {}
    }
}

extension LegacyHistoryImportTests {
    func testOverflowConfirmationAndInterruptedPreferences() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("legacy.store")
        let target = root.appendingPathComponent("main.store")
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: target))
        try write((0..<8).map { HistoryItem(contentData: Data([$0]), contentType: .text) }, to: source)
        var limit = 5
        let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { limit }, saveImportLimit: { _ in false })
        let review: LegacyImportReview
        do { _ = try await manager.importLegacyHistory(from: source); return XCTFail() }
        catch LegacyImportError.limit(let batch) { review = batch }
        XCTAssertEqual(review.count - review.limit, 3)
        XCTAssertEqual(review.options(from: AppPreferences.historyCountOptions).first, 10)
        XCTAssertEqual(limit, 5)
        XCTAssertTrue(manager.store.rows.isEmpty)
        limit = 10
        do { _ = try await manager.importLegacyHistory(from: source, approval: (review, 10)); XCTFail() }
        catch LegacyImportError.changed {}
        limit = 5
        do { _ = try await manager.importLegacyHistory(from: source, approval: (review, 10)); XCTFail() }
        catch LegacyImportError.pending {}
        let pending = try JSONDecoder().decode(PendingImportLimit.self,
            from: Data(contentsOf: PendingImportLimit.url(for: target)))
        XCTAssertEqual(Set(try XCTUnwrap(pending.insertedIDs)), Set(manager.store.rows.map(\.id)))
        manager.cleanupIfNeeded()
        XCTAssertEqual(manager.store.rows.count, 8)
        let reopened = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { limit }, saveImportLimit: {
            limit = $0; return true
        })
        reopened.cleanupIfNeeded()
        XCTAssertEqual(limit, 10)
        XCTAssertEqual(reopened.store.rows.count, 8)
        let again = try await reopened.importLegacyHistory(from: source)
        XCTAssertEqual(again, 0)
        XCTAssertFalse(fm.fileExists(atPath: PendingImportLimit.url(for: target).path))
        try PendingImportLimit(insertedID: UUID(), limit: 25).stage(for: target)
        let uncertain = HistoryManager(modelContainer: db, saveImportLimit: { _ in XCTFail(); return false })
        XCTAssertTrue(uncertain.limitRecoveryPending)
        XCTAssertTrue(fm.fileExists(atPath: PendingImportLimit.url(for: target).path))
    }

    func testAvailablePresetsAndRejectedConcurrentImport() async throws {
        func options(_ count: Int) -> [Int] {
            LegacyImportReview(revision: 0, limit: 1000, days: 0, count: count, fingerprint: Data())
                .options(from: AppPreferences.historyCountOptions)
        }
        XCTAssertEqual(options(1003), [2000, 5000])
        XCTAssertTrue(options(5001).isEmpty)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("legacy.store")
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: root.appendingPathComponent("main.store")))
        try write([HistoryItem(contentData: Data([1]), contentType: .text)], to: source)
        let manager = HistoryManager(modelContainer: db)
        let first = Task { try await manager.importLegacyHistory(from: source) }
        await Task.yield()
        do { _ = try await manager.importLegacyHistory(from: source) } catch LegacyImportError.unavailable {}
        do { _ = try await first.value } catch LegacyImportError.unavailable {}
        XCTAssertEqual(manager.store.rows.count, 1)
    }
}

extension LegacyHistoryImportTests {
    func testConfirmRechecksSourceDestinationAndPreferenceWrite() async throws {
        let name = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: name)
        }
        let source = root.appendingPathComponent("legacy.store")
        let dest = root.appendingPathComponent("main.store")
        let db = try ModelContainer(for: HistoryItem.self, configurations: ModelConfiguration(url: dest))
        let prefs = AppPreferences(defaults: defaults)
        prefs.maximumHistoryCount = 5
        prefs.onMaximumHistoryCountChange = { XCTFail("Must not trigger automatic cleanup") }
        let manager = HistoryManager(modelContainer: db, maximumUnpinnedItemCount: { prefs.maximumHistoryCount },
                                     saveImportLimit: prefs.saveImportLimit)
        try write((0..<6).map { HistoryItem(contentData: Data([$0]), contentType: .text) }, to: source)
        func request() async throws -> LegacyImportReview {
            do { _ = try await manager.importLegacyHistory(from: source) }
            catch LegacyImportError.limit(let batch) { return batch }
            throw LegacyImportError.unavailable
        }
        let original = try await request()
        try write([HistoryItem(contentData: Data([6]), contentType: .text)], to: source)
        do { _ = try await manager.importLegacyHistory(from: source, approval: (original, 10)); XCTFail() }
        catch LegacyImportError.changed {}
        let second = try await request()
        let value = Data([7])
        manager.add(capture: ClipboardCapture(contentData: value, contentType: .text, sourceAppName: "",
            sourceBundleID: "", contentHash: HistoryItem.generateContentHash(data: value, type: .text),
            formatsData: nil, capturedAt: .now))
        do { _ = try await manager.importLegacyHistory(from: source, approval: (second, 10)); XCTFail() }
        catch LegacyImportError.changed {}
        let final = try await request()
        XCTAssertEqual(final.count, 8)
        let cancelled = Task { try await manager.importLegacyHistory(from: source, approval: (final, 10)) }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail() } catch is CancellationError {}
        XCTAssertEqual(prefs.maximumHistoryCount, 5)
        XCTAssertEqual(manager.store.rows.count, 1)
        let count = try await manager.importLegacyHistory(from: source, approval: (final, 10))
        XCTAssertEqual(count, 7)
        XCTAssertEqual(AppPreferences(defaults: defaults).maximumHistoryCount, 10)
        XCTAssertEqual(manager.store.rows.count, 8)
    }
}

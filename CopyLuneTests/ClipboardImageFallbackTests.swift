import AppKit
import XCTest
@testable import CopyLune

@MainActor
final class ClipboardImageFallbackTests: XCTestCase {
    func testMissingImagePathFallsBackToTIFFAndCanBeCopiedOnce() async throws {
        let root = try folder()
        let missing = root.appendingPathComponent("missing.png")
        let tiff = try imageData(.tiff)
        let probe = Probe()
        defer { probe.close() }

        probe.write(url: missing, tiff: tiff)
        XCTAssertNil(probe.board.data(forType: .png))
        probe.monitor.checkPasteboard()
        let capture = try await probe.singleCapture()

        XCTAssertEqual(capture.contentType, .image)
        XCTAssertEqual(capture.contentData, tiff)
        XCTAssertNotNil(NSBitmapImageRep(data: capture.contentData))
        XCTAssertEqual(StoredFormats.decode(capture.formatsData), [HistoryFiles.pathFormat(missing)])
        let item = HistoryItem(contentData: capture.contentData, contentType: capture.contentType,
                               formatsData: capture.formatsData)
        let output = NSPasteboard.withUniqueName()
        defer { output.releaseGlobally() }
        for mode in [ClipboardCopyMode.original, .plainText] {
            XCTAssertTrue(PasteService(pasteboard: output).copy(item: item, mode: mode))
            let image = try XCTUnwrap(NSImage(pasteboard: output))
            XCTAssertNotNil(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testImageFallbackKeepsFileThenPNGThenTIFFOrder() async throws {
        let png = try imageData(.png)
        let tiff = try imageData(.tiff)
        let root = try folder(files: ["original.png": png])
        let existing = root.appendingPathComponent("original.png")
        let missing = root.appendingPathComponent("missing.png")
        let cases: [(URL?, Data?, Data?, Data)] = [
            (existing, nil, tiff, png),
            (missing, png, tiff, png),
            (missing, Data(), tiff, tiff),
            (nil, nil, tiff, tiff)
        ]
        for (url, inlinePNG, inlineTIFF, expected) in cases {
            let probe = Probe()
            defer { probe.close() }
            probe.write(url: url, png: inlinePNG, tiff: inlineTIFF)
            probe.monitor.checkPasteboard()
            let capture = try await probe.singleCapture()
            XCTAssertEqual(capture.contentType, .image)
            XCTAssertEqual(capture.contentData, expected)
            XCTAssertNotNil(NSBitmapImageRep(data: capture.contentData))
        }
    }

    func testPureFileCopiesRetainFilePayload() async throws {
        let root = try folder(files: ["document.txt": Data("fixture".utf8)])
        let tiff = try imageData(.tiff)
        for (name, inlineTIFF) in [("missing.png", nil as Data?), ("document.txt", tiff)] {
            let url = root.appendingPathComponent(name)
            let probe = Probe()
            defer { probe.close() }
            probe.write(url: url, tiff: inlineTIFF)
            probe.monitor.checkPasteboard()
            let capture = try await probe.singleCapture()
            XCTAssertEqual(capture.contentType, .fileURL)
            XCTAssertEqual(FileURLPayload.decode(capture.contentData), [url])
        }
    }

    func testIgnoredSourceDropsTIFFFallbackBeforeAndDuringLoad() async throws {
        let root = try folder()
        let tiff = try imageData(.tiff)
        for ignoreBeforeCheck in [true, false] {
            var ignored = ignoreBeforeCheck
            let probe = Probe(shouldIgnore: { $0 == ScreenshotSource.unidentified && ignored })
            defer { probe.close() }
            probe.write(url: root.appendingPathComponent("missing.png"), tiff: tiff)
            probe.monitor.checkPasteboard()
            // No suspension before changing the policy: the pending main-actor
            // completion cannot run before it sees the new privacy setting.
            ignored = true
            try await probe.settle()
            XCTAssertTrue(probe.captures.isEmpty)
            ignored = false
            probe.monitor.checkPasteboard()
            try await probe.settle()
            XCTAssertTrue(probe.captures.isEmpty)
        }
    }

    func testPauseSkipsTIFFFallbackWithoutReplayingOnResume() async throws {
        let root = try folder()
        let tiff = try imageData(.tiff)
        for pauseBeforeCheck in [true, false] {
            var paused = pauseBeforeCheck
            let probe = Probe(isPaused: { paused })
            defer { probe.close() }
            probe.write(url: root.appendingPathComponent("missing.png"), tiff: tiff)
            probe.monitor.checkPasteboard()
            paused = true
            try await probe.settle()
            XCTAssertTrue(probe.captures.isEmpty)
            paused = false
            probe.monitor.checkPasteboard()
            try await probe.settle()
            XCTAssertTrue(probe.captures.isEmpty)
            probe.write(text: "next copy")
            probe.monitor.checkPasteboard()
            let next = try await probe.singleCapture()
            XCTAssertEqual(next.contentType, .text)
            XCTAssertEqual(String(data: next.contentData, encoding: .utf8), "next copy")
        }
    }

    func testNewCopyCancelsPendingTIFFFallbackEvenBeforeNextPoll() async throws {
        let root = try folder()
        let tiff = try imageData(.tiff)
        for pollNewCopyImmediately in [true, false] {
            let probe = Probe()
            defer { probe.close() }
            probe.write(url: root.appendingPathComponent("missing.png"), tiff: tiff)
            probe.monitor.checkPasteboard()
            probe.write(text: "newer copy")
            if pollNewCopyImmediately {
                probe.monitor.checkPasteboard()
            } else {
                try await probe.settle()
                XCTAssertTrue(probe.captures.isEmpty)
                probe.monitor.checkPasteboard()
            }
            let capture = try await probe.singleCapture()
            XCTAssertEqual(capture.contentType, .text)
            XCTAssertEqual(String(data: capture.contentData, encoding: .utf8), "newer copy")
        }
    }

    func testOversizeTIFFFallbackKeepsRecordWithinLimit() async throws {
        let root = try folder()
        let tiff = try imageData(.tiff, width: 3200, height: 2400)
        let limit = 20 * 1024 * 1024
        XCTAssertGreaterThan(tiff.count, limit)
        let probe = Probe()
        defer { probe.close() }
        probe.write(url: root.appendingPathComponent("missing.png"), tiff: tiff)
        probe.monitor.checkPasteboard()
        let capture = try await probe.singleCapture()
        XCTAssertEqual(capture.contentType, .image)
        XCTAssertLessThanOrEqual(capture.contentData.count, limit)
        XCTAssertNotNil(NSBitmapImageRep(data: capture.contentData))
    }

    private func imageData(_ type: NSBitmapImageRep.FileType, width: Int = 8, height: Int = 8) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let bytes = try XCTUnwrap(bitmap.bitmapData)
        bytes.initialize(repeating: 127, count: bitmap.bytesPerRow * height)
        let properties: [NSBitmapImageRep.PropertyKey: Any] = type == .tiff
            ? [.compressionMethod: NSBitmapImageRep.TIFFCompression.none.rawValue] : [:]
        return try XCTUnwrap(bitmap.representation(using: type, properties: properties))
    }

    /// Only this test's newly created fixtures may be cleaned up directly.
    private func folder(files: [String: Data] = [:]) throws -> URL {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        let root = parent.appendingPathComponent("CopyLune-ClipboardImageFallbackTests-" + UUID().uuidString,
                                                 isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let ownedNames = Set(files.keys)
        addTeardownBlock {
            let resolved = root.resolvingSymlinksInPath().standardizedFileURL
            guard resolved == root.standardizedFileURL,
                  resolved.deletingLastPathComponent() == parent,
                  try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isDirectory == true,
                  try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                XCTFail("Test sandbox identity changed; retained for inspection")
                return
            }
            let children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            for child in children {
                let info = try child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard ownedNames.contains(child.lastPathComponent), info.isRegularFile == true,
                      info.isSymbolicLink == false,
                      child.resolvingSymlinksInPath().deletingLastPathComponent() == resolved else {
                    XCTFail("Unexpected sandbox entry; retained for inspection")
                    return
                }
            }
            try fm.removeItem(at: root)
        }
        for (name, data) in files {
            let url = root.appendingPathComponent(name)
            guard url.deletingLastPathComponent() == root else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            try data.write(to: url, options: .withoutOverwriting)
        }
        return root
    }

    @MainActor
    private final class Probe {
        let board = NSPasteboard.withUniqueName()
        let monitor: ClipboardMonitor
        var captures: [ClipboardCapture] = []

        init(shouldIgnore: @escaping (String) -> Bool = { _ in false },
             isPaused: @escaping () -> Bool = { false }) {
            monitor = ClipboardMonitor(pasteboard: board, shouldIgnoreSourceApplication: shouldIgnore,
                                       isRecordingPaused: isPaused)
            monitor.onCapture = { [weak self] in self?.captures.append($0) }
        }

        func write(url: URL? = nil, png: Data? = nil, tiff: Data? = nil, text: String? = nil) {
            let item = NSPasteboardItem()
            // The synthetic source resolves without inspecting installed apps.
            item.setString(ScreenshotSource.unidentified, forType: .init("org.nspasteboard.source"))
            if let url { item.setString(url.absoluteString, forType: .fileURL) }
            if let png { item.setData(png, forType: .png) }
            if let tiff { item.setData(tiff, forType: .tiff) }
            if let text { item.setString(text, forType: .string) }
            board.clearContents()
            XCTAssertTrue(board.writeObjects([item]))
        }

        func singleCapture() async throws -> ClipboardCapture {
            for _ in 0..<200 where captures.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            let capture = try XCTUnwrap(captures.first)
            monitor.checkPasteboard()
            try await settle()
            XCTAssertEqual(captures.count, 1)
            return capture
        }

        func settle() async throws {
            try await Task.sleep(for: .milliseconds(100))
        }

        func close() {
            monitor.stop()
            board.releaseGlobally()
        }
    }
}

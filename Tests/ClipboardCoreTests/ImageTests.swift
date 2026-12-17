import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import GRDB
import Testing
@testable import ClipboardCore

private func imageFixture(type: String = "public.png", width: Int = 80, height: Int = 48, red: CGFloat = 0.2) throws -> Data {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: red, green: 0.7, blue: 0.4, alpha: 0.6))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let bytes = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(bytes, type as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return bytes as Data
}

private func imageCandidate(_ bytes: Data, type: String = "public.png", date: Date = .now, source: String = "com.apple.Preview", extraTypes: Set<String> = []) -> CaptureCandidate {
    CaptureCandidate(content: .image(ClipboardImage(data: bytes, type: type)), sourceBundleID: source,
                     sourceName: "Preview", types: extraTypes.union([type]), copiedAt: date)
}

@Suite("Image storage and cleanup")
struct ImageTests {
    @Test func originalBytesThumbnailPersistenceAndDedupe() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try HistoryStore(directory: folder)
        let bytes = try imageFixture(width: 800, height: 480)
        let now = Date()
        #expect(try await store.capture(imageCandidate(bytes, date: now.addingTimeInterval(-10))))
        #expect(try await store.capture(imageCandidate(bytes, date: now)))
        let reopened = try HistoryStore(directory: folder)
        let entries = try await reopened.entries()
        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        let image = try #require(entry.image)
        #expect(entry.kind == "Image" && image.width == 800 && image.height == 480)
        #expect(try Data(contentsOf: image.originalURL) == bytes)
        #expect(try await reopened.content(for: entry.id) == .image(ClipboardImage(data: bytes, type: "public.png")))
        let thumb = try #require(CGImageSourceCreateWithURL(image.thumbnailURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(thumb, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue == 256)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("images").path).count == 1)
        for file in [image.originalURL, image.thumbnailURL, image.previewURL] {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }
        try await reopened.clear()
        #expect(try await store.entries().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("images").path).isEmpty)
    }

    @Test func pinnedImageKeepsFilesAcrossRestartExpiryAndBudgetPressure() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        let bytes = try imageFixture()
        let fixture = imageCandidate(bytes, date: now)
        let id = ClipboardEntry.identifier(for: fixture.content)
        let store = try HistoryStore(directory: folder)
        try await store.capture(fixture, now: now)
        try await store.setPinned(true, for: id, now: now)
        try await store.capture(fixture, now: now)
        // Even a budget below the pinned payload cannot evict it.
        let reopened = try HistoryStore(directory: folder, storageLimit: 0)
        let future = now.addingTimeInterval(HistoryStore.retention + 10)
        let entry = try #require(try await reopened.entries(now: future).first)
        #expect(entry.isPinned)
        let image = try #require(entry.image)
        for file in [image.originalURL, image.thumbnailURL, image.previewURL] {
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
        #expect(try await reopened.content(for: id, now: future) == fixture.content)
        try await reopened.setPinned(false, for: id, now: future)
        #expect(try await reopened.entries(now: future).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: image.originalURL.deletingLastPathComponent().path))
    }

    @Test func imageExpiresAtSevenDaysWhileTextSurvives() async throws {
        let store = try HistoryStore()
        let now = Date()
        try await store.capture(imageCandidate(imageFixture(), date: now), now: now)
        try await store.capture(CaptureCandidate(text: "Longer-lived text fixture", sourceBundleID: "com.apple.TextEdit", sourceName: "TextEdit", types: ["public.utf8-plain-text"], copiedAt: now), now: now)
        let image = try #require(try await store.entries(now: now).first(where: { $0.image != nil })?.image)
        let entries = try await store.entries(now: now.addingTimeInterval(HistoryStore.imageRetention + 1))
        #expect(entries.count == 1 && entries.first?.kind == "Text")
        #expect(!FileManager.default.fileExists(atPath: image.originalURL.path))
        #expect(!FileManager.default.fileExists(atPath: image.thumbnailURL.path))
        #expect(!FileManager.default.fileExists(atPath: image.previewURL.path))
    }

    @Test func imageBudgetDeletesOldestFilesIncludingDerivatives() async throws {
        let first = try imageFixture(red: 0.1)
        let second = try imageFixture(red: 0.9)
        let probe = try HistoryStore()
        try await probe.capture(imageCandidate(first))
        let size = try #require(try await probe.entries().first?.image?.byteCount)
        let store = try HistoryStore(storageLimit: size + 64)
        let now = Date()
        try await store.capture(imageCandidate(first, date: now.addingTimeInterval(-5)), now: now)
        let old = try #require(try await store.entries(now: now).first?.image)
        try await store.capture(imageCandidate(second, date: now), now: now)
        let entries = try await store.entries(now: now)
        #expect(entries.count == 1)
        #expect(entries.first?.id == ClipboardEntry.identifier(for: imageCandidate(second).content))
        #expect(!FileManager.default.fileExists(atPath: old.originalURL.deletingLastPathComponent().path))
    }

    @Test func invalidOversizeMislabeledAndProtectedImagesAreRejected() async throws {
        let store = try HistoryStore()
        #expect(try await !store.capture(imageCandidate(Data("not an image".utf8))))
        let png = try imageFixture()
        #expect(try await !store.capture(imageCandidate(png, type: "public.tiff")))
        #expect(try await !store.capture(imageCandidate(imageFixture(width: 16_385, height: 1))))
        #expect(try await !store.capture(imageCandidate(Data(repeating: 0, count: CapturePolicy.maximumImageBytes + 1))))
        for marker in CapturePolicy.blockedTypes {
            #expect(try await !store.capture(imageCandidate(png, extraTypes: [marker])))
        }
        #expect(try await !store.capture(imageCandidate(png, source: "com.apple.Passwords")))
        #expect(try await store.entries().isEmpty)
    }

    @Test func tiffCaptureAndMissingAssetRecovery() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try HistoryStore(directory: folder)
        let bytes = try imageFixture(type: "public.tiff")
        #expect(try await store.capture(imageCandidate(bytes, type: "public.tiff")))
        let entry = try #require(try await store.entries().first)
        let image = try #require(entry.image)
        #expect(try Data(contentsOf: image.originalURL) == bytes)
        try FileManager.default.removeItem(at: image.originalURL)
        let orphan = folder.appendingPathComponent("images/pending-synthetic-interrupted-save")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        let reopened = try HistoryStore(directory: folder)
        #expect(try await reopened.entries().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("images").path).isEmpty)
    }

    @Test func migrationKeepsExistingText() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = try DatabaseQueue(path: folder.appendingPathComponent("history.sqlite").path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("textHistoryV1") { db in
            try db.execute(sql: "CREATE TABLE clips (id TEXT PRIMARY KEY NOT NULL, text TEXT NOT NULL, sourceBundleID TEXT NOT NULL, sourceName TEXT NOT NULL, copiedAt DOUBLE NOT NULL, kind TEXT NOT NULL, byteCount INTEGER NOT NULL)")
        }
        try migrator.migrate(legacy)
        try await legacy.write { db in
            try db.execute(sql: "INSERT INTO clips VALUES (?,?,?,?,?,?,?)", arguments: ["legacy-fixture", "Existing synthetic text", "com.apple.TextEdit", "TextEdit", Date().timeIntervalSince1970, "Text", 23])
        }
        let upgraded = try HistoryStore(directory: folder)
        let entries = try await upgraded.entries()
        #expect(entries.count == 1 && entries.first?.text == "Existing synthetic text")
        #expect(entries.first?.image == nil)
        #expect(entries.first?.isPinned == false)
    }
}

@Suite("Native image clipboard") @MainActor
struct NativeImageTests {
    @Test func nativeImageWinsOverAccompanyingURLAndClearRemovesFiles() async throws {
        let board = NSPasteboard(name: .init("SmartClipboard.ImageTest.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let source = SystemClipboard(pasteboard: board, frontmost: { ("com.apple.Preview", "Preview") })
        let store = try HistoryStore()
        let session = HistorySession(store: store, source: source)
        session.setRecording(true)
        let bytes = try imageFixture()
        func copy(protected: Bool = false) {
            board.clearContents()
            let item = NSPasteboardItem()
            item.setData(bytes, forType: .png)
            item.setString("https://example.test/accompanying-image-url", forType: .string)
            if protected { item.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
            board.writeObjects([item])
        }
        copy(protected: true)
        session.poll()
        await session.waitForPendingCapture()
        #expect(session.entries.isEmpty)
        copy()
        session.poll()
        await session.waitForPendingCapture()
        #expect(session.entries.count == 1 && session.entries.first?.image != nil)
        let image = try #require(session.entries.first?.image)
        await session.clear()
        #expect(session.entries.isEmpty && !session.isRecording)
        #expect(!FileManager.default.fileExists(atPath: image.originalURL.path))
        #expect(board.data(forType: .png) == bytes)
    }

    @Test func savedImagesWriteOriginalFormatWithoutRecapture() async throws {
        let board = NSPasteboard(name: .init("SmartClipboard.ImageOutput.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let store = try HistoryStore()
        let source = SystemClipboard(pasteboard: board, frontmost: { ("com.apple.TextEdit", "TextEdit") })
        let reader = ClipboardReader(source: source)
        reader.setRecording(true)
        for type in ["public.png", "public.tiff"] {
            let bytes = try imageFixture(type: type)
            let candidate = imageCandidate(bytes, type: type)
            try await store.capture(candidate)
            let content = try await store.content(for: ClipboardEntry.identifier(for: candidate.content))
            let written = ClipboardWriter.write(content, to: board)
            #expect(written == board.changeCount)
            #expect(board.data(forType: .init(type)) == bytes)
            #expect(board.string(forType: .string) == nil)
            #expect(board.types?.contains(.init("org.nspasteboard.AutoGeneratedType")) == true)
            #expect(reader.next() == nil)
        }
        let before = board.changeCount
        #expect(ClipboardWriter.write(.image(ClipboardImage(data: Data([1]), type: "unsupported")), to: board) == nil)
        #expect(board.changeCount == before)
        #expect(ClipboardWriter.write(.text("Text output still works"), to: board) != nil)
        #expect(board.string(forType: .string) == "Text output still works")
    }

    @Test func dictationStyleClipboardRestoreDoesNotBumpAnOldScreenshot() async throws {
        // Replays a paste-through-clipboard tool on a private pasteboard: save every representation,
        // write its own text, then restore the originals.
        let board = NSPasteboard(name: .init("SmartClipboard.RestoreTest.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        var app = ("com.apple.screencaptureui", "Screenshot")
        let source = SystemClipboard(pasteboard: board, frontmost: { (bundleID: app.0, name: app.1) })
        let store = try HistoryStore()
        let session = HistorySession(store: store, source: source)
        session.setRecording(true)
        func capture() async {
            session.poll()
            await session.waitForPendingCapture()
        }
        board.clearContents()
        let screenshot = NSPasteboardItem()
        screenshot.setData(try imageFixture(), forType: .png)
        board.writeObjects([screenshot])
        await capture()
        let original = try #require(session.entries.first)
        app = ("com.openai.chat", "ChatGPT")
        let saved = (board.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
        board.clearContents()
        board.setString("Dictated synthetic sentence", forType: .string)
        await capture()
        board.clearContents()
        board.writeObjects(saved.map { representations in
            let item = NSPasteboardItem()
            for (type, data) in representations { item.setData(data, forType: type) }
            return item
        })
        await capture()
        #expect(session.entries.map(\.kind) == ["Text", "Image"])
        #expect(session.entries.last == original)
        #expect(session.entries.last?.sourceName == "Screenshot")
    }
}

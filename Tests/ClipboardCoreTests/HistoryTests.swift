import Foundation
import AppKit
import Testing
@testable import ClipboardCore

private func candidate(_ text: String, source: String = "com.apple.TextEdit", date: Date = .now, types: Set<String> = ["public.utf8-plain-text"]) -> CaptureCandidate {
    CaptureCandidate(text: text, sourceBundleID: source, sourceName: "Test App", types: types, copiedAt: date)
}

@Suite("Privacy and local history")
struct HistoryTests {
    @Test func sensitiveContentNeverReachesStorage() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try HistoryStore(directory: folder)
        let secrets = [
            "sk-proj-" + String(repeating: "A", count: 36),
            "ghp_" + String(repeating: "B", count: 36),
            "-----BEGIN RSA PRIVATE KEY-----\nsynthetic fixture",
            "Authorization: Bearer synthetic-token-1234567890",
            "api_key = synthetic-fixture-only",
            "password: fictional-password",
            "4111 1111 1111 1111",
            "https://example.test/?access_token=synthetic-only",
            "https://someone:synthetic-only@example.test/path"
        ]
        for secret in secrets { #expect(try await !store.capture(candidate(secret))) }
        #expect(try await store.entries().isEmpty)
        let bytes = try Data(contentsOf: folder.appendingPathComponent("history.sqlite"))
        for secret in secrets { #expect(bytes.range(of: Data(secret.utf8)) == nil) }
    }

    @Test func markerAndAppBlocksAreEnforcedByStorage() async throws {
        let store = try HistoryStore()
        for type in CapturePolicy.blockedTypes {
            #expect(try await !store.capture(candidate("synthetic protected item", types: [type, "public.utf8-plain-text"])))
        }
        for app in ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.Passwords", "org.keepassxc.keepassxc", ""] {
            #expect(try await !store.capture(candidate("synthetic protected item", source: app)))
        }
        #expect(try await store.entries().isEmpty)
    }

    @Test func ordinaryTextAndWhitespaceArePreserved() async throws {
        let store = try HistoryStore()
        let text = "  let total = 42\n\nCoffee at 10:30.\n"
        #expect(try await store.capture(candidate(text)))
        #expect(try await store.entries().first?.text == text)
        #expect(try await !store.capture(candidate(String(repeating: "x", count: CapturePolicy.maximumTextBytes + 1))))
        #expect(try await !store.capture(candidate("  \n")))
    }

    @Test func persistenceAndDedupeAcrossConnections() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try HistoryStore(directory: folder)
        let now = Date()
        try await store.capture(candidate("First synthetic clip", date: now.addingTimeInterval(-10)))
        try await store.capture(candidate("https://example.test/clipboard", date: now.addingTimeInterval(-5)))
        try await store.capture(candidate("First synthetic clip", source: "com.example.SecondApp", date: now))
        let reopened = try HistoryStore(directory: folder)
        let entries = try await reopened.entries()
        #expect(entries.count == 2)
        #expect(entries.first?.text == "First synthetic clip")
        #expect(entries.first?.sourceBundleID == "com.example.SecondApp")
        #expect(entries.last?.kind == "Link")
        let permissions = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("history.sqlite").path)
        #expect((permissions[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        try await reopened.clear()
        #expect(try await store.entries().isEmpty)
    }

    @Test func retentionAndCountCapKeepNewest() async throws {
        let store = try HistoryStore()
        let now = Date()
        try await store.capture(candidate("Expired fixture", date: now.addingTimeInterval(-HistoryStore.retention - 1)), now: now)
        #expect(try await store.entries(now: now).isEmpty)
        for index in 0..<(HistoryStore.maximumItems + 2) {
            try await store.capture(candidate("Synthetic clip number \(index)", date: now.addingTimeInterval(Double(index))), now: now)
        }
        let items = try await store.entries(now: now)
        #expect(items.count == HistoryStore.maximumItems)
        #expect(items.first?.text == "Synthetic clip number 1001")
        #expect(!items.contains { $0.text == "Synthetic clip number 0" })
    }

    @Test func pinnedTextSurvivesRestartRecaptureExpiryAndClear() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        let fixture = candidate("Keep this synthetic text", date: now)
        let id = ClipboardEntry.identifier(for: fixture.content)
        let store = try HistoryStore(directory: folder)
        try await store.capture(fixture, now: now)
        try await store.setPinned(true, for: id, now: now)
        try await store.capture(candidate("Newer synthetic text", date: now.addingTimeInterval(1)), now: now)
        try await store.capture(fixture, now: now)
        let reopened = try HistoryStore(directory: folder)
        let entries = try await reopened.entries(now: now)
        #expect(entries.count == 2)
        #expect(entries.first?.id == id && entries.first?.isPinned == true)
        #expect(entries.last?.isPinned == false)
        let future = now.addingTimeInterval(HistoryStore.retention + 10)
        #expect(try await reopened.content(for: id, now: future) == fixture.content)
        #expect(try await reopened.entries(now: future).count == 1)
        try await reopened.setPinned(false, for: id, now: future)
        #expect(try await reopened.entries(now: future).isEmpty)
        // Pinning a missing clip cannot bring deleted data back.
        try await reopened.setPinned(true, for: id, now: future)
        #expect(try await reopened.entries(now: future).isEmpty)
        try await reopened.capture(fixture, now: now)
        try await reopened.setPinned(true, for: id, now: now)
        try await reopened.clear()
        #expect(try await store.entries(now: now).isEmpty)
    }

    @Test func pinsTakePriorityWithinCountAndStorageBudgets() async throws {
        let store = try HistoryStore()
        let now = Date()
        let fixture = candidate("Old pinned fixture", date: now.addingTimeInterval(-1))
        let id = ClipboardEntry.identifier(for: fixture.content)
        try await store.capture(fixture, now: now)
        try await store.setPinned(true, for: id, now: now)
        for index in 0..<HistoryStore.maximumItems {
            try await store.capture(candidate("Unpinned fixture \(index)", date: now.addingTimeInterval(Double(index))), now: now)
        }
        let entries = try await store.entries(now: now)
        #expect(entries.count == HistoryStore.maximumItems)
        #expect(entries.first?.id == id)
        #expect(!entries.contains { $0.text == "Unpinned fixture 0" })
        try await store.setPinned(false, for: id, now: now)
        #expect(try await store.entries(now: now).first?.text == "Unpinned fixture 999")

        let tiny = try HistoryStore(storageLimit: 50)
        let kept = candidate(String(repeating: "k", count: 40), date: now)
        let keptID = ClipboardEntry.identifier(for: kept.content)
        try await tiny.capture(kept, now: now)
        try await tiny.setPinned(true, for: keptID, now: now)
        try await tiny.capture(candidate(String(repeating: "n", count: 40), date: now.addingTimeInterval(1)), now: now)
        #expect(try await tiny.entries(now: now).map(\.id) == [keptID])
    }

    @Test func payloadCapIsEnforced() async throws {
        let store = try HistoryStore()
        let now = Date()
        for index in 0..<110 {
            try await store.capture(candidate("\(index) " + String(repeating: "z", count: 100_000), date: now.addingTimeInterval(Double(index))), now: now)
        }
        let items = try await store.entries(now: now)
        #expect(items.reduce(0) { $0 + $1.text.utf8.count } <= HistoryStore.maximumPayloadBytes)
        #expect(items.count < 110)
    }
}

@MainActor
private final class FakeClipboard: ClipboardSource {
    var changeCount = 1
    var types: Set<String> = ["public.utf8-plain-text"]
    var sourceBundleID: String? = "com.apple.TextEdit"
    var sourceName = "TextEdit"
    var text = "Old clipboard contents"
    var reads = 0
    var duringRead: (() -> Void)?
    func readContent() -> ClipboardContent? { reads += 1; duringRead?(); return .text(text) }
    func copy(_ value: String) { text = value; changeCount += 1 }
}

@Suite("Capture lifecycle") @MainActor
struct CaptureLifecycleTests {
    @Test func nativePasteboardThroughStorage() async throws {
        // A named pasteboard does not touch the user's general clipboard or require its access permission.
        let board = NSPasteboard(name: .init("SmartClipboard.Test.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let source = SystemClipboard(pasteboard: board, frontmost: { ("com.apple.TextEdit", "TextEdit") })
        let store = try HistoryStore()
        let session = HistorySession(store: store, source: source)
        session.setRecording(true)
        func copy(_ text: String, markers: [String: String] = [:]) {
            board.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            for (key, value) in markers { item.setString(value, forType: .init(key)) }
            board.writeObjects([item])
        }
        copy("Native synthetic clip")
        session.poll()
        await session.waitForPendingCapture()
        #expect(session.entries.first?.text == "Native synthetic clip")
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
            copy("Protected native fixture", markers: [marker: ""])
            session.poll()
            await session.waitForPendingCapture()
        }
        copy("Blocked source marker", markers: ["org.nspasteboard.source": "com.bitwarden.desktop"])
        session.poll()
        await session.waitForPendingCapture()
        #expect(session.entries.count == 1)
        session.setRecording(false)
        copy("Native paused fixture")
        session.poll()
        session.setRecording(true)
        session.poll()
        await session.waitForPendingCapture()
        #expect(session.entries.count == 1)
        await session.clear()
        #expect(try await store.entries().isEmpty)
        #expect(board.string(forType: .string) == "Native paused fixture")
    }

    @Test func startupPauseAndResumeSkipExistingClipboard() {
        let source = FakeClipboard()
        let reader = ClipboardReader(source: source)
        reader.setRecording(true)
        #expect(reader.next() == nil)
        source.copy("New copy")
        #expect(reader.next()?.text == "New copy")
        #expect(reader.next() == nil)
        reader.setRecording(false)
        source.copy("Copied while paused")
        #expect(reader.next() == nil)
        source.copy("Another paused copy")
        reader.setRecording(true)
        #expect(reader.next() == nil)
        #expect(source.reads == 1)
    }

    @Test func protectedMetadataPreventsPayloadRead() {
        let source = FakeClipboard()
        let reader = ClipboardReader(source: source)
        reader.setRecording(true)
        source.types.insert("org.nspasteboard.ConcealedType")
        source.copy("Protected fixture")
        #expect(reader.next() == nil)
        source.types = ["public.utf8-plain-text"]
        source.sourceBundleID = "com.apple.Passwords"
        source.copy("Password manager fixture")
        #expect(reader.next() == nil)
        source.sourceBundleID = nil
        source.copy("Unknown source fixture")
        #expect(reader.next() == nil)
        #expect(source.reads == 0)
    }

    @Test func changingClipboardOrSourceDuringReadIsDropped() {
        let source = FakeClipboard()
        let reader = ClipboardReader(source: source)
        reader.setRecording(true)
        source.copy("First")
        source.duringRead = { source.copy("Raced") }
        #expect(reader.next() == nil)
        source.duringRead = { source.sourceBundleID = "com.example.Other" }
        source.copy("Second")
        #expect(reader.next() == nil)
    }

    @Test func clearDrainsPendingCaptureAndStaysPaused() async throws {
        let source = FakeClipboard()
        let store = try HistoryStore()
        let session = HistorySession(store: store, source: source)
        session.setRecording(true)
        source.copy("Pending synthetic clip")
        session.poll()
        await session.clear()
        #expect(!session.isRecording)
        #expect(session.entries.isEmpty)
        #expect(try await store.entries().isEmpty)
        source.copy("Copied after clear")
        session.poll()
        await session.waitForPendingCapture()
        #expect(try await store.entries().isEmpty)
        session.setRecording(true)
        session.poll()
        await session.waitForPendingCapture()
        #expect(try await store.entries().isEmpty)
    }

    @Test func clipboardRestoredByAnotherAppIsNotANewCopy() {
        // Mirrors a dictation tool: save the clipboard, paste its own text, put the old contents back 1.5 s later.
        let source = FakeClipboard()
        var clock = Date(timeIntervalSince1970: 1_000)
        let reader = ClipboardReader(source: source, now: { clock })
        reader.setRecording(true)
        source.copy("Earlier clip")
        #expect(reader.next()?.text == "Earlier clip")
        clock += 60
        source.copy("Dictated sentence")
        #expect(reader.next()?.text == "Dictated sentence")
        clock += 1.5
        source.copy("Earlier clip")
        #expect(reader.next() == nil)
        // Copying it again for real, well after the last change, still counts.
        clock += 30
        source.copy("Something new")
        #expect(reader.next() != nil)
        clock += ClipboardReader.restoreWindow + 1
        source.copy("Earlier clip")
        #expect(reader.next()?.text == "Earlier clip")
    }

    @Test func restoresBetweenPollsAndAfterProtectedCopiesAreRecognized() {
        let source = FakeClipboard()
        var clock = Date(timeIntervalSince1970: 1_000)
        let reader = ClipboardReader(source: source, now: { clock })
        reader.setRecording(true)
        source.copy("Earlier clip")
        #expect(reader.next() != nil)
        clock += 60
        // Borrowed and put back before the next poll.
        source.copy("Borrowed")
        source.copy("Earlier clip")
        #expect(reader.next() == nil)
        // A concealed copy is never read, but the put-back after it is still recognized.
        clock += 60
        source.types.insert("org.nspasteboard.ConcealedType")
        source.copy("Concealed fixture")
        #expect(reader.next() == nil)
        source.types = ["public.utf8-plain-text"]
        clock += 1
        source.copy("Earlier clip")
        #expect(reader.next() == nil)
        // Pausing forgets recent changes, so resuming never mistakes a fresh copy for a restore.
        reader.setRecording(false)
        reader.setRecording(true)
        clock += 1
        source.copy("Earlier clip")
        #expect(reader.next()?.text == "Earlier clip")
    }

    @Test func restoredClipKeepsItsTimeAndSource() async throws {
        let source = FakeClipboard()
        let store = try HistoryStore()
        let session = HistorySession(store: store, source: source)
        session.setRecording(true)
        source.copy("Earlier clip")
        session.poll()
        await session.waitForPendingCapture()
        let original = try #require(session.entries.first)
        source.sourceBundleID = "com.openai.chat"
        source.sourceName = "ChatGPT"
        source.copy("Dictated sentence")
        session.poll()
        await session.waitForPendingCapture()
        source.copy("Earlier clip")
        session.poll()
        await session.waitForPendingCapture()
        #expect(session.entries.map(\.text) == ["Dictated sentence", "Earlier clip"])
        #expect(session.entries.last == original)
    }
}

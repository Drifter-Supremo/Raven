import Foundation
import Observation

@MainActor @Observable
public final class HistorySession {
    public private(set) var entries: [ClipboardEntry] = []
    public private(set) var isRecording = false
    public private(set) var isClearing = false
    public private(set) var isUpdatingPins = false
    public private(set) var errorMessage: String?
    @ObservationIgnored private let reader: ClipboardReader
    @ObservationIgnored private let store: HistoryStore
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    public init(store: HistoryStore, source: any ClipboardSource) {
        self.store = store
        reader = ClipboardReader(source: source)
    }

    public func setRecording(_ enabled: Bool) {
        guard !isClearing else { return }
        generation += 1
        reader.setRecording(enabled)
        isRecording = enabled
        errorMessage = nil
    }

    public func poll() {
        guard isRecording, !isClearing, !isUpdatingPins, pending == nil, let candidate = reader.next() else { return }
        let current = generation
        pending = Task { [weak self, store] in
            guard let self else { return }
            defer { self.pending = nil }
            do {
                _ = try await store.capture(candidate)
                let items = try await store.entries()
                guard self.generation == current else { return }
                self.entries = items
            } catch {
                guard self.generation == current else { return }
                self.fail("History could not be saved. Clipboard history is paused.")
            }
        }
    }

    public func waitForPendingCapture() async { await pending?.value }

    public func content(for id: String) async throws -> ClipboardContent {
        guard !isClearing else { throw CancellationError() }
        return try await store.content(for: id)
    }

    public func refresh() async {
        guard !isClearing else { return }
        let current = generation
        do {
            let items = try await store.entries()
            guard generation == current, !isClearing else { return }
            entries = items
        } catch { fail("History could not be opened. Clipboard history is paused.") }
    }

    public func setPinned(_ pinned: Bool, for id: String) async {
        guard !isClearing, !isUpdatingPins else { return }
        isUpdatingPins = true
        defer { isUpdatingPins = false }
        await pending?.value
        guard !isClearing else { return }
        do {
            try await store.setPinned(pinned, for: id)
            await refresh()
        } catch {
            fail("The pin could not be saved. Clipboard history is paused.")
        }
    }

    public func clear() async {
        guard !isClearing else { return }
        setRecording(false)
        isClearing = true
        // Drain the single in-flight capture before deleting, so it cannot repopulate history.
        await pending?.value
        do {
            try await store.clear()
            entries = []
            errorMessage = nil
        } catch { errorMessage = "History could not be cleared. Clipboard history remains paused." }
        isClearing = false
    }

    public func fail(_ message: String) {
        setRecording(false)
        errorMessage = message
    }
}

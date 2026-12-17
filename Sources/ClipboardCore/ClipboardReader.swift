import Foundation

@MainActor
public protocol ClipboardSource: AnyObject {
    var changeCount: Int { get }
    var types: Set<String> { get }
    var sourceBundleID: String? { get }
    var sourceName: String { get }
    func readContent() -> ClipboardContent?
}

/// No clipboard payload is accessed until metadata is accepted. The before/after
/// checks drop changes that race with reads or a foreground application switch.
@MainActor
public final class ClipboardReader {
    /// How long another app may borrow the clipboard before putting the earlier contents back.
    /// Dictation and text-expansion tools paste through the clipboard and restore it within a second or two.
    public static let restoreWindow: TimeInterval = 3
    private static let rememberedChanges = 8
    private let source: any ClipboardSource
    private let now: () -> Date
    private var lastChange: Int
    /// Recent clipboard changes, newest last. `id` is nil for changes that were not read.
    private var recent: [(id: String?, at: Date)] = []
    public private(set) var isRecording = false

    public init(source: any ClipboardSource, now: @escaping () -> Date = { .now }) {
        self.source = source
        self.now = now
        lastChange = source.changeCount
    }

    public func setRecording(_ enabled: Bool) {
        lastChange = source.changeCount
        recent = []
        isRecording = enabled
    }

    public func next() -> CaptureCandidate? {
        let count = source.changeCount
        guard count != lastChange else { return nil }
        let missedChanges = count - lastChange > 1
        lastChange = count
        guard isRecording else { return nil }
        let at = now()
        let candidate = read(expecting: count)
        let id = candidate.map { ClipboardEntry.identifier(for: $0.content) }
        defer { remember(id, at: at) }
        if let id, isRestore(id, at: at, missedChanges: missedChanges) { return nil }
        return candidate
    }

    private func read(expecting count: Int) -> CaptureCandidate? {
        let types = source.types
        let appID = source.sourceBundleID
        let name = source.sourceName
        guard CapturePolicy.allowsMetadata(types: types, sourceBundleID: appID),
              let appID, let content = source.readContent(),
              source.changeCount == count, source.sourceBundleID == appID,
              source.types == types,
              CapturePolicy.allowsMetadata(types: source.types, sourceBundleID: appID) else { return nil }
        return CaptureCandidate(content: content, sourceBundleID: appID, sourceName: name, types: types)
    }

    /// True when the clipboard returns to earlier contents shortly after another app replaced them.
    /// Treating that as a new copy would bump an old clip to the top and credit the wrong app.
    private func isRestore(_ id: String, at time: Date, missedChanges: Bool) -> Bool {
        // The whole borrow-and-restore happened between two polls.
        if missedChanges, recent.last?.id == id { return true }
        guard let index = recent.lastIndex(where: { $0.id == id }), index + 1 < recent.count else { return false }
        return time.timeIntervalSince(recent[index + 1].at) <= Self.restoreWindow
    }

    private func remember(_ id: String?, at time: Date) {
        recent.append((id, time))
        if recent.count > Self.rememberedChanges { recent.removeFirst(recent.count - Self.rememberedChanges) }
    }
}

import Foundation

/// Browsing rules shared by the popup and dashboard. Kept free of UI so they stay testable.
public enum ClipFilter: Hashable, Sendable {
    case all
    case pinned
    case kind(String)
    case source(bundleID: String)

    public func includes(_ clip: ClipboardEntry) -> Bool {
        switch self {
        case .all: true
        case .pinned: clip.isPinned
        case .kind(let kind): clip.kind == kind
        case .source(let bundleID): clip.sourceBundleID == bundleID
        }
    }
}

public struct ClipSection: Identifiable, Sendable, Equatable {
    public let title: String
    public let clips: [ClipboardEntry]
    public var id: String { title }
}

public struct SourceSummary: Identifiable, Sendable, Equatable {
    public let bundleID: String
    public let name: String
    public let count: Int
    public var id: String { bundleID }
}

extension ClipboardEntry {
    /// Every word in the query must appear in the clip's title, text, source, or kind.
    public func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            "\(title) \(text) \(sourceName) \(kind)".localizedStandardContains(word)
        }
    }

    /// When age-based cleanup removes this clip, or nil while it is pinned.
    /// Storage-budget eviction can remove an unpinned clip sooner.
    public var expiresAt: Date? {
        guard !isPinned else { return nil }
        return copiedAt.addingTimeInterval(image == nil ? HistoryStore.retention : HistoryStore.imageRetention)
    }
}

public enum ClipLibrary {
    /// Newest first, grouped into Today, Yesterday, This Week, and Earlier. Empty groups are omitted.
    public static func sections(_ clips: [ClipboardEntry], now: Date = .now, calendar: Calendar = .current) -> [ClipSection] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let titles = ["Today", "Yesterday", "This Week", "Earlier"]
        var groups: [[ClipboardEntry]] = Array(repeating: [], count: titles.count)
        for clip in clips.sorted(by: { $0.copiedAt > $1.copiedAt }) {
            let group = clip.copiedAt >= today ? 0 : clip.copiedAt >= yesterday ? 1 : clip.copiedAt >= weekStart ? 2 : 3
            groups[group].append(clip)
        }
        return zip(titles, groups).compactMap { $1.isEmpty ? nil : ClipSection(title: $0, clips: $1) }
    }

    /// Source apps by clip count, using each app's most recently observed name.
    public static func sources(_ clips: [ClipboardEntry], limit: Int = 8) -> [SourceSummary] {
        var counts: [String: (name: String, count: Int, latest: Date)] = [:]
        for clip in clips where !clip.sourceBundleID.isEmpty {
            var source = counts[clip.sourceBundleID] ?? (clip.sourceName, 0, clip.copiedAt)
            if clip.copiedAt >= source.latest { source.name = clip.sourceName; source.latest = clip.copiedAt }
            source.count += 1
            counts[clip.sourceBundleID] = source
        }
        return counts
            .map { SourceSummary(bundleID: $0.key, name: $0.value.name, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .prefix(limit)
            .map { $0 }
    }
}

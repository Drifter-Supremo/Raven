import Foundation
import Testing
@testable import ClipboardCore

private func clip(_ text: String, kind: String = "Text", source: String = "com.apple.TextEdit", name: String = "TextEdit",
                  at date: Date, pinned: Bool = false) -> ClipboardEntry {
    ClipboardEntry(id: text, text: text, sourceBundleID: source, sourceName: name, copiedAt: date, kind: kind, isPinned: pinned)
}

@Suite("Dashboard browsing")
struct LibraryTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()
    // Wednesday 2026-10-21, 15:00 New York time.
    private let now = Date(timeIntervalSince1970: 1_792_609_200)

    @Test func sectionsGroupNewestFirstAndSkipEmptyGroups() {
        let hour: TimeInterval = 3_600
        let clips = [
            clip("older pinned", at: now - 20 * 24 * hour, pinned: true),
            clip("this morning", at: now - 5 * hour),
            clip("just now", at: now - 60),
            clip("yesterday", at: now - 24 * hour),
            clip("four days ago", at: now - 4 * 24 * hour)
        ]
        let sections = ClipLibrary.sections(clips, now: now, calendar: calendar)
        #expect(sections.map(\.title) == ["Today", "Yesterday", "This Week", "Earlier"])
        #expect(sections[0].clips.map(\.text) == ["just now", "this morning"])
        #expect(sections[3].clips.map(\.text) == ["older pinned"])
        #expect(ClipLibrary.sections([clip("only today", at: now)], now: now, calendar: calendar).map(\.title) == ["Today"])
        #expect(ClipLibrary.sections([], now: now, calendar: calendar).isEmpty)
    }

    @Test func midnightBoundaryUsesCalendarDays() {
        let midnight = calendar.startOfDay(for: now)
        let sections = ClipLibrary.sections([clip("after midnight", at: midnight + 1), clip("before midnight", at: midnight - 1)],
                                            now: now, calendar: calendar)
        #expect(sections.map(\.title) == ["Today", "Yesterday"])
    }

    @Test func filtersMatchPinsKindsAndSources() {
        let text = clip("a note", at: now)
        let link = clip("https://example.test", kind: "Link", source: "com.apple.Safari", name: "Safari", at: now, pinned: true)
        #expect(ClipFilter.all.includes(text) && ClipFilter.all.includes(link))
        #expect(!ClipFilter.pinned.includes(text) && ClipFilter.pinned.includes(link))
        #expect(ClipFilter.kind("Link").includes(link) && !ClipFilter.kind("Link").includes(text))
        #expect(ClipFilter.source(bundleID: "com.apple.Safari").includes(link))
        #expect(!ClipFilter.source(bundleID: "com.apple.Safari").includes(text))
    }

    @Test func searchNeedsEveryWordAnywhere() {
        let entry = clip("Coffee order for Friday", source: "com.apple.Notes", name: "Notes", at: now)
        #expect(entry.matches(""))
        #expect(entry.matches("coffee friday"))
        #expect(entry.matches("notes coffee"))
        #expect(entry.matches("text"))
        #expect(!entry.matches("coffee monday"))
    }

    @Test func sourcesRankByCountAndUseLatestName() {
        let clips = [
            clip("1", source: "com.example.a", name: "Old Name", at: now - 100),
            clip("2", source: "com.example.a", name: "New Name", at: now),
            clip("3", source: "com.example.b", name: "Beta", at: now),
            clip("4", source: "com.example.c", name: "Alpha", at: now),
            clip("5", source: "", name: "Unknown", at: now)
        ]
        let sources = ClipLibrary.sources(clips)
        #expect(sources.map(\.name) == ["New Name", "Alpha", "Beta"])
        #expect(sources.map(\.count) == [2, 1, 1])
        #expect(ClipLibrary.sources(clips, limit: 1).count == 1)
    }

    @Test func expiryFollowsRetentionAndPins() {
        let text = clip("text", at: now)
        #expect(text.expiresAt == now + HistoryStore.retention)
        #expect(clip("pinned", at: now, pinned: true).expiresAt == nil)
    }
}

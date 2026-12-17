import AppKit
import SwiftUI
import Observation
import ClipboardCore

/// The dashboard reads the popup's history session, so pins and new copies match in both places.
@Observable
final class DashboardState {
    let popup: PopupState
    var filter: ClipFilter = .all { didSet { if filter != oldValue { selectedID = sections.first?.clips.first?.id } } }
    var query = "" { didSet { if query != oldValue { selectedID = sections.first?.clips.first?.id } } }
    var selectedID: String?
    var toast: String?
    private(set) var toastSymbol = "checkmark.circle.fill"
    var searchFocusRequest = 0
    /// Set by the grid from its width so arrow keys can move by row.
    @ObservationIgnored var columns = 1
    @ObservationIgnored private var toastGeneration = 0

    init(popup: PopupState) { self.popup = popup }

    var session: HistorySession? { popup.session }
    var entries: [ClipboardEntry] { session?.entries ?? [] }
    var visible: [ClipboardEntry] { entries.filter { filter.includes($0) && $0.matches(query) } }
    var sections: [ClipSection] { ClipLibrary.sections(visible) }
    var selected: ClipboardEntry? { entries.first { $0.id == selectedID } }
    var sources: [SourceSummary] { ClipLibrary.sources(entries) }

    var title: String {
        switch filter {
        case .all: "All Clips"
        case .pinned: "Pinned"
        case .kind(let kind): kind == "Link" ? "Links" : kind == "Image" ? "Images" : kind
        case .source(let bundleID): sources.first { $0.bundleID == bundleID }?.name ?? "App"
        }
    }

    func count(_ filter: ClipFilter) -> Int { entries.reduce(0) { $0 + (filter.includes($1) ? 1 : 0) } }

    func prepare() {
        Task { await session?.refresh() }
        reconcileSelection()
    }

    func reconcileSelection() {
        let ids = sections.flatMap(\.clips).map(\.id)
        if !ids.contains(where: { $0 == selectedID }) { selectedID = ids.first }
    }

    /// Arrow keys follow the grid as drawn: sections start new rows, and up/down keep the column when they can.
    func moveSelection(_ direction: MoveCommandDirection) {
        var cells: [(id: String, row: Int, column: Int)] = []
        var firstRow = 0
        for section in sections {
            for (index, clip) in section.clips.enumerated() {
                cells.append((clip.id, firstRow + index / columns, index % columns))
            }
            firstRow += (section.clips.count + columns - 1) / columns
        }
        guard !cells.isEmpty else { return }
        guard let current = cells.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = cells[0].id
            return
        }
        let cell = cells[current]
        switch direction {
        case .left: selectedID = cells[max(0, current - 1)].id
        case .right: selectedID = cells[min(cells.count - 1, current + 1)].id
        case .up, .down:
            let row = cell.row + (direction == .up ? -1 : 1)
            let candidates = cells.filter { $0.row == row }
            if let target = candidates.last(where: { $0.column <= cell.column }) ?? candidates.first {
                selectedID = target.id
            }
        @unknown default: break
        }
    }

    /// Places the clip on the system clipboard. Generated markers keep it from being recaptured as a new copy.
    func copy(_ clip: ClipboardEntry) {
        Task {
            let content: ClipboardContent
            do {
                content = clip.image == nil ? .text(clip.text) : try await session?.content(for: clip.id) ?? .text(clip.text)
            } catch {
                showToast("That saved image is no longer available.", symbol: "exclamationmark.triangle.fill")
                return
            }
            if ClipboardWriter.write(content, to: .general) != nil {
                showToast("Copied. Paste anywhere with ⌘V.", symbol: "checkmark.circle.fill")
            } else {
                showToast("That clip could not be copied.", symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    func togglePin(_ clip: ClipboardEntry) {
        Task { await session?.setPinned(!clip.isPinned, for: clip.id) }
    }

    var canChangePins: Bool {
        session != nil && session?.isClearing != true && session?.isUpdatingPins != true
    }

    private func showToast(_ message: String, symbol: String) {
        toastGeneration += 1
        let generation = toastGeneration
        withAnimation(.snappy(duration: 0.25)) {
            toast = message
            toastSymbol = symbol
        }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard generation == toastGeneration else { return }
            withAnimation(.easeOut(duration: 0.3)) { toast = nil }
        }
    }
}

import AppKit
import Observation
import ClipboardCore

@Observable
final class PopupState {
    var query = "" { didSet { selectedID = filtered.first?.id; preview = nil } }
    var selectedID: String?
    var preview: ClipboardEntry?
    var openGeneration = 0
    var returnAppName = "your app"
    var session: HistorySession?
    var startupError: String?
    var confirmsClear = false
    var needsPastePermission = false
    var isPasting = false
    var pasteMessage: String?
    @ObservationIgnored var onPaste: ((ClipboardEntry) -> Void)?
    @ObservationIgnored var onRequestPasteAccess: (() -> Void)?
    @ObservationIgnored var onOpenDashboard: (() -> Void)?
    @ObservationIgnored private let source = SystemClipboard()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var refreshTicks = 0

    var filtered: [ClipboardEntry] {
        (session?.entries ?? []).filter { $0.matches(query) }
    }

    var isRecording: Bool { session?.isRecording == true }
    var errorMessage: String? { startupError ?? pasteMessage ?? session?.errorMessage }

    func start() {
        Task { [self] in
            do {
                let store = try await Task.detached(priority: .utility) {
                    try HistoryStore(directory: HistoryStore.defaultDirectory)
                }.value
                let history = HistorySession(store: store, source: source)
                session = history
                await history.refresh()
                if history.errorMessage == nil, UserDefaults.standard.bool(forKey: "recordingEnabled") {
                    history.setRecording(true)
                }
                timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tick() }
                }
                timer?.tolerance = 0.15
            } catch {
                startupError = "Local history could not be opened. Quit and reopen to retry."
            }
        }
    }

    private func tick() {
        guard let session else { return }
        if isRecording && source.isAccessDenied {
            session.fail("macOS blocked clipboard access. Allow it in System Settings, then resume.")
            UserDefaults.standard.set(false, forKey: "recordingEnabled")
        }
        session.poll()
        if session.errorMessage != nil { UserDefaults.standard.set(false, forKey: "recordingEnabled") }
        refreshTicks += 1
        if refreshTicks >= 7200 {
            refreshTicks = 0
            Task { await session.refresh() }
        }
    }

    func toggleRecording() {
        guard let session, !session.isClearing else { return }
        session.setRecording(!session.isRecording)
        UserDefaults.standard.set(session.isRecording, forKey: "recordingEnabled")
        Task { await session.refresh() }
    }

    func clearHistory() {
        guard let session else { return }
        confirmsClear = false
        preview = nil
        query = ""
        selectedID = nil
        UserDefaults.standard.set(false, forKey: "recordingEnabled")
        Task { await session.clear() }
    }

    func prepare(returnAppName: String) {
        query = ""
        self.returnAppName = returnAppName
        selectedID = filtered.first?.id
        preview = nil
        confirmsClear = false
        openGeneration += 1
        Task { await session?.refresh() }
    }

    func reconcileSelection() {
        if !filtered.contains(where: { $0.id == selectedID }) { selectedID = filtered.first?.id }
        if let preview, !filtered.contains(where: { $0.id == preview.id }) { self.preview = nil }
    }

    func moveSelection(by offset: Int) {
        let items = filtered
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? 0
        let next = max(0, min(items.count - 1, current + offset))
        selectedID = items[next].id
        preview = nil
    }

    func pasteSelected(at index: Int? = nil) {
        guard !isPasting, !confirmsClear else { return }
        if let index {
            guard filtered.indices.contains(index) else { return }
            selectedID = filtered[index].id
        }
        guard let clip = filtered.first(where: { $0.id == selectedID }) else { return }
        onPaste?(clip)
    }

    func showPreview(at index: Int? = nil) {
        if let index {
            guard filtered.indices.contains(index) else { return }
            selectedID = filtered[index].id
        }
        preview = filtered.first { $0.id == selectedID }
    }
}

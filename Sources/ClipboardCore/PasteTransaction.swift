import Foundation

public struct PasteDestination: Sendable, Equatable {
    public let processID: Int32
    public let bundleID: String
    public init(processID: Int32, bundleID: String) {
        self.processID = processID
        self.bundleID = bundleID
    }
}

public enum PasteOutcome: Equatable, Sendable {
    // Event delivery is not proof that a destination accepted or inserted text.
    case eventSent, needsPermission, unavailableDestination, unavailableContent, focusChanged, clipboardChanged, cancelled, failed
}

@MainActor
public protocol PasteEnvironment: AnyObject {
    var hasPermission: Bool { get }
    var ownProcessID: Int32 { get }
    var frontmostProcessID: Int32? { get }
    var clipboardChangeCount: Int { get }
    func isRunning(_ destination: PasteDestination) -> Bool
    func hidePopup()
    func activate(_ destination: PasteDestination) -> Bool
    func settleFocus() async
    func write(_ content: ClipboardContent) -> Int?
    func sendPaste(to destination: PasteDestination) -> Bool
}

@MainActor
public enum PasteTransaction {
    public static func perform(text: String, destination: PasteDestination?, using environment: any PasteEnvironment) async -> PasteOutcome {
        await perform(loadContent: { .text(text) }, destination: destination, using: environment)
    }

    public static func perform(loadContent: @MainActor () async throws -> ClipboardContent, destination: PasteDestination?, using environment: any PasteEnvironment) async -> PasteOutcome {
        guard !Task.isCancelled else { return .cancelled }
        guard environment.hasPermission else { return .needsPermission }
        guard let destination, destination.processID != environment.ownProcessID,
              environment.isRunning(destination) else { return .unavailableDestination }
        guard environment.frontmostProcessID == destination.processID || environment.frontmostProcessID == environment.ownProcessID else { return .focusChanged }
        let originalChange = environment.clipboardChangeCount
        let content: ClipboardContent
        do { content = try await loadContent() }
        catch is CancellationError { return .cancelled }
        catch { return .unavailableContent }
        // Loading a saved image can suspend. A new copy or destination change wins.
        guard !Task.isCancelled else { return .cancelled }
        guard environment.hasPermission else { return .needsPermission }
        guard environment.isRunning(destination) else { return .unavailableDestination }
        guard environment.frontmostProcessID == destination.processID || environment.frontmostProcessID == environment.ownProcessID else { return .focusChanged }
        guard environment.clipboardChangeCount == originalChange else { return .clipboardChanged }
        environment.hidePopup()
        guard environment.activate(destination) else { return .unavailableDestination }
        await environment.settleFocus()
        guard !Task.isCancelled else { return .cancelled }
        guard environment.hasPermission else { return .needsPermission }
        guard environment.isRunning(destination) else { return .unavailableDestination }
        guard environment.frontmostProcessID == destination.processID else { return .focusChanged }
        guard environment.clipboardChangeCount == originalChange else { return .clipboardChanged }
        guard let writtenChange = environment.write(content) else { return .failed }
        // A newer copy wins. Never restore an old clipboard on a delayed timer.
        guard environment.clipboardChangeCount == writtenChange else { return .clipboardChanged }
        guard environment.frontmostProcessID == destination.processID else { return .focusChanged }
        return environment.sendPaste(to: destination) ? .eventSent : .failed
    }
}

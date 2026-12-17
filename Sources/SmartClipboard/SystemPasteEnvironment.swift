import AppKit
@preconcurrency import ApplicationServices
import ClipboardCore

final class SystemPasteEnvironment: PasteEnvironment {
    let hide: () -> Void
    private let pasteboard = NSPasteboard.general
    init(hide: @escaping () -> Void) { self.hide = hide }
    var hasPermission: Bool { AXIsProcessTrusted() }
    var ownProcessID: Int32 { ProcessInfo.processInfo.processIdentifier }
    var frontmostProcessID: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var clipboardChangeCount: Int { pasteboard.changeCount }

    func isRunning(_ destination: PasteDestination) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: destination.processID) else { return false }
        return !app.isTerminated && app.bundleIdentifier == destination.bundleID
    }

    func hidePopup() { hide() }

    func activate(_ destination: PasteDestination) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: destination.processID) else { return false }
        if app.isActive { return true }
        return app.activate(from: .current, options: [])
    }

    func settleFocus() async {
        // Give the non-activating panel time to release key focus before delivering Command-V.
        try? await Task.sleep(for: .milliseconds(120))
    }

    func write(_ content: ClipboardContent) -> Int? {
        ClipboardWriter.write(content, to: pasteboard)
    }

    func sendPaste(to destination: PasteDestination) -> Bool {
        guard hasPermission, isRunning(destination), frontmostProcessID == destination.processID,
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        // Target the remembered process instead of posting into whichever app wins a focus race.
        down.postToPid(destination.processID)
        up.postToPid(destination.processID)
        return true
    }

    static func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}

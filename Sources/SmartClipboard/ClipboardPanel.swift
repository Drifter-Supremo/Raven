import AppKit
import SwiftUI
import OSLog
import ClipboardCore

final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class PopupController: NSObject, NSWindowDelegate {
    let state = PopupState()
    private let panel: ClipboardPanel
    private var destination: PasteDestination?
    private var pasteTask: Task<Void, Never>?
    private var pasteGeneration = 0
    private var clickMonitor: Any?
    private var keyboardMonitor: Any?
    private let logger = Logger(subsystem: "com.senceretucker.smartclipboard", category: "Popup")

    override init() {
        panel = ClipboardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 504, height: 510),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        state.onPaste = { [weak self] clip in self?.paste(clip) }
        state.onRequestPasteAccess = { [weak self] in
            self?.dismiss()
            SystemPasteEnvironment.requestPermission()
        }
        panel.title = "Raven"
        panel.setAccessibilityIdentifier("smart-clipboard-popup")
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: PopupView(state: state, onDismiss: { [weak self] in
            self?.dismiss()
        }))
    }

    func toggle() {
        if panel.isVisible { dismiss() } else { show() }
    }

    func show() {
        guard !panel.isVisible else { return }
        pasteGeneration += 1
        pasteTask?.cancel()
        pasteTask = nil
        state.isPasting = false
        state.needsPastePermission = false
        let start = ContinuousClock.now
        let frontApp = NSWorkspace.shared.frontmostApplication
        if let frontApp, let bundleID = frontApp.bundleIdentifier,
           frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            destination = PasteDestination(processID: frontApp.processIdentifier, bundleID: bundleID)
        } else { destination = nil }
        state.prepare(returnAppName: frontApp?.localizedName ?? "your app")

        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
        if let screen {
            let bounds = screen.visibleFrame.insetBy(dx: 12, dy: 12)
            let size = panel.frame.size
            // Start below and just right of the cursor; clamp to the usable screen.
            let x = max(bounds.minX, min(pointer.x + 12, bounds.maxX - size.width))
            let y = max(bounds.minY, min(pointer.y - size.height - 12, bounds.maxY - size.height))
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel.makeKeyAndOrderFront(nil)
        installMonitors()
        // Measures the show call, not input-to-first-frame latency.
        let elapsed = start.duration(to: .now)
        logger.debug("Popup show call: \(String(describing: elapsed), privacy: .public)")
    }

    func dismiss() {
        panel.orderOut(nil)
        removeMonitors()
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss()
    }

    private func paste(_ clip: ClipboardEntry) {
        guard !state.isPasting else { return }
        state.pasteMessage = nil
        state.isPasting = true
        pasteGeneration += 1
        let generation = pasteGeneration
        let target = destination
        let environment = SystemPasteEnvironment { [weak self] in self?.dismiss() }
        pasteTask = Task { [weak self] in
            let outcome = await PasteTransaction.perform(loadContent: { [weak self] in
                guard let self else { throw CancellationError() }
                let content: ClipboardContent
                if clip.image != nil {
                    guard let session = self.state.session else { throw CocoaError(.fileReadNoSuchFile) }
                    content = try await session.content(for: clip.id)
                } else {
                    content = .text(clip.text)
                }
                guard !Task.isCancelled, self.pasteGeneration == generation, self.panel.isVisible,
                      !self.state.confirmsClear, self.state.session?.isClearing != true else { throw CancellationError() }
                return content
            }, destination: target, using: environment)
            guard let self, self.pasteGeneration == generation else { return }
            self.state.isPasting = false
            self.pasteTask = nil
            switch outcome {
            case .eventSent, .cancelled: break
            case .needsPermission:
                self.state.needsPastePermission = true
                self.state.pasteMessage = "Allow Accessibility access to paste into other apps."
            case .unavailableContent:
                self.state.pasteMessage = "That saved image is no longer available. Copy it again and retry."
            case .unavailableDestination:
                self.state.pasteMessage = "Click a text box in another app, reopen history, and choose again."
            case .focusChanged:
                self.state.pasteMessage = "Paste stopped because the active app changed. Reopen from your text box."
            case .clipboardChanged:
                self.state.pasteMessage = "You copied something new. Paste stopped to keep that newer copy."
            case .failed:
                self.state.pasteMessage = "The paste could not be sent. Check Accessibility access and try again."
            }
        }
    }

    private func installMonitors() {
        removeMonitors()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, event.window === self.panel, self.panel.isVisible else { return false }
                // Let input methods commit/cancel their composing text themselves.
                if let editor = self.panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
                if self.state.needsPastePermission {
                    if event.keyCode == 53 { self.state.needsPastePermission = false; return true }
                    return false
                }
                if self.state.confirmsClear {
                    if event.keyCode == 53 { self.state.confirmsClear = false; return true }
                    return false
                }
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "p" {
                    self.state.showPreview()
                    return true
                }
                if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "d" {
                    self.state.onOpenDashboard?()
                    return true
                }
                if modifiers == .command, let value = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(value) {
                    self.state.pasteSelected(at: value - 1)
                    return true
                }
                guard modifiers.intersection([.command, .control, .option]).isEmpty else { return false }
                switch event.keyCode {
                case 53:
                    if self.state.preview != nil { self.state.preview = nil }
                    else if self.state.confirmsClear { self.state.confirmsClear = false }
                    else { self.dismiss() }
                case 125: self.state.moveSelection(by: 1)
                case 126: self.state.moveSelection(by: -1)
                case 36, 76: self.state.pasteSelected()
                default: return false
                }
                return true
            }
            return handled ? nil : event
        }
    }

    private func removeMonitors() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
        clickMonitor = nil
        keyboardMonitor = nil
    }
}

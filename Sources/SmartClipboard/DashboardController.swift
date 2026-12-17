import AppKit
import SwiftUI

/// A regular window for browsing history, beside the quick popup. Closing it leaves Raven running in the Dock and menu bar.
final class DashboardController: NSObject, NSWindowDelegate {
    let state: DashboardState
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?
    private static let frameName = "SmartClipboardDashboard"

    init(popup: PopupState) {
        state = DashboardState(popup: popup)
        super.init()
    }

    var isKeyWindow: Bool { window?.isKeyWindow == true }

    func show() {
        let window = window ?? makeWindow()
        let frontApp = NSWorkspace.shared.frontmostApplication
        if !NSApp.isActive, frontApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = frontApp
        }
        state.prepare()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func focusSearch() { state.searchFocusRequest += 1 }

    func windowWillClose(_ notification: Notification) {
        // Hand focus back to the app the dashboard was opened from, so typing continues there.
        if NSApp.isActive, let previousApp, !previousApp.isTerminated {
            previousApp.activate(from: .current, options: [])
        }
        previousApp = nil
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: DashboardView(state: state))
        hosting.sceneBridgingOptions = [.toolbars, .title]
        hosting.sizingOptions = [.minSize]
        // Not NSWindow(contentViewController:), which binds the title to the controller and hides navigationTitle.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.setAccessibilityIdentifier("smart-clipboard-dashboard")
        window.delegate = self
        if !window.setFrameUsingName(Self.frameName) {
            window.setContentSize(NSSize(width: 1180, height: 760))
            window.center()
        }
        window.setFrameAutosaveName(Self.frameName)
        self.window = window
        return window
    }
}

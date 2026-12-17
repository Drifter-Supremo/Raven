import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let toggleClipboard = Self("toggleClipboard", initial: .init(.v, modifiers: [.control, .option]))
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popup: PopupController!
    private var dashboard: DashboardController!
    private var shortcutTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditingMenu()
        popup = PopupController()
        dashboard = DashboardController(popup: popup.state)
        popup.state.onOpenDashboard = { [weak self] in
            self?.popup.dismiss()
            self?.dashboard.show()
        }
        popup.state.start()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "bird", accessibilityDescription: "Raven")
            button.toolTip = "Raven · ⌃⌥V"
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        shortcutTask = Task { [weak self] in
            for await _ in KeyboardShortcuts.events(.keyUp, for: .toggleClipboard) {
                self?.popup.toggle()
            }
        }
        // Capture must keep running with no windows open; only Quit Raven or ⌘Q ends it.
        ProcessInfo.processInfo.disableAutomaticTermination("Clipboard history is recording")
        ProcessInfo.processInfo.disableSuddenTermination()
        // A normal launch opens the library; closing it leaves capture in the menu bar.
        dashboard.show()
    }

    // Closing the dashboard never quits the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Opening the app again from Finder, Spotlight, or Launchpad brings up the full dashboard.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dashboard.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcutTask?.cancel()
        popup.dismiss()
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            popup.dismiss()
            let menu = NSMenu()
            let title = NSMenuItem(title: "Raven · Clipboard history", action: nil, keyEquivalent: "")
            menu.addItem(title)
            menu.addItem(.separator())
            let open = menu.addItem(withTitle: "Open clipboard history", action: #selector(openPopup), keyEquivalent: "")
            open.target = self
            let openDashboard = menu.addItem(withTitle: "Open Dashboard", action: #selector(showDashboard), keyEquivalent: "d")
            openDashboard.target = self
            let pause = menu.addItem(withTitle: popup.state.isRecording ? "Pause clipboard history" : "Resume clipboard history", action: #selector(toggleRecording), keyEquivalent: "")
            pause.target = self
            pause.isEnabled = popup.state.session != nil
            let clear = menu.addItem(withTitle: "Clear saved history…", action: #selector(confirmClear), keyEquivalent: "")
            clear.target = self
            clear.isEnabled = popup.state.session?.entries.isEmpty == false
            menu.addItem(.separator())
            let login = menu.addItem(withTitle: "Open at login", action: #selector(toggleLoginItem), keyEquivalent: "")
            login.target = self
            login.state = LoginItem.isEnabled ? .on : .off
            let quit = menu.addItem(withTitle: "Quit Raven", action: #selector(quit), keyEquivalent: "q")
            quit.target = self
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            popup.toggle()
        }
    }

    @objc private func toggleRecording() { popup.state.toggleRecording() }
    @objc private func toggleLoginItem() { LoginItem.setEnabled(!LoginItem.isEnabled) }
    @objc private func confirmClear() { popup.show(); popup.state.confirmsClear = true }
    @objc private func openPopup() { popup.show() }
    @objc private func showDashboard() { dashboard.show() }
    @objc private func findInDashboard() { dashboard.focusSearch() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func installEditingMenu() {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Raven", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Find…", action: #selector(findInDashboard), keyEquivalent: "f").target = self
        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        menu.addItem(editItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApp.mainMenu = menu
        NSApp.windowsMenu = windowMenu
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(findInDashboard): dashboard?.isKeyWindow == true
        case #selector(toggleRecording): popup?.state.session != nil
        case #selector(confirmClear): popup?.state.session?.entries.isEmpty == false
        default: true
        }
    }
}

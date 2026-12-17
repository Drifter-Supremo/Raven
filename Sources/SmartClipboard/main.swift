import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Stay in the Dock while running, so its dot shows that capture is alive even with no windows open.
app.setActivationPolicy(.regular)
app.run()

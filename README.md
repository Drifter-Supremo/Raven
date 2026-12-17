<img src="Resources/Icon/Raven.png" width="104" alt="Raven app icon">

# Raven

A clipboard manager for macOS. Press ⌃⌥V to open your recent copies at the cursor, then pick one to paste it into the app you were using. Ravens stash things and remember every hiding spot. So does this.

Raven is native Swift and makes no network requests. Your history stays on your Mac.

<img src="docs/raven-demo.gif" width="800" alt="Raven opens over a note, a search for trail finds a saved link, and Return pastes it into the note">

## Quick start

You need an Apple Silicon Mac running macOS 26 or later, and Xcode with Swift 6.2 or newer.

```sh
git clone https://github.com/Drifter-Supremo/Raven.git
cd Raven
./scripts/run.sh release
```

The script builds Raven, signs it locally, installs it in Applications and opens it. No Apple Developer account is needed.

On first launch:

1. Click **Enable clipboard history**. Nothing is saved until you do.
2. Copy something, then press **⌃⌥V**.
3. Choose a clip. macOS asks for Accessibility access the first time, because Raven presses ⌘V for you. History works without it.

## Shortcuts

| Where | Action | Shortcut |
| --- | --- | --- |
| Anywhere | Open or close the popup | ⌃⌥V |
| Popup | Search | Start typing |
| Popup | Paste the selected clip | Return |
| Popup | Paste one of the first nine clips | ⌘1 to ⌘9 |
| Popup | Preview an image | ⌘P |
| Popup | Open the dashboard | ⌘D |
| Popup | Close | Esc |
| Dashboard | Search | ⌘F |
| Dashboard | Copy the selected clip | Return |

The dashboard shows your full history, grouped by day, with filters for pins, text, links, images and source apps. Pinned clips stay until you unpin or clear them.

Closing the dashboard leaves Raven running. Right-click its menu bar icon to pause history, clear it, turn on **Open at login** or quit.

## Privacy

- History is **not encrypted**. It is stored in `~/Library/Application Support/Smart Clipboard/` with owner-only file permissions.
- Raven skips copies that apps mark as private or temporary, and copies made in common password managers.
- It rejects text that looks like an API key, private key, password assignment or payment card number.
- These checks can miss things, and text inside images is not checked. Pause history before sensitive work.
- Text is kept for 30 days and images for 7, up to 1,000 clips. Total storage is capped at 2 GB.

## Limits

- Raven saves plain text, links and PNG or TIFF images. It does not save rich formatting or copied files.
- Copies arriving from another device through Universal Clipboard are skipped.
- The clipboard is checked twice a second, so very fast back-to-back copies can be missed.
- The shortcut and cleanup limits do not have a settings screen yet.

## How it works

`ClipboardCore` holds the capture rules, history and paste logic. `SmartClipboard`, the app's original name, holds the popup and dashboard. The popup is a non-activating AppKit panel with SwiftUI inside, so it can take keystrokes without taking focus from your app. Before pasting, Raven checks that the same app is still in front and that nothing new was copied.

Some tools borrow the clipboard and then put the old contents back. Raven treats a clip that returns within three seconds as a restore, so an old clip does not jump to the top.

The signing script creates a certificate in `.local-signing/`, which Git ignores. Keep that folder between builds so macOS remembers Raven's permissions, and do not share it.

## Tests

```sh
swift test
```

Tests use made-up data and private pasteboards. They do not read your clipboard.

## Credits

Raven uses [GRDB](https://github.com/groue/GRDB.swift) for storage and [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) for the global shortcut. Both use the MIT license.

## License

[MIT](LICENSE)

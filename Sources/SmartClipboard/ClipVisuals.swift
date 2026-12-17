import SwiftUI
import ImageIO
import ClipboardCore

/// Shared by the popup and dashboard. Ages refresh by the minute, never by the second.
enum ClipAge {
    static func text(_ copiedAt: Date, asOf now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(copiedAt) / 60))
        switch minutes {
        case 0: return "Just now"
        case 1..<60: return "\(minutes) min ago"
        case 60..<1_440: return "\(minutes / 60) hr ago"
        default:
            let days = minutes / 1_440
            return "\(days) \(days == 1 ? "day" : "days") ago"
        }
    }
}

/// Loads a saved image off the main thread. With a pixel limit, ImageIO decodes a downsampled copy
/// so a grid of large previews stays light. Decoded images are cached for the session.
struct SavedImageView: View {
    let url: URL
    var contentMode: ContentMode = .fit
    var maxPixelSize: Int? = nil
    @State private var image: NSImage?
    @State private var failed = false

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 300
        return cache
    }()

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: failed ? "exclamationmark.triangle" : "photo")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(failed ? "Image unavailable" : "Loading image")
            }
        }
        .task(id: url) {
            let key = "\(maxPixelSize ?? 0)|\(url.path)" as NSString
            if let cached = Self.cache.object(forKey: key) {
                image = cached
                return
            }
            image = nil
            failed = false
            let file = url
            let limit = maxPixelSize
            let decoded = await Task.detached(priority: .utility) { Self.decode(file, maxPixelSize: limit) }.value
            guard !Task.isCancelled else { return }
            image = decoded.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            if let image { Self.cache.setObject(image, forKey: key) }
            failed = image == nil
        }
    }

    nonisolated private static func decode(_ url: URL, maxPixelSize: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        guard let maxPixelSize else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// The real icon of the app a clip came from, with a neutral fallback for apps no longer installed.
struct AppIconView: View {
    let bundleID: String
    var size: CGFloat = 16

    private static var icons: [String: NSImage?] = [:]

    var body: some View {
        if let icon = Self.icon(for: bundleID) {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.8))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }

    private static func icon(for bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        icons[bundleID] = icon
        return icon
    }
}

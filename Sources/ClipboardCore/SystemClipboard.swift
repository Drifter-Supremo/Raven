import AppKit

@MainActor
public final class SystemClipboard: ClipboardSource {
    private let pasteboard: NSPasteboard
    private let frontmost: () -> (bundleID: String?, name: String)

    public init(pasteboard: NSPasteboard = .general, frontmost: @escaping () -> (bundleID: String?, name: String) = {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.bundleIdentifier, app?.localizedName ?? "Unknown app")
    }) {
        self.pasteboard = pasteboard
        self.frontmost = frontmost
    }
    public var changeCount: Int { pasteboard.changeCount }
    public var types: Set<String> { Set((pasteboard.types ?? []).map(\.rawValue)) }
    public var sourceBundleID: String? { frontmost().bundleID }
    public var sourceName: String { frontmost().name }
    public var isAccessDenied: Bool { pasteboard.accessBehavior == .alwaysDeny }

    public func readContent() -> ClipboardContent? {
        // Do not request payloads while macOS has explicitly denied access.
        guard !isAccessDenied else { return nil }
        let items = pasteboard.pasteboardItems ?? []
        // File references and multi-item copies remain separate future features.
        guard items.count == 1, let item = items.first else { return nil }
        let itemTypes = Set(item.types.map(\.rawValue))
        guard CapturePolicy.allowsMetadata(types: itemTypes, sourceBundleID: sourceBundleID) else { return nil }
        if item.types.contains(NSPasteboard.PasteboardType("org.nspasteboard.source")) {
            // The marker is advisory only: it can veto capture, never override a blocked foreground app.
            let declaredSource = item.string(forType: .init("org.nspasteboard.source"))
            guard CapturePolicy.allowsMetadata(types: itemTypes, sourceBundleID: declaredSource) else { return nil }
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] where item.types.contains(type) {
            guard let data = item.data(forType: type), !data.isEmpty,
                  data.count <= CapturePolicy.maximumImageBytes else { return nil }
            return .image(ClipboardImage(data: data, type: type.rawValue))
        }
        guard !CapturePolicy.containsImage(itemTypes),
              let text = item.string(forType: .string) ?? item.string(forType: .URL) else { return nil }
        return .text(text)
    }
}

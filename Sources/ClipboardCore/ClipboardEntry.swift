import Foundation
import CryptoKit

public struct ClipboardImage: Sendable, Equatable {
    public let data: Data
    public let type: String
    public init(data: Data, type: String) { self.data = data; self.type = type }
}

public enum ClipboardContent: Sendable, Equatable {
    case text(String)
    case image(ClipboardImage)
}

public struct StoredImage: Sendable, Equatable {
    public let originalURL: URL
    public let thumbnailURL: URL
    public let previewURL: URL
    public let type: String
    public let width: Int
    public let height: Int
    public let byteCount: Int
}

public struct CaptureCandidate: Sendable {
    public let content: ClipboardContent
    public var text: String { if case .text(let text) = content { text } else { "" } }
    public let sourceBundleID: String
    public let sourceName: String
    public let types: Set<String>
    public let copiedAt: Date

    public init(text: String, sourceBundleID: String, sourceName: String, types: Set<String>, copiedAt: Date = .now) {
        self.init(content: .text(text), sourceBundleID: sourceBundleID, sourceName: sourceName, types: types, copiedAt: copiedAt)
    }

    public init(content: ClipboardContent, sourceBundleID: String, sourceName: String, types: Set<String>, copiedAt: Date = .now) {
        self.content = content
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.types = types
        self.copiedAt = copiedAt
    }
}

public struct ClipboardEntry: Identifiable, Sendable, Equatable {
    public let id: String
    public let text: String
    public let sourceBundleID: String
    public let sourceName: String
    public let copiedAt: Date
    public let kind: String
    public let image: StoredImage?
    public let isPinned: Bool

    public init(candidate: CaptureCandidate, image: StoredImage? = nil) {
        id = Self.identifier(for: candidate.content)
        text = candidate.text
        sourceBundleID = candidate.sourceBundleID
        sourceName = String(candidate.sourceName.prefix(128))
        copiedAt = candidate.copiedAt
        let url = URL(string: candidate.text.trimmingCharacters(in: .whitespacesAndNewlines))
        kind = image != nil ? "Image" : ["https", "http"].contains(url?.scheme?.lowercased() ?? "") && url?.host != nil ? "Link" : "Text"
        self.image = image
        self.isPinned = false
    }

    public init(id: String, text: String, sourceBundleID: String, sourceName: String, copiedAt: Date, kind: String, image: StoredImage? = nil, isPinned: Bool = false) {
        self.id = id; self.text = text; self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName; self.copiedAt = copiedAt; self.kind = kind
        self.image = image
        self.isPinned = isPinned
    }

    public static func identifier(for content: ClipboardContent) -> String {
        switch content {
        case .text(let text): return digest(Data(text.utf8))
        case .image(let image): return "image-" + digest(Data(image.type.utf8) + image.data)
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public var title: String {
        if let image { return "Image · \(image.width) × \(image.height)" }
        return String(text.prefix(300)).replacingOccurrences(of: "\n", with: " ")
    }
    public var symbol: String { image != nil ? "photo" : kind == "Link" ? "link" : "text.alignleft" }
}

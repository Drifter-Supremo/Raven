import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageAssetError: Error { case unavailable }

/// ImageIO work runs on HistoryStore's actor, away from the UI. Original bytes
/// stay intact; only the two display derivatives are downsampled.
struct ImageAssets: Sendable {
    let directory: URL

    init(directory: URL) throws {
        self.directory = directory
        try Self.makeDirectory(directory)
    }

    func save(_ image: ClipboardImage, id: String) throws -> StoredImage? {
        guard CapturePolicy.imageTypes.contains(image.type),
              !image.data.isEmpty, image.data.count <= CapturePolicy.maximumImageBytes,
              let source = CGImageSourceCreateWithData(image.data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == image.type,
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let rawHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              rawWidth > 0, rawHeight > 0, rawWidth <= 16_384, rawHeight <= 16_384,
              rawWidth * rawHeight <= CapturePolicy.maximumImagePixels,
              let thumbnail = Self.render(source, maxSize: 256),
              let preview = Self.render(source, maxSize: 1_600) else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let rotated = (5...8).contains(orientation)
        let result = try reference(id: id, type: image.type,
                                   width: rotated ? rawHeight : rawWidth,
                                   height: rotated ? rawWidth : rawHeight,
                                   byteCount: image.data.count + thumbnail.count + preview.count)
        if isAvailable(result) { return result }

        let staging = directory.appendingPathComponent("pending-" + UUID().uuidString, isDirectory: true)
        try Self.makeDirectory(staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        for (name, bytes) in [(result.originalURL.lastPathComponent, image.data), ("thumbnail.png", thumbnail), ("preview.png", preview)] {
            let file = staging.appendingPathComponent(name)
            try bytes.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        let destination = result.originalURL.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: staging, to: destination)
        return result
    }

    func reference(id: String, type: String, width: Int, height: Int, byteCount: Int) throws -> StoredImage {
        guard Self.isImageID(id), CapturePolicy.imageTypes.contains(type), width > 0, height > 0 else { throw ImageAssetError.unavailable }
        let folder = directory.appendingPathComponent(id, isDirectory: true)
        return StoredImage(originalURL: folder.appendingPathComponent(type == "public.png" ? "original.png" : "original.tiff"),
                           thumbnailURL: folder.appendingPathComponent("thumbnail.png"),
                           previewURL: folder.appendingPathComponent("preview.png"),
                           type: type, width: width, height: height, byteCount: byteCount)
    }

    func isAvailable(_ image: StoredImage) -> Bool {
        [image.originalURL, image.thumbnailURL, image.previewURL].allSatisfy {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map { $0.isRegularFile == true && $0.isSymbolicLink != true } ?? false
        }
    }

    func read(_ image: StoredImage, id: String) throws -> ClipboardContent {
        guard isAvailable(image),
              let size = try image.originalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= CapturePolicy.maximumImageBytes else { throw ImageAssetError.unavailable }
        let bytes = try Data(contentsOf: image.originalURL)
        let content = ClipboardContent.image(ClipboardImage(data: bytes, type: image.type))
        guard ClipboardEntry.identifier(for: content) == id else { throw ImageAssetError.unavailable }
        return content
    }

    /// Run after database commits and at startup. An interrupted save can leave
    /// files without a row, but can never leave them outside this owned folder.
    func removeUnreferenced(keeping ids: Set<String>) throws {
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let name = file.lastPathComponent
            if (Self.isImageID(name) && !ids.contains(name)) || name.hasPrefix("pending-") {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func isImageID(_ id: String) -> Bool {
        id.hasPrefix("image-") && id.count == 70 && id.dropFirst(6).allSatisfy { "0123456789abcdef".contains($0) }
    }

    private static func makeDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    private static func render(_ source: CGImageSource, maxSize: Int) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                      kCGImageSourceCreateThumbnailWithTransform: true,
                                      kCGImageSourceThumbnailMaxPixelSize: maxSize,
                                      kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

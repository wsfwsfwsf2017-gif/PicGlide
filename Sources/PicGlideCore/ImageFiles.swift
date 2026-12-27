import Foundation
import CoreGraphics
import ImageIO
import Darwin

public enum SavePolicy: Sendable {
    case replaceExisting, createNew
}

/// Freeze the user's choice before decoding, rendering or encoding starts.
public struct SaveTarget: Sendable {
    public let url: URL
    public let expected: FileFingerprint?

    private init(url: URL, expected: FileFingerprint?) {
        self.url = url
        self.expected = expected
    }

    public static func confirmed(_ selection: URL) throws -> Self {
        // Never follow a link at the destination, including a dangling one.
        let url = selection.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
            .appendingPathComponent(selection.lastPathComponent)
        var entry = stat()
        if lstat(url.path, &entry) == 0 {
            return Self(url: url, expected: try FileFingerprint.read(url))
        }
        let code = errno
        guard code == ENOENT else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        return Self(url: url, expected: nil)
    }

    public static func original(_ url: URL, fingerprint: FileFingerprint) -> Self {
        Self(url: url, expected: fingerprint)
    }

    @discardableResult
    public func save(image: CGImage, format: ImageFormat) throws -> FileFingerprint {
        try ImageFiles.save(image: image, format: format, to: url, expected: expected,
                            policy: expected == nil ? .createNew : .replaceExisting)
    }
}

public enum ImageFiles {
    public static func images(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            .filter { ImageFormat.supports($0) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { $0.standardizedFileURL.resolvingSymlinksInPath() }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    @discardableResult
    public static func save(image: CGImage, format: ImageFormat, to url: URL,
                            expected: FileFingerprint? = nil, policy: SavePolicy = .replaceExisting) throws -> FileFingerprint {
        let manager = FileManager.default
        if policy == .createNew {
            var entry = stat()
            if lstat(url.path, &entry) == 0 { throw AutomationError("output_exists", "输出路径已存在，请选择新文件。") }
        }
        if let expected, (try? FileFingerprint.read(url)) != expected { throw PicGlideError.externallyChanged }
        if manager.fileExists(atPath: url.path), !manager.isWritableFile(atPath: url.path) {
            throw PicGlideError.readOnly
        }
        let directory = url.deletingLastPathComponent()
        guard manager.isWritableFile(atPath: directory.path) else { throw PicGlideError.readOnly }
        let data = try ImageCodec.encode(image, format: format)
        let temporary = directory.appendingPathComponent(".picglide-\(UUID().uuidString).tmp")
        defer { try? manager.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        guard let source = CGImageSourceCreateWithURL(temporary as CFURL, nil),
              CGImageSourceGetCount(source) == 1,
              let validated = CGImageSourceCreateImageAtIndex(source, 0,
                    [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              validated.width == image.width, validated.height == image.height
        else { throw PicGlideError.encodingFailed }
        if policy == .createNew {
            // Commit without a check/rename race, including dangling symlinks.
            guard renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
                let code = errno
                if code == EEXIST { throw AutomationError("output_exists", "输出路径已存在，请选择新文件。") }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
        } else if expected != nil || manager.fileExists(atPath: url.path) {
            if let expected, (try? FileFingerprint.read(url)) != expected { throw PicGlideError.externallyChanged }
            _ = try manager.replaceItemAt(url, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: url)
        }
        return try FileFingerprint.read(url)
    }
}

public actor ImageLoader {
    private var cache: [URL: (FileFingerprint, RenderedImage)] = [:]
    private var folder: URL?
    private var folderModified: Date?
    private var listing: [URL] = []

    public init() {}

    public func files(around url: URL, refreshing: Bool = false) -> [URL] {
        let directory = url.deletingLastPathComponent()
        let modified = (try? FileManager.default.attributesOfItem(atPath: directory.path))?[.modificationDate] as? Date
        if refreshing || folder != directory || modified == nil || modified != folderModified {
            listing = (try? ImageFiles.images(in: directory)) ?? []
            folder = directory
            folderModified = modified
        }
        // Keep a hidden or moved document navigable without polluting the cached directory.
        if listing.contains(url) { return listing }
        var result = listing
        result.insert(url, at: result.firstIndex {
            $0.lastPathComponent.localizedStandardCompare(url.lastPathComponent) == .orderedDescending
        } ?? result.endIndex)
        return result
    }

    public func neighbour(of url: URL, offset: Int) throws -> (ImageMetadata, RenderedImage, [URL])? {
        let paths = files(around: url)
        guard let current = paths.firstIndex(of: url), offset == 1 || offset == -1 else { return nil }
        var index = current + offset
        var failure: Error?
        while paths.indices.contains(index) {
            try Task.checkCancellation()
            do { return try load(paths[index]) }
            catch { failure = error }
            index += offset
        }
        if let failure { throw failure }
        return nil
    }

    public func preview(for url: URL, matching fingerprint: FileFingerprint) -> RenderedImage? {
        guard let cached = cache[url], cached.0 == fingerprint else { return nil }
        return cached.1
    }

    public func load(_ inputURL: URL) throws -> (ImageMetadata, RenderedImage, [URL]) {
        let url = inputURL.standardizedFileURL.resolvingSymlinksInPath()
        let metadata = try ImageMetadata.read(url)
        let frame: RenderedImage
        if let cached = preview(for: url, matching: metadata.fingerprint) { frame = cached }
        else {
            frame = RenderedImage(image: try ImageCodec.decode(url, maxDimension: 2048, matching: metadata.fingerprint),
                                  bounds: metadata.bounds)
            cache[url] = (metadata.fingerprint, frame)
        }
        let listing = files(around: url)
        if let index = listing.firstIndex(of: url) {
            let retained = Set(listing[max(0, index - 1)...min(listing.count - 1, index + 1)])
            cache = cache.filter { retained.contains($0.key) }
        }
        return (metadata, frame, listing)
    }

    public func preload(_ urls: [URL]) {
        for url in urls where cache[url] == nil {
            guard !Task.isCancelled,
                  let metadata = try? ImageMetadata.read(url),
                  let image = try? ImageCodec.decode(url, maxDimension: 2048, matching: metadata.fingerprint) else { continue }
            cache[url] = (metadata.fingerprint, RenderedImage(image: image, bounds: metadata.bounds))
        }
        // Neighbour tasks can outlive navigation; do not retain stale folders.
        if cache.count > 3 { cache.removeAll() }
    }

    @discardableResult
    public func invalidate(_ inputURL: URL) -> [URL] {
        let url = inputURL.standardizedFileURL.resolvingSymlinksInPath()
        cache.removeValue(forKey: url)
        return files(around: url, refreshing: true)
    }
}

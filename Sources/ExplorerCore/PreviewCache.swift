import Foundation

/// Size and modification date of a file.
/// A later save of the same path has a different stamp, so a preview drawn from the earlier bytes is not reused.
public struct PreviewStamp: Equatable, Hashable {
    public let byteCount: Int64
    public let modified: TimeInterval

    public init(byteCount: Int64, modified: TimeInterval) {
        self.byteCount = byteCount
        self.modified = modified
    }

    /// Nil when the file's size cannot be read. Callers then skip the cache and decode again.
    public static func read(_ url: URL) -> PreviewStamp? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        guard let byteCount = values?.fileSize else { return nil }
        let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return PreviewStamp(byteCount: Int64(byteCount), modified: modified)
    }
}

/// Remembers one rendered preview per path and pixel size.
/// The bitmap is returned only while the file still has the size and modification date it was drawn from.
public final class PreviewCache<Image: AnyObject> {
    private final class Entry: NSObject {
        let stamp: PreviewStamp
        let image: Image

        init(stamp: PreviewStamp, image: Image) {
            self.stamp = stamp
            self.image = image
        }
    }

    private let cache = NSCache<NSString, Entry>()
    private var keys: [String: Set<String>] = [:]

    public init() {}

    /// The cached image when `url` still matches `stamp`. A changed file returns nil and drops the stale bitmap.
    public func image(for url: URL, maxPixel: Int, stamp: PreviewStamp) -> Image? {
        let path = identity(url)
        let key = cacheKey(path: path, maxPixel: maxPixel)
        guard let entry = cache.object(forKey: key as NSString) else { return nil }
        guard entry.stamp == stamp else {
            cache.removeObject(forKey: key as NSString)
            keys[path]?.remove(key)
            return nil
        }
        return entry.image
    }

    /// Looks the file up by the stamp it has right now.
    public func imageIfCurrent(for url: URL, maxPixel: Int) -> Image? {
        guard let stamp = PreviewStamp.read(url) else { return nil }
        return image(for: url, maxPixel: maxPixel, stamp: stamp)
    }

    public func store(_ image: Image, for url: URL, maxPixel: Int, stamp: PreviewStamp) {
        let path = identity(url)
        let key = cacheKey(path: path, maxPixel: maxPixel)
        cache.setObject(Entry(stamp: stamp, image: image), forKey: key as NSString)
        keys[path, default: []].insert(key)
    }

    /// Keeps the image only when the file still matches `stamp`, so a decode that overlapped a save is not cached.
    public func storeIfUnchanged(_ image: Image, for url: URL, maxPixel: Int, stamp: PreviewStamp) {
        guard PreviewStamp.read(url) == stamp else { return }
        store(image, for: url, maxPixel: maxPixel, stamp: stamp)
    }

    /// Drops every pixel size for this file, including a save that lands on the same size and date.
    public func invalidate(_ url: URL) {
        let path = identity(url)
        for key in keys[path] ?? [] {
            cache.removeObject(forKey: key as NSString)
        }
        keys[path] = nil
    }

    private func identity(_ url: URL) -> String {
        url.standardized.path
    }

    private func cacheKey(path: String, maxPixel: Int) -> String {
        "\(maxPixel)\n\(path)"
    }
}

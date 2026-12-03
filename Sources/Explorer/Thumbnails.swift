import AppKit
import ExplorerCore
import ImageIO

enum Thumbnails {
    private static let cache = PreviewCache<NSImage>()

    static func image(for url: URL, maxPixel: CGFloat, completion: @escaping (NSImage?) -> Void) {
        let pixel = Int(maxPixel.rounded())
        if let cached = cache.imageIfCurrent(for: url, maxPixel: pixel) {
            completion(cached)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            // Taken before the read. The bitmap is kept only when the file still has this stamp afterwards.
            let before = PreviewStamp.read(url)
            let rendered = render(url: url, maxPixel: maxPixel)
            DispatchQueue.main.async {
                let image = rendered.map { cgImage in
                    NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
                }
                if let image, let before {
                    cache.storeIfUnchanged(image, for: url, maxPixel: pixel, stamp: before)
                }
                completion(image)
            }
        }
    }

    /// Drops every cached size of this file so the next preview decodes the bytes now on disk.
    static func invalidate(_ url: URL) {
        cache.invalidate(url)
    }

    private static func render(url: URL, maxPixel: CGFloat) -> CGImage? {
        // ImageIO remembers a file URL and can decode a later save as the previous picture.
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

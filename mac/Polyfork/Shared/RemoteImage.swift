import ImageIO
import SwiftUI
#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
extension Image {
    init(platformImage: UIImage) { self.init(uiImage: platformImage) }
}
#else
import AppKit
typealias PlatformImage = NSImage
extension Image {
    init(platformImage: NSImage) { self.init(nsImage: platformImage) }
}
#endif

// Shared by the iPhone app and the native Mac app.

/// An image that reloads whenever its URL changes. The picture already shown
/// stays until the new one has arrived, then the new one fades in over it, so
/// an AI edit reads as a change rather than a flash of blank.
struct RemoteImage<Placeholder: View>: View {
    let url: URL
    var contentMode: ContentMode = .fit
    /// Thumbnails carry their revision in the URL and may come from the cache;
    /// a board render is always fetched fresh.
    var cached = true
    /// Decodes no larger than this many pixels on the long side: a grid of
    /// photos then holds thumbnails in memory, not full-size originals.
    var maxPixelSize: CGFloat? = nil
    /// Shown in place of the broken-image symbol when the image can't be had
    /// (a work with nothing drawn yet has no thumbnail).
    var failure: AnyView?
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var image: PlatformImage?
    @State private var generation = 0
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(platformImage: image).resizable().aspectRatio(contentMode: contentMode)
                    .id(generation)
                    .transition(.opacity)
            } else if failed, let failure {
                failure
            } else if failed {
                Image(systemName: "photo").font(.title2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(String(localized: "图片加载失败"))
            } else {
                placeholder()
            }
        }
        .animation(.easeOut(duration: 0.25), value: generation)
        .task(id: url) {
            failed = false
            let key = RemoteImageLoader.key(url, maxPixelSize)
            // Already decoded (scrolling back, returning to a page): show it at once, no fade.
            if cached, let hit = RemoteImageLoader.memory.object(forKey: key) {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { image = hit }
                return
            }
            var request = URLRequest(url: url)
            request.cachePolicy = cached ? .returnCacheDataElseLoad : .reloadIgnoringLocalCacheData
            do {
                let (data, response) = try await RemoteImageLoader.session.data(for: request)
                // A local file (a rendered preview) has no status code.
                guard url.isFileURL || (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                // Decode off the main thread: a full board is a few megapixels.
                guard let ui = await RemoteImageLoader.decode(data, maxPixelSize: maxPixelSize) else { throw URLError(.cannotDecodeContentData) }
                if cached { RemoteImageLoader.remember(ui, for: key) }
                image = ui
                generation += 1
            } catch is CancellationError {
            } catch {
                if image == nil { failed = true }
            }
        }
    }
}

enum RemoteImageLoader {
    /// A cache big enough for a screenful of thumbnails across launches.
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    /// Decoded pictures, so a page met again draws without decoding again.
    /// Bounded by the bytes the bitmaps take; the system empties it under memory pressure.
    static let memory: NSCache<NSString, PlatformImage> = {
        let c = NSCache<NSString, PlatformImage>()
        c.totalCostLimit = 96 << 20
        return c
    }()

    static func key(_ url: URL, _ maxPixelSize: CGFloat?) -> NSString {
        "\(url.absoluteString)#\(Int(maxPixelSize ?? 0))" as NSString
    }

    static func remember(_ image: PlatformImage, for key: NSString) {
        #if canImport(UIKit)
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        #else
        let pixels = image.size.width * image.size.height
        #endif
        memory.setObject(image, forKey: key, cost: Int(pixels) * 4)
    }

    static func decode(_ data: Data, maxPixelSize: CGFloat? = nil) async -> PlatformImage? {
        if let maxPixelSize {
            return await downsample(data, to: maxPixelSize)
        }
        return await Task.detached(priority: .userInitiated) {
            #if canImport(UIKit)
            guard let image = UIImage(data: data) else { return nil }
            return await image.byPreparingForDisplay() ?? image
            #else
            return NSImage(data: data)
            #endif
        }.value
    }

    /// Decodes straight to a smaller bitmap with ImageIO, never holding the full-size one.
    private static func downsample(_ data: Data, to maxPixelSize: CGFloat) async -> PlatformImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            #if canImport(UIKit)
            return UIImage(cgImage: cg)
            #else
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            #endif
        }.value
    }
}

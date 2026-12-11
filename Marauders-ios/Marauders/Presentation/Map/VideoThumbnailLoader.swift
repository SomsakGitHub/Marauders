//
//  VideoThumbnailLoader.swift
//  Marauders
//

import AVFoundation
import ImageIO
import UIKit

/// Generates and caches small thumbnails for map pins and profile grids (HTTPS only): a frame of a clip's stream, or the
/// first photo of a photo post. It also loads and reduces the photos of a photo post for the feed and the viewer.
actor VideoThumbnailLoader: FeedPhotoLoading {
    private var cache: [URL: UIImage] = [:]
    private let maxCacheCount = 40

    /// Where the bytes of a photo come from; the tests hand in a fake.
    private let photoData: @Sendable (URL) async throws -> Data
    /// The photos reduced to a thumbnail, apart from the video frames above, so those are untouched. `photoKeys` holds
    /// the same keys oldest first, so the oldest photo is the one dropped when the cache is full.
    private var photoCache: [PhotoKey: UIImage] = [:]
    private var photoKeys: [PhotoKey] = []
    private let maxPhotoCacheCount = 40
    /// Only a photo asked for at this size or smaller is kept. A bigger one is a page's photo, which that page holds
    /// while it is on screen: a copy here would keep a screen-sized picture alive after the page has gone.
    private let largestCachedPhotoSize = 512
    /// The largest long side a photo is ever asked for at, in pixels: far past any photo, so it never shrinks one.
    private static let largestPhotoPixelSize: CGFloat = 1_048_576

    init(photoData: @escaping @Sendable (URL) async throws -> Data = VideoThumbnailLoader.downloadPhoto) {
        self.photoData = photoData
    }

    func thumbnail(for url: URL, maxPixelSize: CGFloat = 128) async -> UIImage? {
        if let cached = cache[url] { return cached }
        guard url.scheme?.lowercased() == "https" else { return nil }

        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)

        let time = CMTime(seconds: 0.1, preferredTimescale: 600)
        do {
            let cgImage = try await generator.image(at: time).image
            let image = UIImage(cgImage: cgImage)
            store(image, for: url)
            return image
        } catch {
            return nil
        }
    }

    /// The thumbnail of a post: its first photo, reduced, for a photo post; a frame of the stream for a clip.
    func thumbnail(of clip: FeedVideo, maxPixelSize: CGFloat = 128) async -> UIImage? {
        if clip.isPhotoPost, let first = clip.photoURLs?.first {
            return await photo(at: first, maxPixelSize: maxPixelSize)
        }
        return await thumbnail(for: clip.streamURL, maxPixelSize: maxPixelSize)
    }

    /// See `FeedPhotoLoading`. The one fetch of a photo is `photoData`; what is kept is only a thumbnail of it.
    func photo(at url: URL, maxPixelSize: CGFloat) async -> UIImage? {
        // A photo URL can come from an answer nothing else has checked, and a URLSession reads `file:` as gladly as `https`.
        guard url.scheme?.lowercased() == "https" else { return nil }
        // `Int(_)` traps on NaN and infinity, and there is no picture of less than one pixel.
        guard maxPixelSize.isFinite, maxPixelSize >= 1 else { return nil }
        // A finite size past `Int.max` traps in `Int(_)` too; no photo comes near the cap, so it means "no limit".
        let pixels = Int(min(maxPixelSize, Self.largestPhotoPixelSize).rounded(.down))
        let key = PhotoKey(url: url, pixels: pixels)
        if let cached = photoCache[key] { return cached }

        // A failed fetch or unreadable data is not remembered: the next call tries again.
        guard let data = try? await photoData(url), let image = Self.reduced(data, toLongSide: pixels) else {
            return nil
        }
        if pixels <= largestCachedPhotoSize { storePhoto(image, for: key) }
        return image
    }

    private func store(_ image: UIImage, for url: URL) {
        if cache.count >= maxCacheCount, let key = cache.keys.first {
            cache.removeValue(forKey: key)
        }
        cache[url] = image
    }

    private func storePhoto(_ image: UIImage, for key: PhotoKey) {
        guard photoCache.updateValue(image, forKey: key) == nil else { return }
        photoKeys.append(key)
        if photoKeys.count > maxPhotoCacheCount {
            photoCache.removeValue(forKey: photoKeys.removeFirst())
        }
    }

    /// `data` as a picture whose long side is at most `longSide` pixels, or nil when it is not a picture. ImageIO scales
    /// while it decodes, so a JPEG (the only kind the Worker accepts) is never held at its full size; the EXIF orientation
    /// is applied. ImageIO does not enlarge a picture that is smaller than the limit; `VideoThumbnailLoaderPhotoTests`
    /// pins that, so a later SDK that did would turn a test red instead of blurring the photos.
    private nonisolated static func reduced(_ data: Data, toLongSide longSide: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// A photo of a post as it was asked for: its URL and the size, as a whole number of pixels.
    private nonisolated struct PhotoKey: Hashable, Sendable {
        let url: URL
        let pixels: Int
    }

    /// The default `photoData`. Only a 200 is a photo: an error page must not reach ImageIO.
    nonisolated static func downloadPhoto(_ url: URL) async throws -> Data {
        // 15 s without a byte, as the app's other reads: URLSession's own 60 s would leave a photo page on its spinner
        // for a minute on a dead connection before the retry shows.
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await photoSession.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// A session of its own, for its cache: the default cache refuses an entry of more than 5 % of its disk size, which
    /// is too little for most photos, so they would be fetched again each time a page needs them. With 128 MB on disk an
    /// entry of up to 6.4 MB is kept. 16 MB in memory and 128 MB on disk are a builder's pick, not a measurement.
    private nonisolated static let photoSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 128 * 1024 * 1024,
            directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appending(path: "post-photos", directoryHint: .isDirectory)
        )
        return URLSession(configuration: configuration)
    }()
}

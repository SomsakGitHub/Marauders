//
//  LocalPhotoThumbnail.swift
//  Marauders
//

import Foundation
import ImageIO
import UIKit

/// A small image of a photo file on this iPhone, for the upload form's strip. ImageIO reads a reduced image, never the
/// full-size bitmap, applies the orientation, and never enlarges a photo smaller than the size asked for.
nonisolated enum LocalPhotoThumbnail {
    /// The image of the file at `url`, at most `maxPixelSize` pixels on the long side, or `nil` when the file is not an
    /// image. The work runs off the main actor.
    @concurrent static func image(at url: URL, maxPixelSize: CGFloat) async -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
            CGImageSourceGetCount(source) > 0
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

//
//  ImageIOPhotoPreparer.swift
//  Marauders
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Makes a picked photo (JPEG, HEIC, PNG, anything ImageIO reads) ready to upload: at most `maxPixelSize` on the long
/// side and never enlarged, upright, a JPEG, with none of the original's metadata. The original's GPS is read only to
/// suggest the post's location; it is never written out.
///
/// The privacy guarantee is structural, not a filter: the encoder is never handed the source's property dictionary
/// (only a quality), and the image is decoded with `kCGImageSourceCreateThumbnailFromImageAlways`, so a thumbnail the
/// source embeds (which can carry metadata of its own) is never reused. No source metadata can reach the output;
/// `removingMetadataSegments` only takes out what the encoder adds of its own.
nonisolated struct ImageIOPhotoPreparer: PhotoPreparing {
    private let maxPixelSize: Int
    private let quality: Double
    private let outputDirectory: URL

    init(
        maxPixelSize: Int = 2048,
        quality: Double = 0.85,
        outputDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory())
    ) {
        self.maxPixelSize = maxPixelSize
        self.quality = quality
        self.outputDirectory = outputDirectory
    }

    @concurrent func preparedPhoto(from sourceURL: URL) async throws -> PreparedPhoto {
        try prepare(from: sourceURL)
    }

    /// All the ImageIO work of one photo, in one synchronous call, so its decoded pixels are gone before the next photo
    /// starts. Only a reduced image is ever decoded, never the full-size bitmap. Nothing is written until the JPEG is
    /// ready and stripped, so a failure leaves no file behind.
    private func prepare(from sourceURL: URL) throws -> PreparedPhoto {
        try autoreleasepool {
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, sourceOptions),
                CGImageSourceGetCount(source) > 0
            else { throw PhotoPreparationError.unreadable }

            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions) as? [CFString: Any]
            let location = (properties?[kCGImagePropertyGPSDictionary] as? [CFString: Any])
                .flatMap(Self.location(fromGPS:))

            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCache: false,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
                throw PhotoPreparationError.unreadable
            }

            // Only a quality is given, so none of the original's metadata is written; the Exif block ImageIO adds
            // of its own is taken out by the strip pass.
            let encoded = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    encoded, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw PhotoPreparationError.unreadable }
            CGImageDestinationAddImage(
                destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination),
                let stripped = Self.removingMetadataSegments(from: encoded as Data)
            else { throw PhotoPreparationError.unreadable }

            let fileURL = outputDirectory.appending(path: UUID().uuidString).appendingPathExtension("jpg")
            do {
                try stripped.write(to: fileURL, options: .atomic)
            } catch {
                try? FileManager.default.removeItem(at: fileURL)
                throw PhotoPreparationError.unreadable
            }
            return PreparedPhoto(fileURL: fileURL, location: location)
        }
    }

    /// The position in an image's GPS block: the latitude needs the reference `N` or `S`, the longitude `E` or `W`
    /// (`S` and `W` are negative). A missing or other reference, a missing, negative or non-numeric number, or a
    /// position out of range gives nil.
    static func location(fromGPS gps: [CFString: Any]) -> ClipLocation? {
        guard let latitude = magnitude(gps[kCGImagePropertyGPSLatitude]),
            let longitude = magnitude(gps[kCGImagePropertyGPSLongitude]),
            let latitudeSign = sign(gps[kCGImagePropertyGPSLatitudeRef], positive: "N", negative: "S"),
            let longitudeSign = sign(gps[kCGImagePropertyGPSLongitudeRef], positive: "E", negative: "W")
        else { return nil }
        return ClipLocation(latitude: latitudeSign * latitude, longitude: longitudeSign * longitude)
    }

    /// A GPS number arrives as a Double, an Int or an NSNumber; the reference letter carries the sign, so a negative
    /// number is a broken block.
    private static func magnitude(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double >= 0 else { return nil }
        return double
    }

    private static func sign(_ value: Any?, positive: String, negative: String) -> Double? {
        switch value as? String {
        case positive: 1
        case negative: -1
        default: nil
        }
    }

    /// The JPEG with every APP1 (Exif, XMP), APP13 (IPTC, Photoshop) and COM segment before the start of scan taken
    /// out, and every other byte copied as it is. Nil when the data cannot be walked as a JPEG (no start of image, a
    /// segment that runs past the end, anything that is not a segment marker, no start of scan): the caller must then
    /// refuse the photo rather than send bytes that were not stripped.
    ///
    /// Belt and braces: what it removes is the encoder's OWN stock `{Exif}` block (no source metadata ever reaches the
    /// encoder). It is meant for ImageIO's baseline output only: it stops at the first start of scan, so the segments
    /// between the scans of a progressive file would survive (ImageIO writes none). APP0 (JFIF) and the APP2 ICC
    /// profile are kept on purpose: they describe how to show the pixels, not the photo.
    static func removingMetadataSegments(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var output: [UInt8] = [0xFF, 0xD8]
        output.reserveCapacity(bytes.count)
        var index = 2
        while index + 4 <= bytes.count {
            let marker = bytes[index + 1]
            // Only markers that carry a length may stand here: no fill byte, restart, second start or early end.
            guard bytes[index] == 0xFF, marker >= 0xC0, marker != 0xFF, !(0xD0...0xD9).contains(marker) else {
                return nil
            }
            let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            let end = index + 2 + length
            guard length >= 2, end <= bytes.count else { return nil }
            if marker == 0xDA {
                // The start of scan: the rest is image data, copied byte for byte.
                output.append(contentsOf: bytes[index...])
                return Data(output)
            }
            if marker != 0xE1, marker != 0xED, marker != 0xFE {
                output.append(contentsOf: bytes[index..<end])
            }
            index = end
        }
        return nil
    }
}

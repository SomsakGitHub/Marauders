//
//  TestImageFiles.swift
//  MaraudersTests
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image files made with ImageIO for the photo tests, and readings of what a file holds.
enum TestImageFiles {
    struct WriteFailed: Error {}

    /// One pixel, read as 8-bit sRGB.
    struct Pixel: Equatable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
        let alpha: UInt8
    }

    /// Writes a blue image of `size` with a red block in its top-left quarter (as stored, before any orientation),
    /// as `type`, into `folder`. `orientation` and `gps` are written as the file's properties. `richMetadata` adds what
    /// a camera writes (a date and a lens in Exif, a make and a model in TIFF, a caption in IPTC); `transparentLeftHalf`
    /// leaves the left half fully transparent (for a type that keeps alpha).
    static func write(
        size: CGSize,
        type: UTType = .jpeg,
        orientation: Int? = nil,
        gps: (latitude: Double, longitude: Double, latitudeRef: String, longitudeRef: String)? = nil,
        richMetadata: Bool = false,
        transparentLeftHalf: Bool = false,
        in folder: URL
    ) throws -> URL {
        let width = Int(size.width)
        let height = Int(size.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw WriteFailed() }
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        // A bitmap context's origin is its bottom-left corner, so the top-left quarter starts half way up.
        context.fill(CGRect(x: 0, y: height / 2, width: width / 2, height: height - height / 2))
        if transparentLeftHalf {
            context.clear(CGRect(x: 0, y: 0, width: width / 2, height: height))
        }
        guard let image = context.makeImage() else { throw WriteFailed() }

        var properties: [CFString: Any] = [:]
        if let orientation {
            properties[kCGImagePropertyOrientation] = orientation
        }
        if let gps {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: gps.latitude, kCGImagePropertyGPSLatitudeRef: gps.latitudeRef,
                kCGImagePropertyGPSLongitude: gps.longitude, kCGImagePropertyGPSLongitudeRef: gps.longitudeRef,
            ]
        }
        if richMetadata {
            properties[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:10 10:00:00",
                kCGImagePropertyExifLensModel: Self.lensModel,
            ]
            properties[kCGImagePropertyTIFFDictionary] = [
                kCGImagePropertyTIFFMake: Self.cameraMake, kCGImagePropertyTIFFModel: Self.cameraModel,
            ]
            properties[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCCaptionAbstract: Self.caption]
        }

        let url = folder.appending(path: UUID().uuidString).appendingPathExtension(
            type.preferredFilenameExtension ?? "img")
        guard
            let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw WriteFailed() }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw WriteFailed() }
        return url
    }

    /// The texts `richMetadata` writes, so a test can look for them in a file's bytes.
    static let lensModel = "Marauders Test Lens"
    static let cameraMake = "MaraudersTestMake"
    static let cameraModel = "MaraudersTestModel"
    static let caption = "A caption that must not leave the phone"

    /// The file's properties as ImageIO reads them (empty when it cannot).
    static func properties(of url: URL) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return [:] }
        return properties
    }

    /// The file's size in pixels as stored (zero when it cannot be read).
    static func pixelSize(of url: URL) -> CGSize {
        let properties = properties(of: url)
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        return CGSize(width: width, height: height)
    }

    /// The pixel at (`x`, `y`), counted from the top-left corner of the stored image, or nil when it cannot be read.
    static func pixel(of url: URL, x: Int, y: Int) -> Pixel? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let width = image.width
        let height = image.height
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drew = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }
        let offset = (y * width + x) * 4
        return Pixel(red: bytes[offset], green: bytes[offset + 1], blue: bytes[offset + 2], alpha: bytes[offset + 3])
    }
}

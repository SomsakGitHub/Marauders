//
//  ImageIOPhotoPreparerTests.swift
//  MaraudersTests
//

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Marauders

@MainActor
struct ImageIOPhotoPreparerTests {
    /// A source folder and a private output folder, so "nothing is left" is a look at the output folder.
    private struct Folders {
        let sources: URL
        let output: URL

        init() throws {
            let root = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "photo-prep-\(UUID().uuidString)")
            sources = root.appending(path: "sources")
            output = root.appending(path: "output")
            try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        }

        var outputContents: [URL] {
            (try? FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)) ?? []
        }

        func remove() {
            try? FileManager.default.removeItem(at: sources.deletingLastPathComponent())
        }
    }

    nonisolated private static let heicCanBeWritten: Bool = {
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return identifiers.contains("public.heic")
    }()

    private static func beginsLikeAJpeg(_ url: URL) throws -> Bool {
        let data = try Data(contentsOf: url)
        return data.prefix(3) == Data([0xFF, 0xD8, 0xFF])
    }

    @Test(.timeLimit(.minutes(1)))
    func aLargePhotoIsReducedToTheLongSideAndIsAJpeg() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let source = try TestImageFiles.write(size: CGSize(width: 3000, height: 2000), in: folders.sources)

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        let size = TestImageFiles.pixelSize(of: photo.fileURL)
        #expect(size.width == 2048)
        #expect(abs(size.height - 1365) <= 1)
        #expect(try Self.beginsLikeAJpeg(photo.fileURL))
        #expect(photo.fileURL.pathExtension == "jpg")
        // The output folder holds that one file and nothing else.
        #expect(folders.outputContents.map(\.lastPathComponent) == [photo.fileURL.lastPathComponent])
        #expect(
            FileManager.default.fileExists(atPath: folders.output.appending(path: photo.fileURL.lastPathComponent).path)
        )
    }

    @Test(.timeLimit(.minutes(1)))
    func aSmallPhotoIsNotEnlarged() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let source = try TestImageFiles.write(size: CGSize(width: 600, height: 800), in: folders.sources)

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        #expect(TestImageFiles.pixelSize(of: photo.fileURL) == CGSize(width: 600, height: 800))
    }

    @Test(.timeLimit(.minutes(1)))
    func anExifOrientationIsAppliedToThePixels() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        // Stored 800×600 with red in the stored top-left; orientation 6 shows the stored top-left at the top right.
        let source = try TestImageFiles.write(
            size: CGSize(width: 800, height: 600), orientation: 6, in: folders.sources)

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        #expect(TestImageFiles.pixelSize(of: photo.fileURL) == CGSize(width: 600, height: 800))
        let orientation = (TestImageFiles.properties(of: photo.fileURL)[kCGImagePropertyOrientation] as? NSNumber)?
            .intValue
        #expect(orientation == nil || orientation == 1)
        let topRight = try #require(TestImageFiles.pixel(of: photo.fileURL, x: 500, y: 100))
        let topLeft = try #require(TestImageFiles.pixel(of: photo.fileURL, x: 100, y: 100))
        #expect(topRight.red > 200 && topRight.blue < 60, "the stored top-left is shown at the top right: \(topRight)")
        #expect(
            topLeft.blue > 200 && topLeft.red < 60, "the top left is the blue of the stored bottom-left: \(topLeft)")
    }

    @Test(.timeLimit(.minutes(1)))
    func aPngBecomesAJpeg() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let source = try TestImageFiles.write(
            size: CGSize(width: 400, height: 300), type: .png, transparentLeftHalf: true, in: folders.sources)

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        #expect(try Self.beginsLikeAJpeg(photo.fileURL))
        #expect(photo.fileURL.pathExtension == "jpg")
        #expect(TestImageFiles.pixelSize(of: photo.fileURL) == CGSize(width: 400, height: 300))
        // What was transparent comes out white, not black.
        let wasTransparent = try #require(TestImageFiles.pixel(of: photo.fileURL, x: 50, y: 150))
        #expect(
            wasTransparent.red > 230 && wasTransparent.green > 230 && wasTransparent.blue > 230, "\(wasTransparent)")
    }

    @Test(.enabled(if: ImageIOPhotoPreparerTests.heicCanBeWritten), .timeLimit(.minutes(1)))
    func aHeicBecomesAJpeg() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let source = try TestImageFiles.write(
            size: CGSize(width: 640, height: 480), type: .heic, in: folders.sources)

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        #expect(try Self.beginsLikeAJpeg(photo.fileURL))
        #expect(TestImageFiles.pixelSize(of: photo.fileURL) == CGSize(width: 640, height: 480))
    }

    @Test(.enabled(if: ImageIOPhotoPreparerTests.heicCanBeWritten), .timeLimit(.minutes(1)))
    func aPortraitHeicIsUprightAndAJpeg() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        // Stored 800×600 with red in the stored top-left; orientation 6 shows the stored top-left at the top right.
        let source = try TestImageFiles.write(
            size: CGSize(width: 800, height: 600), type: .heic, orientation: 6, in: folders.sources)
        let sourceOrientation = (TestImageFiles.properties(of: source)[kCGImagePropertyOrientation] as? NSNumber)?
            .intValue
        try #require(sourceOrientation == 6, "the HEIC source holds its orientation, or this test could not fail")

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        #expect(try Self.beginsLikeAJpeg(photo.fileURL))
        #expect(TestImageFiles.pixelSize(of: photo.fileURL) == CGSize(width: 600, height: 800))
        let orientation = (TestImageFiles.properties(of: photo.fileURL)[kCGImagePropertyOrientation] as? NSNumber)?
            .intValue
        #expect(orientation == nil || orientation == 1)
        let topRight = try #require(TestImageFiles.pixel(of: photo.fileURL, x: 500, y: 100))
        let topLeft = try #require(TestImageFiles.pixel(of: photo.fileURL, x: 100, y: 100))
        #expect(topRight.red > 200 && topRight.blue < 60, "the stored top-left is shown at the top right: \(topRight)")
        #expect(
            topLeft.blue > 200 && topLeft.red < 60, "the top left is the blue of the stored bottom-left: \(topLeft)")
    }

    @Test(.enabled(if: ImageIOPhotoPreparerTests.heicCanBeWritten), .timeLimit(.minutes(1)))
    func noMetadataLeavesThePhoneFromAHeic() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let source = try TestImageFiles.write(
            size: CGSize(width: 800, height: 600), type: .heic,
            gps: (latitude: 13.7563, longitude: 100.5018, latitudeRef: "N", longitudeRef: "E"),
            richMetadata: true, in: folders.sources)
        // The source holds what a camera writes, or this test could not fail.
        let sourceProperties = TestImageFiles.properties(of: source)
        #expect(sourceProperties[kCGImagePropertyGPSDictionary] != nil)
        let sourceExif = try #require(sourceProperties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(sourceExif[kCGImagePropertyExifLensModel] != nil)
        let sourceTIFF = try #require(sourceProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect(sourceTIFF[kCGImagePropertyTIFFModel] != nil)

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        let properties = TestImageFiles.properties(of: photo.fileURL)
        for key in [
            kCGImagePropertyGPSDictionary, kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary,
            kCGImagePropertyIPTCDictionary, kCGImagePropertyMakerAppleDictionary,
        ] {
            #expect(properties[key] == nil, "the output holds \(key)")
        }
        let bytes = try Data(contentsOf: photo.fileURL)
        for text in [
            "Exif", "http://ns.adobe.com/xap/1.0/", TestImageFiles.lensModel, TestImageFiles.cameraMake,
            TestImageFiles.cameraModel, TestImageFiles.caption,
        ] {
            #expect(bytes.range(of: Data(text.utf8)) == nil, "the output's bytes hold \(text)")
        }
        #expect(photo.location == ClipLocation(latitude: 13.7563, longitude: 100.5018))
    }

    /// The markers of the segments before the start of scan, in order, the start of scan included; nil when the
    /// bytes cannot be walked.
    private static func markersBeforeTheScan(of data: Data) -> [UInt8]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var markers: [UInt8] = []
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            markers.append(marker)
            if marker == 0xDA { return markers }
            index += 2 + (Int(bytes[index + 2]) << 8 | Int(bytes[index + 3]))
        }
        return nil
    }

    /// A Display P3 JPEG (as an iPhone camera shoots), so the encoder's output carries an ICC profile.
    private static func writeDisplayP3Jpeg(in folder: URL) throws -> URL {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
            let context = CGContext(
                data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw TestImageFiles.WriteFailed() }
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        guard let image = context.makeImage() else { throw TestImageFiles.WriteFailed() }
        let url = folder.appending(path: UUID().uuidString).appendingPathExtension("jpg")
        guard
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw TestImageFiles.WriteFailed() }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw TestImageFiles.WriteFailed() }
        return url
    }

    /// A canary on the encoder's real output: after the strip pass, every segment before the start of scan is one of
    /// the kinds ImageIO was seen to write (2026-12-11, iOS 27.2 simulator): APP0 JFIF (E0), APP2 ICC (E2, only for a
    /// colour space other than sRGB), DQT (DB), SOF0 (C0), DHT (C4), DRI (DD), SOS (DA). No SOF2: ImageIO writes
    /// baseline. A future ImageIO that adds a segment of another kind turns this red, and the strip pass must then be
    /// looked at.
    @Test(.timeLimit(.minutes(1)))
    func theEncodersSegmentsAfterTheStripAreOnlyTheKnownOnes() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        var sources = [
            try TestImageFiles.write(
                size: CGSize(width: 3000, height: 2000),
                gps: (latitude: 13.7563, longitude: 100.5018, latitudeRef: "N", longitudeRef: "E"),
                richMetadata: true, in: folders.sources),
            try TestImageFiles.write(size: CGSize(width: 800, height: 600), orientation: 6, in: folders.sources),
            try TestImageFiles.write(
                size: CGSize(width: 400, height: 300), type: .png, transparentLeftHalf: true, in: folders.sources),
        ]
        if Self.heicCanBeWritten {
            sources.append(
                try TestImageFiles.write(
                    size: CGSize(width: 640, height: 480), type: .heic, orientation: 6, richMetadata: true,
                    in: folders.sources))
        }
        let displayP3 = try Self.writeDisplayP3Jpeg(in: folders.sources)
        sources.append(displayP3)
        let allowed: Set<UInt8> = [0xE0, 0xE2, 0xDB, 0xC0, 0xC4, 0xDD, 0xDA]
        let preparer = ImageIOPhotoPreparer(outputDirectory: folders.output)

        for source in sources {
            let photo = try await preparer.preparedPhoto(from: source)
            let markers = try #require(Self.markersBeforeTheScan(of: try Data(contentsOf: photo.fileURL)))
            let names = markers.map { String(format: "%02X", $0) }
            #expect(Set(markers).isSubset(of: allowed), "segments before the scan: \(names)")
            #expect(markers.first == 0xE0 && markers.last == 0xDA, "\(names)")
            // The ICC profile is allowed because it is really written: for a Display P3 photo, and only then.
            #expect(markers.contains(0xE2) == (source == displayP3), "\(source.lastPathComponent): \(names)")
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func noMetadataLeavesThePhone() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let source = try TestImageFiles.write(
            size: CGSize(width: 800, height: 600),
            gps: (latitude: 13.7563, longitude: 100.5018, latitudeRef: "N", longitudeRef: "E"),
            richMetadata: true, in: folders.sources)
        // The source holds what a camera writes, or this test could not fail.
        let sourceProperties = TestImageFiles.properties(of: source)
        #expect(sourceProperties[kCGImagePropertyGPSDictionary] != nil)
        let sourceExif = try #require(sourceProperties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(sourceExif[kCGImagePropertyExifDateTimeOriginal] != nil)
        #expect(sourceExif[kCGImagePropertyExifLensModel] != nil)
        let sourceTIFF = try #require(sourceProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect(sourceTIFF[kCGImagePropertyTIFFMake] != nil)
        #expect(sourceTIFF[kCGImagePropertyTIFFModel] != nil)
        let sourceIPTC = try #require(sourceProperties[kCGImagePropertyIPTCDictionary] as? [CFString: Any])
        #expect(sourceIPTC[kCGImagePropertyIPTCCaptionAbstract] != nil)

        let photo = try await ImageIOPhotoPreparer(outputDirectory: folders.output).preparedPhoto(from: source)

        let properties = TestImageFiles.properties(of: photo.fileURL)
        for key in [
            kCGImagePropertyGPSDictionary, kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary,
            kCGImagePropertyIPTCDictionary, kCGImagePropertyMakerAppleDictionary,
        ] {
            #expect(properties[key] == nil, "the output holds \(key)")
        }
        let bytes = try Data(contentsOf: photo.fileURL)
        for text in [
            "Exif", TestImageFiles.lensModel, TestImageFiles.cameraMake, TestImageFiles.cameraModel,
            TestImageFiles.caption,
        ] {
            #expect(bytes.range(of: Data(text.utf8)) == nil, "the output's bytes hold \(text)")
        }
        #expect(photo.location == ClipLocation(latitude: 13.7563, longitude: 100.5018))
    }

    @Test func aSouthOrWestPositionIsNegative() {
        let south = ImageIOPhotoPreparer.location(fromGPS: [
            kCGImagePropertyGPSLatitude: 33.8688, kCGImagePropertyGPSLatitudeRef: "S",
            kCGImagePropertyGPSLongitude: 151.2093, kCGImagePropertyGPSLongitudeRef: "E",
        ])
        #expect(south == ClipLocation(latitude: -33.8688, longitude: 151.2093))

        let west = ImageIOPhotoPreparer.location(fromGPS: [
            kCGImagePropertyGPSLatitude: 40.7128, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 74.006, kCGImagePropertyGPSLongitudeRef: "W",
        ])
        #expect(west == ClipLocation(latitude: 40.7128, longitude: -74.006))

        let both = ImageIOPhotoPreparer.location(fromGPS: [
            kCGImagePropertyGPSLatitude: NSNumber(value: 22), kCGImagePropertyGPSLatitudeRef: "S",
            kCGImagePropertyGPSLongitude: 43, kCGImagePropertyGPSLongitudeRef: "W",
        ])
        #expect(both == ClipLocation(latitude: -22, longitude: -43))
    }

    @Test func aBrokenGpsBlockGivesNoLocation() {
        let good: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 13.7563, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 100.5018, kCGImagePropertyGPSLongitudeRef: "E",
        ]
        #expect(ImageIOPhotoPreparer.location(fromGPS: good) != nil)

        func changing(_ key: CFString, to value: Any?) -> [CFString: Any] {
            var gps = good
            gps[key] = value
            return gps
        }
        let broken: [(String, [CFString: Any])] = [
            ("latitude 91", changing(kCGImagePropertyGPSLatitude, to: 91.0)),
            ("longitude 181", changing(kCGImagePropertyGPSLongitude, to: 181.0)),
            ("no latitude reference", changing(kCGImagePropertyGPSLatitudeRef, to: nil)),
            ("no longitude reference", changing(kCGImagePropertyGPSLongitudeRef, to: nil)),
            ("a latitude reference that is not N or S", changing(kCGImagePropertyGPSLatitudeRef, to: "E")),
            ("a longitude reference that is not E or W", changing(kCGImagePropertyGPSLongitudeRef, to: "X")),
            ("no longitude", changing(kCGImagePropertyGPSLongitude, to: nil)),
            ("no latitude", changing(kCGImagePropertyGPSLatitude, to: nil)),
            ("text where the latitude belongs", changing(kCGImagePropertyGPSLatitude, to: "13.7563")),
            ("a negative latitude", changing(kCGImagePropertyGPSLatitude, to: -13.7563)),
            ("not a number", changing(kCGImagePropertyGPSLatitude, to: Double.nan)),
        ]
        for (label, gps) in broken {
            #expect(ImageIOPhotoPreparer.location(fromGPS: gps) == nil, "\(label)")
        }
        #expect(ImageIOPhotoPreparer.location(fromGPS: [:]) == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func aFileThatIsNotAnImageThrowsUnreadableAndLeavesNothing() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let text = folders.sources.appending(path: "x.jpg")
        try Data("this is not a photo".utf8).write(to: text)
        let missing = folders.sources.appending(path: "missing.jpg")
        let preparer = ImageIOPhotoPreparer(outputDirectory: folders.output)

        await #expect(throws: PhotoPreparationError.unreadable) { _ = try await preparer.preparedPhoto(from: text) }
        await #expect(throws: PhotoPreparationError.unreadable) { _ = try await preparer.preparedPhoto(from: missing) }
        #expect(folders.outputContents.isEmpty)
    }

    // MARK: - The strip pass

    private let soi: [UInt8] = [0xFF, 0xD8]
    private let scan: [UInt8] = [0x12, 0xFF, 0x00, 0xFF, 0xE1, 0x00, 0x04, 0x34, 0xFF, 0xD9]

    private static func segment(_ marker: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let length = payload.count + 2
        return [0xFF, marker, UInt8(length >> 8), UInt8(length & 0xFF)] + payload
    }

    private let app0 = Self.segment(0xE0, Array("JFIF".utf8) + [0, 1, 1])
    private let exif = Self.segment(0xE1, Array("Exif".utf8) + [0, 0, 1, 2, 3])
    private let xmp = Self.segment(0xE1, Array("http://ns.adobe.com/xap/1.0/".utf8) + [0])
    private let app2 = Self.segment(0xE2, Array("ICC_PROFILE".utf8) + [0, 1, 1])
    private let iptc = Self.segment(0xED, Array("Photoshop 3.0".utf8) + [0])
    private let comment = Self.segment(0xFE, Array("a comment".utf8))
    private let quantization = Self.segment(0xDB, [0, 1, 2, 3])
    private let startOfScan = Self.segment(0xDA, [1, 1, 0, 0, 0x3F, 0])

    @Test func theStripRemovesApp1App13AndCommentsAndKeepsTheRest() throws {
        let input = soi + app0 + exif + app2 + iptc + comment + quantization + startOfScan + scan
        let output = try #require(ImageIOPhotoPreparer.removingMetadataSegments(from: Data(input)))
        #expect(output == Data(soi + app0 + app2 + quantization + startOfScan + scan))
    }

    @Test func theStripWorksWhateverTheOrderOfTheSegments() throws {
        let input = soi + comment + exif + xmp + quantization + iptc + app0 + app2 + startOfScan + scan
        let output = try #require(ImageIOPhotoPreparer.removingMetadataSegments(from: Data(input)))
        #expect(output == Data(soi + quantization + app0 + app2 + startOfScan + scan))
    }

    @Test func theStripLeavesAFileWithoutMetadataAsItIs() throws {
        let input = soi + app0 + quantization + startOfScan + scan
        #expect(ImageIOPhotoPreparer.removingMetadataSegments(from: Data(input)) == Data(input))
    }

    @Test func theStripRefusesWhatItCannotWalk() {
        let cases: [(String, [UInt8])] = [
            ("no start of image", app0 + exif + startOfScan + scan),
            ("a segment that runs past the end", soi + app0 + [0xFF, 0xE1, 0x01, 0x00, 0x45, 0x78]),
            ("no start of scan", soi + app0 + exif + quantization),
            ("an end of image before the scan", soi + app0 + [0xFF, 0xD9]),
            ("a length under two", soi + [0xFF, 0xE0, 0x00, 0x01] + startOfScan + scan),
            ("something that is not a marker", soi + [0x00, 0x11, 0x00, 0x04, 0, 0] + startOfScan + scan),
            ("a start of scan cut short", soi + app0 + [0xFF, 0xDA, 0x00, 0x08, 1]),
            ("nothing", []),
        ]
        for (label, bytes) in cases {
            #expect(ImageIOPhotoPreparer.removingMetadataSegments(from: Data(bytes)) == nil, "\(label)")
        }
    }
}

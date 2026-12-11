//
//  VideoThumbnailLoaderPhotoTests.swift
//  Marauders
//

import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import Marauders

/// What the loader's `photoData` is wired to in these tests: it answers from a script and then with `fallback`, and
/// remembers every URL it was asked for, in order. The loader calls it off the main actor.
private nonisolated final class ScriptedPhotoData: @unchecked Sendable {
    struct Failure: Error {}

    private let lock = NSLock()
    private var script: [Result<Data, any Error>]
    private let fallback: Data
    private var asked: [URL] = []

    init(_ script: [Result<Data, any Error>] = [], then fallback: Data) {
        self.script = script
        self.fallback = fallback
    }

    var requests: [URL] { lock.withLock { asked } }

    func data(for url: URL) throws -> Data {
        let next = lock.withLock {
            asked.append(url)
            return script.isEmpty ? Result<Data, any Error>.success(fallback) : script.removeFirst()
        }
        return try next.get()
    }
}

@MainActor
struct VideoThumbnailLoaderPhotoTests {
    private static let photoURL = URL(string: "https://cdn.example.com/photos/a/01.jpg")!

    /// A JPEG of exactly `width` x `height` pixels. The renderer's scale is 1: by default it draws at the screen's scale,
    /// and a 400 x 300 picture would come out 1200 x 900.
    private static func jpeg(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// The same picture with an EXIF orientation of 6, as a phone held upright writes it: the pixels lie on their side and
    /// a viewer turns them a quarter clockwise.
    private static func jpegTurnedBySensor(width: Int, height: Int) throws -> Data {
        let plain = jpeg(width: width, height: height)
        let source = try #require(CGImageSourceCreateWithData(plain as CFData, nil))
        let output = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
        let properties = [kCGImagePropertyOrientation: 6] as CFDictionary
        CGImageDestinationAddImageFromSource(destination, source, 0, properties)
        try #require(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private static func loader(reading source: ScriptedPhotoData) -> VideoThumbnailLoader {
        VideoThumbnailLoader(photoData: { url in try source.data(for: url) })
    }

    /// The photo number `index` of some post: every one has a URL of its own.
    private static func photoURL(_ index: Int) -> URL {
        URL(string: "https://cdn.example.com/photos/a/\(index).jpg")!
    }

    @Test func aPhotoIsReducedToTheRequestedLongSide() async throws {
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))

        let image = try #require(await Self.loader(reading: source).photo(at: Self.photoURL, maxPixelSize: 200))

        let pixels = try #require(image.cgImage)
        #expect(pixels.width == 200)
        #expect(pixels.height == 150)
    }

    @Test func aPhotoSmallerThanTheLimitIsNotEnlarged() async throws {
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))

        let image = try #require(await Self.loader(reading: source).photo(at: Self.photoURL, maxPixelSize: 1000))

        let pixels = try #require(image.cgImage)
        #expect(pixels.width == 400)
        #expect(pixels.height == 300)
    }

    /// A photo that is stored on its side is turned upright, and its long side is the one a person sees.
    @Test func aPhotoTurnedByItsOrientationComesOutUpright() async throws {
        let source = ScriptedPhotoData(then: try Self.jpegTurnedBySensor(width: 400, height: 300))

        let image = try #require(await Self.loader(reading: source).photo(at: Self.photoURL, maxPixelSize: 200))

        let pixels = try #require(image.cgImage)
        #expect(pixels.width == 150)
        #expect(pixels.height == 200)
    }

    /// The loader's own session would read a `file:` URL as gladly as an `https` one, so both are refused here.
    @Test func aPhotoThatIsNotHTTPSIsRefusedWithoutAFetch() async {
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let loader = Self.loader(reading: source)

        for text in ["http://cdn.example.com/photos/a/01.jpg", "file:///private/var/photos/01.jpg"] {
            let image = await loader.photo(at: URL(string: text)!, maxPixelSize: 200)
            #expect(image == nil, "\(text) was loaded")
        }
        #expect(source.requests.isEmpty)
    }

    /// A layout bug can hand over NaN, infinity or nothing as the size: that must neither crash nor fetch.
    @Test func aSizeThatIsNotAtLeastOnePixelIsRefusedWithoutAFetch() async {
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let loader = Self.loader(reading: source)

        for size in [CGFloat.nan, .infinity, .zero, -5, 0.5] {
            let image = await loader.photo(at: Self.photoURL, maxPixelSize: size)
            #expect(image == nil, "a size of \(size) was served")
        }
        #expect(source.requests.isEmpty)
    }

    /// A finite size past `Int.max` used to trap in `Int(_)`: it is taken as "no limit", so the photo comes at its own
    /// size.
    @Test func aSizeTooLargeForAnIntDoesNotTrap() async throws {
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let loader = Self.loader(reading: source)

        for size in [CGFloat(1e19), .greatestFiniteMagnitude] {
            let image = try #require(await loader.photo(at: Self.photoURL, maxPixelSize: size), "\(size)")
            let pixels = try #require(image.cgImage)
            #expect(pixels.width == 400)
            #expect(pixels.height == 300)
        }
    }

    @Test func aFailedFetchOrUnreadableDataGivesNilAndIsNotRemembered() async throws {
        let source = ScriptedPhotoData(
            [.failure(ScriptedPhotoData.Failure()), .success(Data("this is not a picture".utf8))],
            then: Self.jpeg(width: 400, height: 300)
        )
        let loader = Self.loader(reading: source)

        let afterTheFailedFetch = await loader.photo(at: Self.photoURL, maxPixelSize: 128)
        let afterTheUnreadableData = await loader.photo(at: Self.photoURL, maxPixelSize: 128)
        #expect(afterTheFailedFetch == nil)
        #expect(afterTheUnreadableData == nil)

        // The same photo, asked for again, is fetched again and now arrives.
        let image = try #require(await loader.photo(at: Self.photoURL, maxPixelSize: 128))
        #expect(image.cgImage?.width == 128)
        #expect(source.requests.count == 3)
    }

    @Test func aThumbnailIsFetchedOnceAndAScreenSizedPhotoIsNot() async {
        let thumbnails = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let thumbnailLoader = Self.loader(reading: thumbnails)
        _ = await thumbnailLoader.photo(at: Self.photoURL, maxPixelSize: 128)
        _ = await thumbnailLoader.photo(at: Self.photoURL, maxPixelSize: 128)
        #expect(thumbnails.requests.count == 1)

        // The page that shows a big photo holds it; the loader does not.
        let screenSized = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let screenLoader = Self.loader(reading: screenSized)
        _ = await screenLoader.photo(at: Self.photoURL, maxPixelSize: 2000)
        _ = await screenLoader.photo(at: Self.photoURL, maxPixelSize: 2000)
        #expect(screenSized.requests.count == 2)
    }

    @Test func theThumbnailOfAPhotoPostIsItsFirstPhoto() async throws {
        let post = FeedVideo(
            streamURL: Self.photoURL(1),
            photoURLs: [Self.photoURL(1), Self.photoURL(2), Self.photoURL(3)]
        )
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))

        let image = try #require(await Self.loader(reading: source).thumbnail(of: post))

        #expect(source.requests == [Self.photoURL(1)])
        // The default size of a thumbnail is 128 pixels.
        #expect(image.cgImage?.width == 128)
        #expect(image.cgImage?.height == 96)
    }

    /// A grid cell asks for 240 pixels and a map pin for 128: the picture of one is not handed to the other.
    @Test func aThumbnailOfAnotherSizeIsItsOwnEntry() async throws {
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let loader = Self.loader(reading: source)

        let pin = try #require(await loader.photo(at: Self.photoURL, maxPixelSize: 128))
        let cell = try #require(await loader.photo(at: Self.photoURL, maxPixelSize: 240))

        #expect(pin.cgImage?.width == 128)
        #expect(cell.cgImage?.width == 240)
        #expect(source.requests.count == 2)
    }

    @Test func aPhotoIsRememberedUpTo512PixelsAndNotBeyond() async {
        let atTheLimit = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let limitLoader = Self.loader(reading: atTheLimit)
        _ = await limitLoader.photo(at: Self.photoURL, maxPixelSize: 512)
        _ = await limitLoader.photo(at: Self.photoURL, maxPixelSize: 512)
        #expect(atTheLimit.requests.count == 1)

        let pastTheLimit = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let pastLoader = Self.loader(reading: pastTheLimit)
        _ = await pastLoader.photo(at: Self.photoURL, maxPixelSize: 513)
        _ = await pastLoader.photo(at: Self.photoURL, maxPixelSize: 513)
        #expect(pastTheLimit.requests.count == 2)
    }

    @Test func theLoaderRemembersAtMostFortyPhotosAndDropsTheOldestFirst() async {
        let source = ScriptedPhotoData(then: Self.jpeg(width: 400, height: 300))
        let loader = Self.loader(reading: source)

        for index in 1...41 {
            _ = await loader.photo(at: Self.photoURL(index), maxPixelSize: 128)
        }
        #expect(source.requests.count == 41)

        // The 40 newest are still there ...
        for index in 2...41 {
            _ = await loader.photo(at: Self.photoURL(index), maxPixelSize: 128)
        }
        #expect(source.requests.count == 41)

        // ... and the first made room for the 41st.
        _ = await loader.photo(at: Self.photoURL(1), maxPixelSize: 128)
        #expect(source.requests.count == 42)
    }
}

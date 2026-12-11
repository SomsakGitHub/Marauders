//
//  LocalPhotoThumbnailTests.swift
//  MaraudersTests
//

import CoreGraphics
import Foundation
import Testing
import UIKit

@testable import Marauders

@MainActor
struct LocalPhotoThumbnailTests {
    private static func makeFolder() throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "photo-thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The pixels of `image`: its points times its scale.
    private static func pixelSize(of image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    @Test(.timeLimit(.minutes(1)))
    func aThumbnailIsReducedToTheLongSide() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try TestImageFiles.write(size: CGSize(width: 1200, height: 800), in: folder)

        let thumbnail = await LocalPhotoThumbnail.image(at: source, maxPixelSize: 264)
        let image = try #require(thumbnail)

        let size = Self.pixelSize(of: image)
        #expect(abs(size.width - 264) <= 1)
        #expect(abs(size.height - 176) <= 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSmallImageIsNotEnlarged() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try TestImageFiles.write(size: CGSize(width: 120, height: 80), in: folder)

        let thumbnail = await LocalPhotoThumbnail.image(at: source, maxPixelSize: 264)
        let image = try #require(thumbnail)

        let size = Self.pixelSize(of: image)
        #expect(size.width == 120)
        #expect(size.height == 80)
    }

    @Test(.timeLimit(.minutes(1)))
    func aFileThatIsNotAnImageGivesNil() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "not-an-image.jpg")
        try Data("this is not an image".utf8).write(to: source)

        let image = await LocalPhotoThumbnail.image(at: source, maxPixelSize: 264)

        #expect(image == nil)
    }
}

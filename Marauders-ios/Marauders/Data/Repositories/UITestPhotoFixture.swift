//
//  UITestPhotoFixture.swift
//  Marauders
//

import Foundation
import UIKit

/// The photo post of the UI tests (`UITEST_PHOTO_POST`) and its three photos, drawn here instead of downloaded: no
/// network. Each photo is a 600 × 800 JPEG of its own colour with its number drawn large, so a look at the screen tells
/// which one is shown.
nonisolated enum UITestPhotoFixture {
    /// Not the fixture clip's id (`AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE`), so the two are two posts everywhere.
    static let postID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000001")!

    static let photoURLs: [URL] = (1...3).map { URL(string: "https://example.com/ui-test-photo-\($0).jpg")! }

    /// The size of every photo, in pixels.
    static let photoSize = CGSize(width: 600, height: 800)

    /// The photo post, by `handle`: someone the viewer does not follow, at the fixture clip's place.
    static func post(by handle: String) -> FeedVideo {
        FeedVideo(
            id: postID,
            streamURL: photoURLs[0],
            latitude: 13.7563,
            longitude: 100.5018,
            country: "TH",
            authorName: handle,
            commentCount: 0,
            postedByViewer: false,
            authorFollowedByViewer: false,
            photoURLs: photoURLs
        )
    }

    /// The JPEG of one of `photoURLs`. Any other URL throws, as a download of a missing photo would.
    static func data(for url: URL) throws -> Data {
        guard let index = photoURLs.firstIndex(of: url) else { throw URLError(.fileDoesNotExist) }
        let colours: [UIColor] = [.systemRed, .systemGreen, .systemBlue]
        // Scale 1, so the image's pixels are its points: the default is the screen's scale, three times as many.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: photoSize, format: format).image { context in
            colours[index % colours.count].setFill()
            context.fill(CGRect(origin: .zero, size: photoSize))
            let number = "\(index + 1)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 400, weight: .bold),
                .foregroundColor: UIColor.white,
            ]
            let size = number.size(withAttributes: attributes)
            number.draw(
                at: CGPoint(x: (photoSize.width - size.width) / 2, y: (photoSize.height - size.height) / 2),
                withAttributes: attributes)
        }
        guard let data = image.jpegData(compressionQuality: 0.8) else { throw URLError(.cannotDecodeContentData) }
        return data
    }

    /// The three photos as JPEG files of their own in the temporary folder, in order: what the photo picker would give
    /// the upload form (`UITEST_PICKED_PHOTOS`). Throws when a photo cannot be drawn or written.
    static func writeSourceFiles() throws -> [URL] {
        try photoURLs.map { url in
            let file = URL(fileURLWithPath: NSTemporaryDirectory())
                .appending(path: UUID().uuidString)
                .appendingPathExtension("jpg")
            try data(for: url).write(to: file, options: .atomic)
            return file
        }
    }
}

//
//  FeedPhotoLoading.swift
//  Marauders
//

import UIKit

/// Loads one photo of a photo post for the page that shows it.
///
/// It is `nonisolated` because the module's default isolation is the main actor, and the loader that conforms to it is an
/// actor: an actor cannot conform to a main-actor protocol.
nonisolated protocol FeedPhotoLoading: Sendable {
    /// The photo at `url`, reduced so that its long side is at most `maxPixelSize` pixels (a photo that is smaller is not
    /// enlarged). Nil when it cannot be loaded: the URL is not `https`, the fetch failed, or the data is not a picture.
    func photo(at url: URL, maxPixelSize: CGFloat) async -> UIImage?
}

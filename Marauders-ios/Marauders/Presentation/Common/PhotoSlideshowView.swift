//
//  PhotoSlideshowView.swift
//  Marauders
//

import SwiftUI
import UIKit

/// The photos of one photo post as the full-screen viewer shows them: the feed's slideshow, always treated as the
/// settled page, so the photo on screen and the one on each side of it hold a decoded image.
struct PhotoSlideshowView: UIViewRepresentable {
    let photoURLs: [URL]
    let loader: any FeedPhotoLoading

    func makeUIView(context: Context) -> FeedPhotoPageView {
        let view = FeedPhotoPageView(frame: .zero)
        view.isSettledPage = true
        view.slideshowIdentifier = "viewer.photos"
        view.configure(photoURLs: photoURLs, loader: loader)
        return view
    }

    /// A SwiftUI update hands the same URLs again, which keeps the images, the loads in flight and the photo on screen.
    func updateUIView(_ view: FeedPhotoPageView, context: Context) {
        view.configure(photoURLs: photoURLs, loader: loader)
    }
}

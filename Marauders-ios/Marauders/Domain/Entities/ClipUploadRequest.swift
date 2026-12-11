//
//  ClipUploadRequest.swift
//  Marauders
//

import Foundation

/// A post the viewer chose to upload, with what goes along with it: one clip, or photos in the order they are shown.
nonisolated struct ClipUploadRequest: Sendable {
    /// The most photos one post holds.
    static let maxPhotos = 10

    /// What the post carries. A post holds one kind, never both.
    enum Media: Sendable, Equatable {
        /// The exported clip on this iPhone.
        case clip(fileURL: URL, mimeType: String)
        /// The prepared photos on this iPhone, in display order.
        case photos([URL])
    }

    let media: Media
    let clipLocation: ClipLocation
    let caption: String
    let audioAssessment: ClipAudioAssessment?

    /// A clip.
    init(
        fileURL: URL,
        mimeType: String,
        clipLocation: ClipLocation,
        caption: String,
        audioAssessment: ClipAudioAssessment?
    ) {
        media = .clip(fileURL: fileURL, mimeType: mimeType)
        self.clipLocation = clipLocation
        self.caption = caption
        self.audioAssessment = audioAssessment
    }

    /// Photos. There is no speech to check in a photo, so the post has no `audioAssessment`.
    init(photoFiles: [URL], clipLocation: ClipLocation, caption: String) {
        media = .photos(photoFiles)
        self.clipLocation = clipLocation
        self.caption = caption
        audioAssessment = nil
    }

    /// The exported clip; nil for a post of photos.
    var fileURL: URL? {
        guard case .clip(let fileURL, _) = media else { return nil }
        return fileURL
    }

    /// The clip's type; nil for a post of photos.
    var mimeType: String? {
        guard case .clip(_, let mimeType) = media else { return nil }
        return mimeType
    }

    /// The photos in display order; nil for a clip.
    var photoFiles: [URL]? {
        guard case .photos(let photoFiles) = media else { return nil }
        return photoFiles
    }
}

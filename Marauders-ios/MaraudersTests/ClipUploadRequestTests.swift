//
//  ClipUploadRequestTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What a post carries when the viewer hands it to the uploader: one clip, or photos in the order they are shown, never
/// both.
@MainActor
struct ClipUploadRequestTests {
    private static let bangkok = ClipLocation(latitude: 13.7563, longitude: 100.5018)!

    @Test func aClipRequestKeepsItsFileAndType() {
        let file = URL(fileURLWithPath: "/clips/sunset.mov")
        let assessment = ClipAudioAssessment(signal: .detected)

        let request = ClipUploadRequest(
            fileURL: file,
            mimeType: "video/quicktime",
            clipLocation: Self.bangkok,
            caption: "Sunset over Bangkok",
            audioAssessment: assessment
        )

        #expect(request.fileURL == file)
        #expect(request.mimeType == "video/quicktime")
        #expect(request.media == .clip(fileURL: file, mimeType: "video/quicktime"))
        #expect(request.photoFiles == nil)
        #expect(request.clipLocation == Self.bangkok)
        #expect(request.caption == "Sunset over Bangkok")
        #expect(request.audioAssessment == assessment)
    }

    /// The photos are given out of alphabetical order, so a request that sorted them would show.
    @Test func aPhotoRequestKeepsItsPhotosInOrderAndHasNoClipOrSpeechCheck() {
        let photos = ["c.jpg", "a.jpg", "b.jpg"].map { URL(fileURLWithPath: "/photos/\($0)") }

        let request = ClipUploadRequest(photoFiles: photos, clipLocation: Self.bangkok, caption: "Sunset over Bangkok")

        #expect(request.photoFiles == photos)
        #expect(request.media == .photos(photos))
        #expect(request.fileURL == nil)
        #expect(request.mimeType == nil)
        #expect(request.audioAssessment == nil)
        #expect(request.clipLocation == Self.bangkok)
        #expect(request.caption == "Sunset over Bangkok")
    }

    @Test func thePhotoLimitIsTen() {
        #expect(ClipUploadRequest.maxPhotos == 10)
    }
}

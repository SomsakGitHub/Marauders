//
//  FeedVideoPhotoFieldsTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct FeedVideoPhotoFieldsTests {
    private static func decode(_ json: String) throws -> FeedVideo {
        try JSONDecoder().decode(FeedVideo.self, from: Data(json.utf8))
    }

    private static let id = "11111111-1111-4111-8111-111111111111"

    private static let first = URL(string: "https://cdn.example.com/photos/a/01.jpg")!
    private static let second = URL(string: "https://cdn.example.com/photos/a/02.jpg")!

    @Test func thePhotoListIsDecodedInOrder() throws {
        let video = try Self.decode(
            #"{"id":"\#(Self.id)","streamURL":"https://cdn.example.com/photos/a/01.jpg","photoURLs":["https://cdn.example.com/photos/a/01.jpg","https://cdn.example.com/photos/a/02.jpg"]}"#
        )
        #expect(video.photoURLs == [Self.first, Self.second])
        #expect(video.isPhotoPost)
        #expect(!video.allowsAIAudio)
    }

    /// A clip, a Worker that predates photo posts and a feed cached before them send no list, or a null one.
    @Test func aClipHasNoPhotos() throws {
        let withNull = try Self.decode(
            #"{"id":"\#(Self.id)","streamURL":"https://cdn.example.com/a.mp4","photoURLs":null}"#)
        #expect(withNull.photoURLs == nil)
        #expect(!withNull.isPhotoPost)
        #expect(withNull.allowsAIAudio)

        let withoutKey = try Self.decode(#"{"id":"\#(Self.id)","streamURL":"https://cdn.example.com/a.mp4"}"#)
        #expect(withoutKey.photoURLs == nil)
        #expect(!withoutKey.isPhotoPost)
        #expect(withoutKey.allowsAIAudio)
    }

    /// The Worker never sends an empty list; a page must not break, or draw an empty slideshow, if one arrives.
    @Test func anEmptyListIsNotAPhotoPost() throws {
        let video = try Self.decode(
            #"{"id":"\#(Self.id)","streamURL":"https://cdn.example.com/a.mp4","photoURLs":[]}"#)
        #expect(video.photoURLs == [])
        #expect(!video.isPhotoPost)
        #expect(video.allowsAIAudio)
    }

    @Test func thePhotosSurviveTheStartupCacheRoundTrip() throws {
        let original = FeedVideo(
            id: UUID(uuidString: Self.id)!,
            streamURL: Self.first,
            photoURLs: [Self.first, Self.second]
        )
        let decoded = try JSONDecoder().decode(FeedVideo.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
        #expect(decoded.photoURLs == [Self.first, Self.second])
    }

    @Test func everyPhotoMustBeSecure() {
        let insecure = URL(string: "http://cdn.example.com/photos/a/02.jpg")!
        #expect(FeedVideo(streamURL: Self.first, photoURLs: [Self.first, Self.second]).hasSecureMediaURLs)
        #expect(!FeedVideo(streamURL: Self.first, photoURLs: [Self.first, insecure]).hasSecureMediaURLs)
        #expect(!FeedVideo(streamURL: insecure, photoURLs: [Self.first, Self.second]).hasSecureMediaURLs)

        // A clip has no photos: its stream alone is judged, as before.
        #expect(FeedVideo(streamURL: Self.first).hasSecureMediaURLs)
        #expect(!FeedVideo(streamURL: insecure).hasSecureMediaURLs)
    }
}

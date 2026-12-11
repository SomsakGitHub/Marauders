import Foundation
import Testing
import UIKit

@testable import Marauders

/// The photo post the UI tests ask for with `UITEST_PHOTO_POST`: its three drawn photos, and where the two UI-test
/// repositories put it. The repositories are asked directly (`includesPhotoPost:`), so no launch argument is needed.
@MainActor
struct UITestPhotoFixtureTests {
    private let clipID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!

    @Test func everyPhotoIsA600By800ImageAndTheThreeDiffer() throws {
        #expect(UITestPhotoFixture.photoURLs.count == 3)
        var datas: [Data] = []
        for url in UITestPhotoFixture.photoURLs {
            let data = try UITestPhotoFixture.data(for: url)
            let image = try #require(UIImage(data: data), "\(url) is not an image")
            #expect(image.size == CGSize(width: 600, height: 800), "\(url)")
            #expect(image.scale == 1, "\(url)")
            datas.append(data)
        }
        #expect(Set(datas).count == 3, "the three photos must differ")
    }

    @Test func anUnknownURLThrows() {
        #expect(throws: (any Error).self) {
            try UITestPhotoFixture.data(for: URL(string: "https://example.com/ui-test-photo-4.jpg")!)
        }
    }

    @Test func thePostIsAPhotoPostWhoseStreamIsItsFirstPhoto() {
        let post = UITestPhotoFixture.post(by: "@traveler")
        #expect(post.id == UITestPhotoFixture.postID)
        #expect(post.id != clipID)
        #expect(post.isPhotoPost)
        #expect(post.photoURLs == UITestPhotoFixture.photoURLs)
        #expect(post.streamURL == UITestPhotoFixture.photoURLs.first)
        #expect(post.authorName == "@traveler")
        #expect(post.postedByViewer == false)
        #expect(post.authorFollowedByViewer == false)
        #expect(post.commentCount == 0)
        #expect(post.country == "TH")
    }

    @Test func theFeedStartsWithThePhotoPostThenTheClip() async throws {
        let page = try await UITestFeedRepository(mode: .mockPopulated, includesPhotoPost: true)
            .fetchFeed(limit: 20, cursor: nil)
        #expect(page.items.map(\.id) == [UITestPhotoFixture.postID, clipID])
        #expect(page.items.first?.authorName == "@traveler")
        #expect(page.items.first?.isPhotoPost == true)
        #expect(page.items.last?.isPhotoPost == false)
    }

    @Test func withoutThePhotoPostTheFeedIsTheClipAlone() async throws {
        let page = try await UITestFeedRepository(mode: .mockPopulated, includesPhotoPost: false)
            .fetchFeed(limit: 20, cursor: nil)
        #expect(page.items.map(\.id) == [clipID])
    }

    @Test func theViewersOwnProfileListsThePhotoPostFirst() async throws {
        let videos = try await UITestUserProfileRepository(includesPhotoPost: true).fetchProfile().videos
        #expect(videos.map(\.id) == [UITestPhotoFixture.postID, clipID])
        #expect(videos.first?.authorName == "@marauders")
        #expect(videos.first?.photoURLs == UITestPhotoFixture.photoURLs)
    }

    @Test func withoutThePhotoPostTheViewersOwnProfileListsTheClipAlone() async throws {
        let videos = try await UITestUserProfileRepository(includesPhotoPost: false).fetchProfile().videos
        #expect(videos.map(\.id) == [clipID])
    }

    /// Someone else's profile rebuilds each post as theirs; the photo post must keep its photos through that.
    @Test func anotherPersonsProfileKeepsThePhotosOfThePhotoPost() async throws {
        let videos = try await UITestUserProfileRepository(includesPhotoPost: true)
            .fetchPublicProfile(handle: "@traveler").videos
        let post = try #require(videos.first { $0.id == UITestPhotoFixture.postID })
        #expect(post.authorName == "@traveler")
        #expect(post.photoURLs == UITestPhotoFixture.photoURLs)
        #expect(post.streamURL == UITestPhotoFixture.photoURLs.first)
        #expect(post.isPhotoPost)
    }
}

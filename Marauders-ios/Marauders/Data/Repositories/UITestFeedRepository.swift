//
//  UITestFeedRepository.swift
//  Marauders
//

import Foundation

/// Fixed feed for UI tests — no network.
struct UITestFeedRepository: FeedRepository {
    private let mode: UITestFeedMode
    /// Whether the populated feed starts with the photo post of `UITestPhotoFixture`, by `@traveler`.
    private let includesPhotoPost: Bool
    /// The launch arguments the captions are read from.
    private let arguments: [String]

    init(
        mode: UITestFeedMode = .current,
        includesPhotoPost: Bool = ProcessInfo.processInfo.arguments.contains("UITEST_PHOTO_POST"),
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.mode = mode
        self.includesPhotoPost = includesPhotoPost
        self.arguments = arguments
    }

    /// What `UITEST_LONG_CAPTION` gives every clip: well past three lines at any text size, under the 500 characters
    /// the Worker allows (it has 464), and ending in words a test can look for.
    static let longCaption =
        String(repeating: "Walking the old town at sunrise, with the market stalls opening one by one. ", count: 6)
        + "The end."

    /// What `UITEST_FOREIGN_CAPTION` gives every clip: Thai, which the recognizer is sure of, so the English viewer of
    /// the UI tests is offered a translation. `UITestChatTranslationEngine` translates it to a fixed English text.
    static let foreignCaption = "ตลาดเช้าที่เชียงใหม่ อร่อยมากเลย"

    /// What `UITEST_FOREIGN_CAPTION` together with `UITEST_LONG_CAPTION` gives every clip: the Thai caption eight
    /// times, past three lines at any text size and under the 500 characters the Worker allows, ending in the Thai
    /// word "จบ" ("the end") for a test to look for.
    static let longForeignCaption = String(repeating: foreignCaption + " ", count: 8) + "จบ"

    /// The clip's own caption, or none with `UITEST_NO_CAPTION`, or the Thai one with `UITEST_FOREIGN_CAPTION`, or the
    /// long one with `UITEST_LONG_CAPTION`; the two together give the long Thai one. `UITEST_NO_CAPTION` wins over
    /// every other flag.
    private func fixtureCaption(_ own: String) -> String? {
        if arguments.contains("UITEST_NO_CAPTION") { return nil }
        let isLong = arguments.contains("UITEST_LONG_CAPTION")
        if arguments.contains("UITEST_FOREIGN_CAPTION") {
            return isLong ? Self.longForeignCaption : Self.foreignCaption
        }
        if isLong { return Self.longCaption }
        return own
    }

    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        try await fetchFeed(limit: limit, cursor: cursor, country: nil)
    }

    func fetchFeed(limit: Int, cursor: UUID?, country: String?) async throws -> FeedPage {
        if mode == .mockEmpty {
            return FeedPage(items: [], hasMore: false)
        }

        if cursor != nil {
            return FeedPage(items: [], hasMore: false)
        }

        if ProcessInfo.processInfo.arguments.contains("UITEST_STREAMING_FEED") {
            return FeedPage(
                items: FeedSampleData.videos.enumerated().map { index, sample in
                    FeedVideo(
                        streamURL: sample.streamURL, authorName: "@stream\(index)",
                        caption: fixtureCaption("Streaming test clip \(index)"))
                }, hasMore: false)
        }

        let clips = [
            FeedVideo(
                id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
                streamURL: URL(string: "https://example.com/ui-test-clip.mp4")!,
                latitude: 13.7563,
                longitude: 100.5018,
                country: "TH",
                // Someone the viewer (`@marauders` in UITestUserProfileRepository) does not follow yet.
                authorName: "@traveler",
                caption: fixtureCaption("UI test clip"),
                // The two comments every clip starts with in UITestCommentRepository.
                commentCount: 2,
                postedByViewer: false,
                authorFollowedByViewer: false
            )
        ]
        let photoPosts = includesPhotoPost ? [UITestPhotoFixture.post(by: "@traveler")] : []
        return FeedPage(items: photoPosts + clips, hasMore: false)
    }

    /// The posts of the fixture count as `@traveler`'s: from TH, and female in `UITestUserProfileRepository`. A filter
    /// they do not fit, another sex or another country, leaves nothing, as the Worker would answer.
    ///
    /// With `UITEST_SLOW_FILTERED_FEED` a request that carries a filter is answered 8 seconds late, whether it matches
    /// or not, so a test can open the filter controls while the filtered page is still out (XCUITest takes about 4.5 s
    /// from the tap on a filter to seeing a control it then opens); a request with no filter is never held back.
    func fetchFeed(
        limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, seed: UInt32?, position: ViewerPosition?
    ) async throws -> FeedPage {
        if sex != nil || country != nil, arguments.contains("UITEST_SLOW_FILTERED_FEED") {
            try await Task.sleep(for: .seconds(8))
        }
        guard sex == nil || sex == .female, country == nil || country == "TH" else {
            return FeedPage(items: [], hasMore: false)
        }
        return try await fetchFeed(limit: limit, cursor: cursor, country: country)
    }
}

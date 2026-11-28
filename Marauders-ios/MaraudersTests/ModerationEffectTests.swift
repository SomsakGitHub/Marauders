//
//  ModerationEffectTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The two small questions the screens that offer Report and Block ask: whether the effects of a report or a block take an
/// account off the screen, and which account owns a clip.
@MainActor
struct ModerationEffectTests {
    // MARK: - Does a screen lose this account?

    @Test func anAccountEffectHidesThatAccount() {
        #expect([ModerationEffect.account("@alice")].hides(account: "@alice"))
    }

    /// The Worker stores a handle as `@` and lowercase, and the effects carry the handle as the screen had it.
    @Test(arguments: [("@Alice", "@alice"), ("@alice", "@Alice"), ("alice", "@alice"), (" @alice ", "@alice")])
    func handlesAreComparedTheWayTheWorkerStoresThem(effect: String, screen: String) {
        #expect([ModerationEffect.account(effect)].hides(account: screen))
    }

    @Test func anotherAccountIsNotHidden() {
        #expect(![ModerationEffect.account("@alice")].hides(account: "@bob"))
        #expect(![ModerationEffect.account("@alice")].hides(account: "@alice2"))
    }

    @Test func oneAccountAmongOtherEffectsIsFound() {
        let effects: [ModerationEffect] = [.clip(UUID()), .account("@bob"), .comment(UUID()), .account("@alice")]

        #expect(effects.hides(account: "@alice"))
        #expect(effects.hides(account: "@bob"))
        #expect(!effects.hides(account: "@carol"))
    }

    /// A clip or a comment that was reported leaves the screen by its id; it takes no account with it.
    @Test func aClipOrACommentHidesNoAccount() {
        let effects: [ModerationEffect] = [.clip(UUID()), .comment(UUID())]

        #expect(!effects.hides(account: "@alice"))
    }

    @Test func noEffectsHideNobody() {
        #expect(![ModerationEffect]().hides(account: "@alice"))
    }

    // MARK: - Who owns a clip?

    private func clip(author: String?, followed: Bool?) -> FeedVideo {
        FeedVideo(
            streamURL: URL(string: "https://cdn.example.com/a.mp4")!,
            authorName: author,
            authorFollowedByViewer: followed
        )
    }

    /// The Worker says whether the viewer follows an author only for a clip that has an owner account, so that field is
    /// what tells an owner from a clip with none, whichever way it is answered.
    @Test(arguments: [true, false])
    func aClipHasAnOwnerWhenTheWorkerSaysWhetherTheViewerFollowsThem(followed: Bool) {
        #expect(clip(author: "@traveler", followed: followed).ownerHandle == "@traveler")
    }

    @Test func aClipWithoutThatAnswerHasNoOwner() {
        #expect(clip(author: "@traveler", followed: nil).ownerHandle == nil)
    }

    @Test func aClipWithoutAnAuthorHasNoOwner() {
        #expect(clip(author: nil, followed: false).ownerHandle == nil)
    }
}

//
//  UITestLocationSharingRepository.swift
//  Marauders
//

import Foundation

/// In-memory location sharing for UI tests — no network. Sharing starts off. `@traveler`, the author of the UI-test
/// feed clip, follows the viewer back and shares, so they show on the map once the viewer follows them and shares too.
/// They are Female, as their profile says (`UITestUserProfileRepository`).
final class UITestLocationSharingRepository: LocationSharingRepository, @unchecked Sendable {
    static let friendHandle = "@traveler"

    private var sharing = false
    private let follows: UITestUserFollowRepository?
    private let friendIsFarAway: Bool
    private let friendIsStale: Bool

    /// `friendIsFarAway` puts `@traveler` about 50 km from the viewer instead of about 2 km: outside the 5 km the map opens on.
    /// `friendIsStale` makes the last report of their iPhone 3 hours old instead of 5 minutes: the pin is the last
    /// place they were seen, not a live position.
    init(follows: UITestUserFollowRepository? = nil, friendIsFarAway: Bool = false, friendIsStale: Bool = false) {
        self.follows = follows
        self.friendIsFarAway = friendIsFarAway
        self.friendIsStale = friendIsStale
    }

    func friendLocations() async throws -> FriendLocations {
        guard sharing else { return FriendLocations(sharing: false, friends: []) }
        guard follows?.isFollowing(Self.friendHandle) == true else {
            return FriendLocations(sharing: true, friends: [])
        }
        // About 2 km north-east of the UI-test viewer and their clip: on screen, clear of the clip's pin.
        let friend = FriendLocation(
            handle: Self.friendHandle,
            avatarURL: nil,
            latitude: friendIsFarAway ? 14.05 : 13.7700,
            longitude: friendIsFarAway ? 100.85 : 100.5150,
            updatedAt: Date().addingTimeInterval(friendIsStale ? -3 * 60 * 60 : -5 * 60),
            sex: .female
        )
        return FriendLocations(sharing: true, friends: [friend])
    }

    func setSharing(_ enabled: Bool) async throws -> Bool {
        sharing = enabled
        return enabled
    }
}

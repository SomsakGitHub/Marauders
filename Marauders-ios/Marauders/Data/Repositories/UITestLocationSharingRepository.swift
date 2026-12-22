//
//  UITestLocationSharingRepository.swift
//  Marauders
//

import Foundation

/// In-memory location sharing for UI tests — no network. Sharing starts off. `@traveler`, the author of the UI-test
/// feed clip, follows the viewer back and shares, so they show on the map once the viewer follows them and shares too.
/// They are Female, as their profile says (`UITestUserProfileRepository`).
///
/// For the admin view: an admin's Everyone adds `@stranger`, whom the viewer does not follow, and a viewer who already
/// shares from before that view has not yet agreed that admins see their location.
final class UITestLocationSharingRepository: LocationSharingRepository, @unchecked Sendable {
    static let friendHandle = "@traveler"
    static let strangerHandle = "@stranger"

    private var sharing: Bool
    private var adminConsent: Bool
    private let isAdmin: Bool
    private let follows: UITestUserFollowRepository?
    private let friendIsFarAway: Bool
    private let friendIsStale: Bool

    /// `friendIsFarAway` puts `@traveler` about 50 km from the viewer instead of about 2 km: outside the 5 km the map opens on.
    /// `friendIsStale` makes the last report of their iPhone 3 hours old instead of 5 minutes: the pin is the last
    /// place they were seen, not a live position. `isAdmin` makes the viewer an admin. `asksAdminConsent` starts them
    /// sharing without the yes to the admin view.
    init(
        follows: UITestUserFollowRepository? = nil, friendIsFarAway: Bool = false, friendIsStale: Bool = false,
        isAdmin: Bool = false, asksAdminConsent: Bool = false
    ) {
        self.follows = follows
        self.friendIsFarAway = friendIsFarAway
        self.friendIsStale = friendIsStale
        self.isAdmin = isAdmin
        self.sharing = asksAdminConsent
        self.adminConsent = !asksAdminConsent
    }

    func friendLocations() async throws -> FriendLocations {
        guard sharing else { return answer(sharing: false, friends: []) }
        guard follows?.isFollowing(Self.friendHandle) == true else {
            return answer(sharing: true, friends: [])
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
        return answer(sharing: true, friends: [friend])
    }

    func setSharing(_ enabled: Bool) async throws -> Bool {
        sharing = enabled
        adminConsent = enabled
        return enabled
    }

    func everyoneLocations() async throws -> EveryoneLocations {
        guard isAdmin else { throw LocationSharingError.serverError(403) }
        // About 2 km south-west of the UI-test viewer: on screen, clear of the friend's pin and the clip's.
        let stranger = FriendLocation(
            handle: Self.strangerHandle,
            avatarURL: nil,
            latitude: 13.7430,
            longitude: 100.4890,
            updatedAt: Date().addingTimeInterval(-5 * 60),
            sex: .male
        )
        return EveryoneLocations(people: [stranger], truncated: false)
    }

    private func answer(sharing: Bool, friends: [FriendLocation]) -> FriendLocations {
        FriendLocations(sharing: sharing, friends: friends, isAdmin: isAdmin, adminConsent: adminConsent)
    }
}

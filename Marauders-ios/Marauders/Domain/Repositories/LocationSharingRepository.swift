//
//  LocationSharingRepository.swift
//  Marauders
//

import Foundation

protocol LocationSharingRepository: Sendable {
    /// Whether the viewer shares their location, and the last locations of the mutual followers who share theirs.
    func friendLocations() async throws -> FriendLocations
    /// Turns the viewer's sharing on or off; returns what the Worker stored.
    func setSharing(_ enabled: Bool) async throws -> Bool
    /// Everyone who shares their location and has agreed that admins see it. Only an admin's session gets it.
    func everyoneLocations() async throws -> EveryoneLocations
}

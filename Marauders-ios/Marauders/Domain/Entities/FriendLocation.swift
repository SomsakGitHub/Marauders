//
//  FriendLocation.swift
//  Marauders
//

import CoreLocation
import Foundation

/// Where a mutual follower who shares their location last was: someone the viewer follows who follows them back.
struct FriendLocation: Identifiable, Equatable, Sendable {
    var id: String { handle }
    let handle: String
    let avatarURL: URL?
    let latitude: Double
    let longitude: Double
    /// When their iPhone last sent it; nil when the Worker has no time for it.
    let updatedAt: Date?
    /// The sex they show on their profile; nil when they have none, or the Worker sent a code this app does not know.
    let sex: ProfileSex?

    nonisolated init(
        handle: String, avatarURL: URL?, latitude: Double, longitude: Double, updatedAt: Date?, sex: ProfileSex? = nil
    ) {
        self.handle = handle
        self.avatarURL = avatarURL
        self.latitude = latitude
        self.longitude = longitude
        self.updatedAt = updatedAt
        self.sex = sex
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// What the Worker says about location sharing for the viewer.
struct FriendLocations: Equatable, Sendable {
    /// Whether the viewer shares their own location; others' come back only while they do.
    let sharing: Bool
    /// Whether the viewer's own location is on file; others' come back only once it is.
    let located: Bool
    let friends: [FriendLocation]

    nonisolated init(sharing: Bool, located: Bool = true, friends: [FriendLocation]) {
        self.sharing = sharing
        self.located = located
        self.friends = friends
    }
}

enum LocationSharingError: LocalizedError, Equatable {
    case signInRequired
    case rateLimited
    case invalidResponse
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .signInRequired:
            return String(localized: "Sign in required")
        case .rateLimited:
            return String(localized: "Too many changes, try again shortly")
        case .invalidResponse:
            return String(localized: "Invalid server response")
        case .serverError(let code):
            return String(localized: "Server responded with status \(code)")
        }
    }
}

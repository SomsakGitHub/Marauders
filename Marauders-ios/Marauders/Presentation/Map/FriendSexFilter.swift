//
//  FriendSexFilter.swift
//  Marauders
//

import Foundation

/// The Map's filter over the friends the Worker sent: it runs in the app, over the pins it already has, with no new
/// request. All keeps everyone; a sex keeps only the friends who picked it. A friend who has not picked one (every
/// account until its owner does, and one whose code this app does not know) is under All and under no other choice.
enum FriendSexFilter {
    /// `filter` is nil for All. The order of `friends` is kept.
    static func friends(_ friends: [FriendLocation], matching filter: ProfileSex?) -> [FriendLocation] {
        guard let filter else { return friends }
        return friends.filter { $0.sex == filter }
    }
}

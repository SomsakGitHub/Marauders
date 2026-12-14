//
//  FriendPinFreshness.swift
//  Marauders
//

import Foundation

/// Whether a friend's pin shows where they are now or only the last place their iPhone reported from. The Worker keeps
/// a friend's latest location with no age limit, so a pin can be days old: the map draws it as live only while it is
/// recent.
enum FriendPinFreshness: Equatable {
    /// Their iPhone reported lately: the pin is where they are, as far as anyone can tell.
    case live
    /// Their iPhone reported longer ago, or no time is known: the pin is the last place they were seen.
    case lastSeen

    /// An iPhone with the app open reports about every 5 minutes (`ForegroundLocationReporter`), so a location up to 10
    /// minutes old has missed at most one report. One that is closed reports only after moving some 500 m, so its pin
    /// is mostly `lastSeen` while its owner sits still, which is what it is.
    static let liveWindow: TimeInterval = 10 * 60

    /// No time, or one older than the window, is `lastSeen`: an age nobody knows is not live. A time ahead of `now` is
    /// live: the time is the Worker's and `now` is the viewer's iPhone's, and their clocks can differ.
    static func of(updatedAt: Date?, now: Date) -> FriendPinFreshness {
        guard let updatedAt, now.timeIntervalSince(updatedAt) <= liveWindow else { return .lastSeen }
        return .live
    }
}

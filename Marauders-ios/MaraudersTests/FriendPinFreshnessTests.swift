//
//  FriendPinFreshnessTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// Whether a friend's pin shows where they are now or only the last place their iPhone reported from. The Worker keeps
/// the latest location with no age limit, so a pin can be days old. An iPhone with the app open reports about every 5
/// minutes; one that is closed reports only when it has moved some 500 m.
@MainActor
struct FriendPinFreshnessTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reported(secondsAgo seconds: TimeInterval) -> Date {
        now.addingTimeInterval(-seconds)
    }

    @Test func aLocationSentJustNowIsLive() {
        #expect(FriendPinFreshness.of(updatedAt: now, now: now) == .live)
    }

    /// An iPhone with the app open reports about every 5 minutes: a location 10 minutes old has missed at most one
    /// report.
    @Test func aLocationExactlyTenMinutesOldIsStillLive() {
        #expect(FriendPinFreshness.of(updatedAt: reported(secondsAgo: 10 * 60), now: now) == .live)
    }

    @Test func aLocationASecondOlderThanTenMinutesIsLastSeen() {
        #expect(FriendPinFreshness.of(updatedAt: reported(secondsAgo: 10 * 60 + 1), now: now) == .lastSeen)
    }

    /// Nobody knows how old it is, so it cannot be called live.
    @Test func aLocationWithNoTimeIsLastSeen() {
        #expect(FriendPinFreshness.of(updatedAt: nil, now: now) == .lastSeen)
    }

    /// The time is the Worker's and `now` is the viewer's iPhone's: when their clocks differ a time can be ahead of
    /// `now`.
    @Test func aTimeAheadOfTheViewersClockIsLive() {
        #expect(FriendPinFreshness.of(updatedAt: now.addingTimeInterval(2 * 60), now: now) == .live)
    }
}

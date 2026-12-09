//
//  SplashHoldTests.swift
//  MaraudersTests
//

import Testing

@testable import Marauders

/// How long the splash stays: a set time counted from the moment it appeared, however soon the first feed load is
/// over. A launch that restores the saved clips is over in a fraction of a second, and the monogram, which fades in over
/// 0.6 s, was still faint when the splash went.
@MainActor
struct SplashHoldTests {
    @Test func aLoadThatEndsAtOnceLeavesTheWholeMinimumToWait() {
        #expect(SplashHold.remaining(afterShownFor: .zero) == .milliseconds(1_500))
    }

    @Test func aLoadThatEndsEarlyLeavesOnlyWhatIsLeftOfTheMinimum() {
        #expect(SplashHold.remaining(afterShownFor: .milliseconds(200)) == .milliseconds(1_300))
        #expect(SplashHold.remaining(afterShownFor: .milliseconds(1_400)) == .milliseconds(100))
    }

    @Test func aLoadThatEndsAfterTheMinimumLeavesNothingToWait() {
        #expect(SplashHold.remaining(afterShownFor: .milliseconds(1_500)) == .zero)
        #expect(SplashHold.remaining(afterShownFor: .seconds(3)) == .zero)
    }
}

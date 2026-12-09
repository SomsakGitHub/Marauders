//
//  FollowButtonHapticTests.swift
//  Marauders
//

import SwiftUI
import Testing

@testable import Marauders

/// A follow is felt: a small reward when the viewer follows an account, a lighter tap when they stop
/// (docs/adr/018-liquid-glass.md). The simulator cannot play a haptic, so what is held here is which one a change of
/// state asks for.
@MainActor
struct FollowButtonHapticTests {
    @Test func followingAnAccountGivesTheSuccessHaptic() {
        #expect(FollowButton.haptic(from: false, to: true) == .success)
    }

    @Test func stoppingGivesALighterTap() {
        #expect(FollowButton.haptic(from: true, to: false) == .impact(weight: .light))
    }

    /// `sensoryFeedback` asks for a haptic at every change of its trigger; a button that is drawn again with the state it
    /// already had must stay silent.
    @Test func aStateThatDidNotChangeIsSilent() {
        #expect(FollowButton.haptic(from: false, to: false) == nil)
        #expect(FollowButton.haptic(from: true, to: true) == nil)
    }
}

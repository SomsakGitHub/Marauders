//
//  ScreenAwakeKeeping.swift
//  Marauders
//

import UIKit

/// Keeps the screen from locking while it is held. The chat's audio coordinator holds it while a recording, a voice
/// message or a spoken translation is active (a paused message is not): with Auto-Lock at 30 seconds, a lock would end
/// a recording the person does not touch (the recorder ends when the app leaves the screen) and cut a message or a
/// Listen that plays longer.
@MainActor
protocol ScreenAwakeKeeping: AnyObject {
    /// `true` keeps the screen awake until `false` is passed. The coordinator never passes the same value twice in a row.
    func setHeld(_ held: Bool)
}

/// Holds nothing: what tests and UI tests run on, and what a coordinator built with no keeper uses.
@MainActor
final class NoScreenAwakeKeeper: ScreenAwakeKeeping {
    func setHeld(_ held: Bool) {}
}

/// The iPhone's own: it turns the idle timer off while held, and back on when released.
@MainActor
final class IdleTimerScreenAwakeKeeper: ScreenAwakeKeeping {
    func setHeld(_ held: Bool) {
        UIApplication.shared.isIdleTimerDisabled = held
    }
}
